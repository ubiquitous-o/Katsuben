import Compression
import Foundation
import simd

// MARK: - FBX のアニメーションを読む

/// バイナリ形式の FBX ファイルから、人型の骨のアニメーションを読む。
/// 読むのは、骨の並び・骨の回転・腰の位置だけ。形（メッシュ）や画像は読まない。
/// 骨の名前は、Mixamo の骨格（mixamorig）のもの。ファイルは人から受け取ることがあるので、
/// 大きさや個数がおかしいものは、読まずにやめる
enum FBXAnimation {
    /// 読む長さの上限（秒）
    static let maxDuration = 120.0

    /// data のアニメーション。読めなければ nil
    static func clip(data: Data, name: String) -> AvatarMotionClip? {
        guard let scene = try? Scene(bytes: [UInt8](data)) else { return nil }
        return scene.clip(name: name)
    }

    // MARK: 中身

    private struct Malformed: Error {}

    /// まとまった数値の並び。使うときに読む（形のデータなど、使わない大きな並びを読まずに済ませる）
    private struct ArrayRef {
        var type: UInt8
        var count: Int
        var encoding: UInt32
        var offset: Int
        var length: Int
    }

    private enum Value {
        case int(Int64)
        case double(Double)
        case string(String)
        case array(ArrayRef)
        case other

        var int: Int64? { if case .int(let v) = self { return v }; return nil }
        var string: String? { if case .string(let v) = self { return v }; return nil }
        var array: ArrayRef? { if case .array(let v) = self { return v }; return nil }
        var number: Double? {
            switch self {
            case .int(let v): return Double(v)
            case .double(let v): return v
            default: return nil
            }
        }
    }

    private struct Node {
        var name: String
        var values: [Value] = []
        var children: [Node] = []

        func first(_ name: String) -> Node? { children.first { $0.name == name } }

        /// Properties70 の中の値。名前ごとに、数値の並び
        var properties: [String: [Double]] {
            var out: [String: [Double]] = [:]
            for group in children where group.name == "Properties70" {
                for p in group.children where p.name == "P" {
                    guard let key = p.values.first?.string, p.values.count > 4 else { continue }
                    out[key] = p.values[4...].compactMap(\.number)
                }
            }
            return out
        }
    }

    private struct Model {
        var name: String
        var pre = SIMD3<Double>.zero
        var post = SIMD3<Double>.zero
        var rotation = SIMD3<Double>.zero
        var translation = SIMD3<Double>.zero
    }

    private struct Curve {
        var times: [Double]
        var values: [Float]

        func value(at time: Double) -> Double {
            guard let first = times.first, let last = times.last, !values.isEmpty else { return 0 }
            if time <= first { return Double(values[0]) }
            if time >= last { return Double(values[values.count - 1]) }
            var low = 0
            var high = times.count - 1
            while high - low > 1 {
                let mid = (low + high) / 2
                if times[mid] <= time { low = mid } else { high = mid }
            }
            let span = times[high] - times[low]
            let f = span > 0 ? (time - times[low]) / span : 0
            return Double(values[low]) + (Double(values[high]) - Double(values[low])) * f
        }
    }

    /// 1 つの値（回転や位置）の、時間ごとの動き。軸ごとに曲線を持つ。曲線が無い軸は、決まった値
    private struct Channel {
        var defaults = SIMD3<Double>.zero
        var curves: [Curve?] = [nil, nil, nil]

        func value(at time: Double) -> SIMD3<Double> {
            SIMD3(
                curves[0]?.value(at: time) ?? defaults.x,
                curves[1]?.value(at: time) ?? defaults.y,
                curves[2]?.value(at: time) ?? defaults.z
            )
        }

        var range: ClosedRange<Double>? {
            let all = curves.compactMap { $0 }.filter { !$0.times.isEmpty }
            guard let low = all.map({ $0.times[0] }).min(), let high = all.map({ $0.times[$0.times.count - 1] }).max(), high >= low else { return nil }
            return low...high
        }
    }

    private struct Scene {
        /// FBX の時間の刻み（1 秒あたり）
        static let ticks = 46_186_158_000.0
        static let maxNodes = 400_000
        static let maxDepth = 24
        static let maxElements = 4_000_000

        let bytes: [UInt8]
        let wide: Bool
        var count = 0
        var upAxis = 1
        var models: [Int64: Model] = [:]
        var parents: [Int64: Int64] = [:]
        var rotations: [Int64: Channel] = [:]
        var translations: [Int64: Channel] = [:]

        init(bytes: [UInt8]) throws {
            self.bytes = bytes
            let magic = Array("Kaydara FBX Binary  ".utf8)
            guard bytes.count > 27, Array(bytes[0..<magic.count]) == magic else { throw Malformed() }
            let version: UInt32 = try Self.load(bytes, 23)
            wide = version >= 7500

            var objects: Node?
            var connections: Node?
            var settings: Node?
            var position = 27
            while position < bytes.count {
                guard let (header, next) = try header(at: position) else { break }
                switch header.name {
                case "Objects":
                    objects = try node(header, depth: 0, only: ["Model", "AnimationCurveNode", "AnimationCurve"])
                case "Connections":
                    connections = try node(header, depth: 0, only: ["C"])
                case "GlobalSettings":
                    settings = try node(header, depth: 0, only: nil)
                default:
                    break
                }
                position = next
            }
            guard let objects, let connections else { throw Malformed() }
            if let up = settings?.properties["UpAxis"]?.first { upAxis = Int(up) }
            try build(objects: objects, connections: connections)
        }

        // MARK: 読み取り

        private static func load<T>(_ bytes: [UInt8], _ position: Int) throws -> T {
            guard position >= 0, position <= bytes.count - MemoryLayout<T>.size else { throw Malformed() }
            return bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: position, as: T.self) }
        }

        private func load<T>(_ position: Int) throws -> T { try Self.load(bytes, position) }

        private struct Header {
            var name: String
            var end: Int
            var values: Int
            var valuesStart: Int
            var childrenStart: Int
        }

        /// position にある項目の見出しと、次の項目の位置。並びの終わりの印なら nil
        private func header(at position: Int) throws -> (Header, Int)? {
            var p = position
            let end: UInt64, values: UInt64, length: UInt64
            if wide {
                end = try load(p)
                values = try load(p + 8)
                length = try load(p + 16)
                p += 24
            } else {
                end = UInt64(try load(p) as UInt32)
                values = UInt64(try load(p + 4) as UInt32)
                length = UInt64(try load(p + 8) as UInt32)
                p += 12
            }
            let nameLength = Int(try load(p) as UInt8)
            p += 1
            if end == 0 { return nil }
            guard p + nameLength <= bytes.count, end <= UInt64(bytes.count), length <= UInt64(bytes.count), values <= UInt64(bytes.count) else { throw Malformed() }
            let name = String(decoding: bytes[p..<(p + nameLength)], as: UTF8.self)
            p += nameLength
            let childrenStart = p + Int(length)
            guard Int(end) > position, childrenStart <= Int(end) else { throw Malformed() }
            return (Header(name: name, end: Int(end), values: Int(values), valuesStart: p, childrenStart: childrenStart), Int(end))
        }

        /// 項目の中身を読む。only があれば、その名前の子だけを読む（孫からは全部）
        private mutating func node(_ header: Header, depth: Int, only: Set<String>?) throws -> Node {
            count += 1
            guard count <= Self.maxNodes, depth <= Self.maxDepth else { throw Malformed() }
            var node = Node(name: header.name)
            var p = header.valuesStart
            node.values.reserveCapacity(header.values)
            for _ in 0..<header.values {
                guard p < header.childrenStart else { throw Malformed() }
                let type = bytes[p]
                p += 1
                switch type {
                case UInt8(ascii: "Y"):
                    node.values.append(.int(Int64(try load(p) as Int16)))
                    p += 2
                case UInt8(ascii: "C"):
                    node.values.append(.int(Int64(try load(p) as UInt8)))
                    p += 1
                case UInt8(ascii: "I"):
                    node.values.append(.int(Int64(try load(p) as Int32)))
                    p += 4
                case UInt8(ascii: "F"):
                    node.values.append(.double(Double(try load(p) as Float)))
                    p += 4
                case UInt8(ascii: "D"):
                    node.values.append(.double(try load(p) as Double))
                    p += 8
                case UInt8(ascii: "L"):
                    node.values.append(.int(try load(p) as Int64))
                    p += 8
                case UInt8(ascii: "f"), UInt8(ascii: "d"), UInt8(ascii: "l"), UInt8(ascii: "i"), UInt8(ascii: "b"):
                    let elements = Int(try load(p) as UInt32)
                    let encoding: UInt32 = try load(p + 4)
                    let length = Int(try load(p + 8) as UInt32)
                    p += 12
                    guard length <= header.childrenStart - p else { throw Malformed() }
                    node.values.append(.array(ArrayRef(type: type, count: elements, encoding: encoding, offset: p, length: length)))
                    p += length
                case UInt8(ascii: "S"), UInt8(ascii: "R"):
                    let length = Int(try load(p) as UInt32)
                    p += 4
                    guard length <= header.childrenStart - p else { throw Malformed() }
                    if type == UInt8(ascii: "S") {
                        node.values.append(.string(String(decoding: bytes[p..<(p + length)], as: UTF8.self)))
                    } else {
                        node.values.append(.other)
                    }
                    p += length
                default:
                    throw Malformed()
                }
            }
            var position = header.childrenStart
            while position < header.end {
                guard let (child, next) = try self.header(at: position) else { break }
                if only?.contains(child.name) ?? true {
                    node.children.append(try self.node(child, depth: depth + 1, only: nil))
                }
                position = next
            }
            return node
        }

        /// 数値の並びの中身（1 つあたり size バイト）
        private func raw(_ ref: ArrayRef, size: Int) throws -> [UInt8] {
            guard ref.count >= 0, ref.count <= Self.maxElements, ref.offset >= 0, ref.offset + ref.length <= bytes.count else { throw Malformed() }
            let expected = ref.count * size
            if ref.encoding == 0 {
                guard ref.length == expected else { throw Malformed() }
                return Array(bytes[ref.offset..<(ref.offset + expected)])
            }
            // zlib で縮めてある。はじめの 2 バイト（見出し）を飛ばして、中身を伸ばす
            guard ref.encoding == 1, ref.length > 6, expected > 0 else { throw Malformed() }
            var out = [UInt8](repeating: 0, count: expected)
            let written = bytes.withUnsafeBufferPointer { source in
                out.withUnsafeMutableBufferPointer { target in
                    compression_decode_buffer(target.baseAddress!, expected, source.baseAddress! + ref.offset + 2, ref.length - 2, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == expected else { throw Malformed() }
            return out
        }

        private func int64s(_ ref: ArrayRef) throws -> [Int64] {
            guard ref.type == UInt8(ascii: "l") else { throw Malformed() }
            let data = try raw(ref, size: 8)
            return data.withUnsafeBytes { buffer in (0..<ref.count).map { buffer.loadUnaligned(fromByteOffset: $0 * 8, as: Int64.self) } }
        }

        private func floats(_ ref: ArrayRef) throws -> [Float] {
            switch ref.type {
            case UInt8(ascii: "f"):
                let data = try raw(ref, size: 4)
                return data.withUnsafeBytes { buffer in (0..<ref.count).map { buffer.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) } }
            case UInt8(ascii: "d"):
                let data = try raw(ref, size: 8)
                return data.withUnsafeBytes { buffer in (0..<ref.count).map { Float(buffer.loadUnaligned(fromByteOffset: $0 * 8, as: Double.self)) } }
            default:
                throw Malformed()
            }
        }

        // MARK: 骨と動きにまとめる

        private static func vector(_ values: [Double]?) -> SIMD3<Double> {
            guard let values, values.count >= 3, values[0].isFinite, values[1].isFinite, values[2].isFinite else { return .zero }
            return SIMD3(values[0], values[1], values[2])
        }

        /// 名前の前の、種類や名前空間を表す部分を除く（「mixamorig:Hips」→「Hips」）
        private static func plainName(_ value: String) -> String {
            let name = value.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? value
            return name.split(separator: ":").last.map(String.init) ?? name
        }

        private mutating func build(objects: Node, connections: Node) throws {
            var curveNodes: [Int64: Channel] = [:]
            var curves: [Int64: Node] = [:]
            for object in objects.children {
                guard let id = object.values.first?.int else { continue }
                switch object.name {
                case "Model":
                    guard let name = object.values.dropFirst().first?.string else { continue }
                    let properties = object.properties
                    models[id] = Model(
                        name: Self.plainName(name),
                        pre: Self.vector(properties["PreRotation"]),
                        post: Self.vector(properties["PostRotation"]),
                        rotation: Self.vector(properties["Lcl Rotation"]),
                        translation: Self.vector(properties["Lcl Translation"])
                    )
                case "AnimationCurveNode":
                    let properties = object.properties
                    var channel = Channel()
                    channel.defaults = SIMD3(properties["d|X"]?.first ?? 0, properties["d|Y"]?.first ?? 0, properties["d|Z"]?.first ?? 0)
                    curveNodes[id] = channel
                case "AnimationCurve":
                    curves[id] = object
                default:
                    break
                }
            }

            var targets: [(node: Int64, model: Int64, property: String)] = []
            for connection in connections.children {
                guard let kind = connection.values.first?.string, connection.values.count >= 3,
                      let child = connection.values[1].int, let parent = connection.values[2].int
                else { continue }
                let property = connection.values.count > 3 ? connection.values[3].string : nil
                if kind == "OO" {
                    if models[child] != nil, models[parent] != nil, child != parent { parents[child] = parent }
                } else if kind == "OP", let property {
                    if let curve = curves[child], curveNodes[parent] != nil {
                        let axis: Int
                        switch property {
                        case "d|X": axis = 0
                        case "d|Y": axis = 1
                        case "d|Z": axis = 2
                        default: continue
                        }
                        guard let times = curve.first("KeyTime")?.values.first?.array,
                              let values = curve.first("KeyValueFloat")?.values.first?.array
                        else { continue }
                        let keyTimes = try int64s(times).map { Double($0) / Self.ticks }
                        let keyValues = try floats(values)
                        guard keyTimes.count == keyValues.count, !keyTimes.isEmpty,
                              keyValues.allSatisfy(\.isFinite), zip(keyTimes, keyTimes.dropFirst()).allSatisfy({ $0 <= $1 })
                        else { continue }
                        curveNodes[parent]?.curves[axis] = Curve(times: keyTimes, values: keyValues)
                    } else if curveNodes[child] != nil, models[parent] != nil {
                        targets.append((child, parent, property))
                    }
                }
            }
            // 曲線をつないだあとで、骨に割り当てる（つなぐ順は、ファイルによる）
            for target in targets {
                guard let channel = curveNodes[target.node] else { continue }
                switch target.property {
                case "Lcl Rotation": rotations[target.model] = channel
                case "Lcl Translation": translations[target.model] = channel
                default: break
                }
            }
        }

        /// 角度（度）の組からの回転。x・y・z の順に回す
        private static func rotation(degrees: SIMD3<Double>) -> simd_quatd {
            let r = degrees * (.pi / 180)
            let x = simd_quatd(angle: r.x, axis: SIMD3(1, 0, 0))
            let y = simd_quatd(angle: r.y, axis: SIMD3(0, 1, 0))
            let z = simd_quatd(angle: r.z, axis: SIMD3(0, 0, 1))
            return z * y * x
        }

        /// 親に対する、骨の向き
        private func local(_ model: Model, rotation: SIMD3<Double>) -> simd_quatd {
            Self.rotation(degrees: model.pre) * Self.rotation(degrees: rotation) * Self.rotation(degrees: model.post).inverse
        }

        /// 動かす前の、骨の向き（親をたどって重ねたもの）
        private func restWorld(_ id: Int64, depth: Int = 0) -> simd_quatd {
            guard let model = models[id], depth < 128 else { return simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }
            let own = local(model, rotation: model.rotation)
            guard let parent = parents[id] else { return own }
            return restWorld(parent, depth: depth + 1) * own
        }

        func clip(name: String) -> AvatarMotionClip? {
            // 上が y のものだけ（Mixamo のファイルは、上が y、前が z、体の左が x）
            guard upAxis == 1 else { return nil }
            var ids: [AvatarMotionBone: Int64] = [:]
            for (id, model) in models {
                for bone in AvatarMotionBone.allCases where bone.mixamoName == model.name && ids[bone] == nil {
                    ids[bone] = id
                }
            }
            guard let hips = ids[.hips], ids.values.filter({ rotations[$0] != nil }).count >= 8 else { return nil }

            let ranges = ids.values.compactMap { rotations[$0]?.range }
            guard let start = ranges.map(\.lowerBound).min(), let end = ranges.map(\.upperBound).max(), end > start else { return nil }
            let duration = min(end - start, FBXAnimation.maxDuration)
            let frames = Int((duration * AvatarMotionClip.rate).rounded()) + 1
            guard frames >= 2 else { return nil }

            let identity = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
            struct Bone {
                var index: Int
                var model: Model
                var channel: Channel?
                var parentRest: simd_quatd
                var restInverse: simd_quatd
            }
            let bones: [Bone] = ids.compactMap { bone, id in
                guard let model = models[id] else { return nil }
                let parentRest = parents[id].map { restWorld($0) } ?? identity
                return Bone(index: bone.index, model: model, channel: rotations[id], parentRest: parentRest, restInverse: restWorld(id).inverse)
            }

            // 腰の位置。立った姿勢での高さを 1 として、そこからのずれにする
            let hipsModel = models[hips]
            let hipsParent = parents[hips].map { restWorld($0) } ?? identity
            let restPosition = hipsParent.act(hipsModel?.translation ?? .zero)
            let height = restPosition.y
            let hipsChannel = height > 1e-3 ? translations[hips] : nil

            var poses: [AvatarMotionPose] = []
            poses.reserveCapacity(frames)
            var positions: [SIMD3<Double>] = []
            for frame in 0..<frames {
                let time = start + Double(frame) / AvatarMotionClip.rate
                var pose = AvatarMotionPose()
                for bone in bones {
                    let angles = bone.channel?.value(at: time) ?? bone.model.rotation
                    let turn = simd_normalize(bone.parentRest * local(bone.model, rotation: angles) * bone.restInverse)
                    guard turn.vector.x.isFinite, turn.vector.y.isFinite, turn.vector.z.isFinite, turn.vector.w.isFinite else { continue }
                    pose.rotations[bone.index] = simd_quatf(vector: SIMD4<Float>(turn.vector))
                }
                poses.append(pose)
                positions.append(hipsChannel.map { hipsParent.act($0.value(at: time)) } ?? restPosition)
            }
            if hipsChannel != nil {
                // 左右と前後は、アニメーションのあいだの平均の位置から。上下は、立った姿勢から
                let mean = positions.reduce(SIMD3<Double>.zero, +) / Double(frames)
                for i in 0..<frames {
                    let offset = SIMD3(positions[i].x - mean.x, positions[i].y - restPosition.y, positions[i].z - mean.z) / height
                    let limited = simd_clamp(offset, SIMD3(repeating: -1), SIMD3(repeating: 1))
                    if limited.x.isFinite, limited.y.isFinite, limited.z.isFinite { poses[i].hips = SIMD3<Float>(limited) }
                }
            }
            return AvatarMotionClip(name: name, poses: poses)
        }
    }
}

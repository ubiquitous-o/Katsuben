@preconcurrency import AVFoundation
import CoreImage
import Foundation
import simd
import Vision

/// ある時刻の、カメラに映っている人の姿勢。アバターに写す。
/// 向きは、映像の見た目で表す（x: 画面の右、y: 上、z: カメラのほう）
public struct AvatarBodyPose: Equatable, Sendable {
    public struct Arm: Equatable, Sendable {
        /// 肩からひじへの向き
        public var upper = SIMD3<Float>(0, -1, 0)
        /// ひじから手首への向き
        public var lower = SIMD3<Float>(0, -1, 0)
        /// ひじまで映っている確かさ（0...1）
        public var weight: Float = 0
        /// 手首まで映っている確かさ（0...1）
        public var lowerWeight: Float = 0

        public init(upper: SIMD3<Float> = SIMD3(0, -1, 0), lower: SIMD3<Float> = SIMD3(0, -1, 0), weight: Float = 0, lowerWeight: Float = 0) {
            self.upper = upper
            self.lower = lower
            self.weight = weight
            self.lowerWeight = lowerWeight
        }
    }

    /// 顔が映っている確かさ（0...1）
    public var head: Float = 0
    /// 肩が映っている確かさ（0...1）
    public var torso: Float = 0
    /// 顔の向き（ラジアン）。yaw は画面の右を向くと正、pitch はうつむくと正、roll は画面の右側が上がると正
    public var headYaw: Float = 0
    public var headPitch: Float = 0
    public var headRoll: Float = 0
    /// 肩の傾き（ラジアン）。画面の右側の肩が上がると正
    public var lean: Float = 0
    /// ふだんの位置からのずれ（肩幅を 1 として）
    public var shiftX: Float = 0
    public var shiftY: Float = 0
    /// 画面の右側に映っている腕と、左側に映っている腕
    public var screenRight = Arm()
    public var screenLeft = Arm()
    /// 顔の細かい所（口・目・眉）が読み取れている確かさ（0...1）
    public var face: Float = 0
    /// 口の開き（0...1）
    public var mouth: Float = 0
    /// 目の閉じ具合（0...1）
    public var eyes: Float = 0
    /// 笑顔の度合い（0...1）。口が、ふだんより横に広がっている
    public var smile: Float = 0
    /// 眉の高さ（-1...1）。ふだんより上がっていると正
    public var brow: Float = 0

    public init() {}

    public static let none = AvatarBodyPose()
}

/// カメラ映像から調べた姿勢の記録。時刻の基準は画面映像の先頭（素材時刻）
public struct AvatarBodyTrack: Codable, Equatable, Sendable {
    /// 調べ方の版。調べ方を変えたら上げる（古い記録は調べ直す）
    public static let version = 2
    /// 1 秒あたりの個数
    public static let rate = 15.0
    /// 1 つの時刻ぶんの数値の個数
    static let stride = 29

    public var version = AvatarBodyTrack.version
    /// どのカメラ映像を調べたものか
    public var key: String
    /// 時刻ごとの数値を、続けて並べたもの
    var values: [Float]

    public var count: Int { values.count / Self.stride }

    init(key: String, values: [Float]) {
        self.key = key
        self.values = values
    }

    public init(key: String, poses: [AvatarBodyPose]) {
        self.key = key
        values = poses.flatMap(Self.pack)
    }

    private static func pack(_ p: AvatarBodyPose) -> [Float] {
        func arm(_ a: AvatarBodyPose.Arm) -> [Float] { [a.upper.x, a.upper.y, a.upper.z, a.lower.x, a.lower.y, a.lower.z, a.weight, a.lowerWeight] }
        return [p.head, p.torso, p.headYaw, p.headPitch, p.headRoll, p.lean, p.shiftX, p.shiftY] + arm(p.screenRight) + arm(p.screenLeft)
            + [p.face, p.mouth, p.eyes, p.smile, p.brow]
    }

    /// time の姿勢。前後の記録のあいだを、なめらかにつなぐ
    public func pose(at time: Double) -> AvatarBodyPose {
        let n = count
        guard n > 0, time.isFinite else { return .none }
        let position = min(max(time * Self.rate, 0), Double(n - 1))
        let i = Int(position)
        let j = min(i + 1, n - 1)
        let f = Float(position - Double(i))
        func v(_ k: Int) -> Float {
            let a = values[i * Self.stride + k], b = values[j * Self.stride + k]
            return a + (b - a) * f
        }
        func direction(_ k: Int) -> SIMD3<Float> {
            let d = SIMD3<Float>(v(k), v(k + 1), v(k + 2))
            let length = simd_length(d)
            return length > 0.0001 ? d / length : SIMD3(0, -1, 0)
        }
        func arm(_ k: Int) -> AvatarBodyPose.Arm {
            .init(upper: direction(k), lower: direction(k + 3), weight: v(k + 6), lowerWeight: v(k + 7))
        }
        var pose = AvatarBodyPose()
        pose.head = v(0)
        pose.torso = v(1)
        pose.headYaw = v(2)
        pose.headPitch = v(3)
        pose.headRoll = v(4)
        pose.lean = v(5)
        pose.shiftX = v(6)
        pose.shiftY = v(7)
        pose.screenRight = arm(8)
        pose.screenLeft = arm(16)
        pose.face = v(24)
        pose.mouth = v(25)
        pose.eyes = v(26)
        pose.smile = v(27)
        pose.brow = v(28)
        return pose
    }
}

// MARK: - 保存

public extension AvatarBodyTrack {
    /// プロジェクトの中に置くときのファイル名
    static let fileName = "camera-motion.plist"

    /// どのカメラ映像を調べるかを表す文字列。カメラ映像が無ければ nil
    static func key(for project: Project) -> String? {
        guard let url = project.cameraURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return "\(url.lastPathComponent)|\(size)|\(project.manifest.media.cameraOffset)|\(project.manifest.media.duration)"
    }

    /// 前に調べて保存した記録。無いか、別の映像のものなら nil
    static func cached(project: Project) -> AvatarBodyTrack? {
        guard let key = key(for: project) else { return nil }
        let url = project.avatarDirectory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let track = try? PropertyListDecoder().decode(AvatarBodyTrack.self, from: data),
              track.version == version, track.key == key, track.values.count % stride == 0,
              track.values.allSatisfy(\.isFinite)
        else { return nil }
        return track
    }

    /// 保存した記録があれば使い、無ければカメラ映像を調べて保存する。カメラ映像が無いか、中止したら nil
    static func load(project: Project, progress: (@Sendable (Double) -> Void)? = nil) async -> AvatarBodyTrack? {
        if let track = cached(project: project) { return track }
        guard let key = key(for: project), let url = project.cameraURL else { return nil }
        let frames = await CameraMotionAnalyzer.read(
            cameraURL: url, offset: project.manifest.media.cameraOffset, duration: project.manifest.media.duration, progress: progress
        )
        guard let frames, !Task.isCancelled else { return nil }
        let track = AvatarBodyTrack(key: key, poses: CameraMotionAnalyzer.poses(from: frames))
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(track) {
            try? FileManager.default.createDirectory(at: project.avatarDirectory, withIntermediateDirectories: true)
            try? data.write(to: project.avatarDirectory.appendingPathComponent(fileName), options: .atomic)
        }
        return track
    }
}

// MARK: - 映像を調べる

/// カメラ映像から、人の頭・肩・腕の位置と、顔（口・目・眉）の形を読み取る。処理はこの Mac の中で行う（Vision）
public enum CameraMotionAnalyzer {
    /// 映像 1 枚から読み取った関節の位置。縦を 1 とした座標（x: 右、y: 上）。見つからなかった関節は nil
    public struct Frame: Equatable, Sendable {
        /// 顔の形。どれも、顔の大きさによらない比で表す
        public struct Face: Equatable, Sendable {
            /// 口の開き（くちびるの内側の高さ ÷ 口の幅）
            public var mouth: Float
            /// 目の開き（目の高さ ÷ 目の幅。左右の平均）
            public var eye: Float
            /// 口の幅 ÷ 目の間隔
            public var width: Float
            /// 眉の高さ（目から眉までの距離 ÷ 目の間隔）
            public var brow: Float?

            public init(mouth: Float, eye: Float, width: Float, brow: Float? = nil) {
                self.mouth = mouth
                self.eye = eye
                self.width = width
                self.brow = brow
            }
        }

        /// 顔の形。顔の細かい所が読み取れなければ nil
        public var face: Face?
        public struct Side: Equatable, Sendable {
            public var eye: SIMD2<Float>?
            public var shoulder: SIMD2<Float>?
            public var elbow: SIMD2<Float>?
            public var wrist: SIMD2<Float>?

            public init(eye: SIMD2<Float>? = nil, shoulder: SIMD2<Float>? = nil, elbow: SIMD2<Float>? = nil, wrist: SIMD2<Float>? = nil) {
                self.eye = eye
                self.shoulder = shoulder
                self.elbow = elbow
                self.wrist = wrist
            }
        }

        public var nose: SIMD2<Float>?
        /// 体の左側と右側（Vision の呼び方のまま。画面のどちら側に映っているかは、位置から決める）
        public var left = Side()
        public var right = Side()

        public init(nose: SIMD2<Float>? = nil, left: Side = Side(), right: Side = Side(), face: Face? = nil) {
            self.nose = nose
            self.left = left
            self.right = right
            self.face = face
        }
    }

    /// 関節として扱う確かさの下限
    private static let confidence: Float = 0.3

    /// 映像 1 枚から、いちばん大きく映っている人の関節を読み取る。人がいなければ nil
    public static func detect(in buffer: CVPixelBuffer, orientation: CGImagePropertyOrientation = .up) -> Frame? {
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: orientation)
        var width = Float(CVPixelBufferGetWidth(buffer)), height = Float(CVPixelBufferGetHeight(buffer))
        if [.left, .right, .leftMirrored, .rightMirrored].contains(orientation) { swap(&width, &height) }
        return detect(handler: handler, aspect: height > 0 ? width / height : 1)
    }

    public static func detect(in image: CGImage) -> Frame? {
        detect(handler: VNImageRequestHandler(cgImage: image), aspect: image.height > 0 ? Float(image.width) / Float(image.height) : 1)
    }

    private static func detect(handler: VNImageRequestHandler, aspect: Float) -> Frame? {
        let request = VNDetectHumanBodyPoseRequest()
        let faceRequest = VNDetectFaceLandmarksRequest()
        guard (try? handler.perform([request, faceRequest])) != nil else { return nil }
        let face = face(from: faceRequest.results ?? [], aspect: aspect)
        let observations = request.results ?? []
        var best: (frame: Frame, size: Float)?
        for observation in observations {
            guard let points = try? observation.recognizedPoints(.all) else { continue }
            func point(_ name: VNHumanBodyPoseObservation.JointName) -> SIMD2<Float>? {
                guard let p = points[name], p.confidence >= confidence else { return nil }
                return SIMD2(Float(p.location.x) * aspect, Float(p.location.y))
            }
            let frame = Frame(
                nose: point(.nose),
                left: .init(eye: point(.leftEye), shoulder: point(.leftShoulder), elbow: point(.leftElbow), wrist: point(.leftWrist)),
                right: .init(eye: point(.rightEye), shoulder: point(.rightShoulder), elbow: point(.rightElbow), wrist: point(.rightWrist))
            )
            // 大きく映っている人（肩幅、無ければ目の間隔）を選ぶ
            var size: Float = 0
            if let a = frame.left.shoulder, let b = frame.right.shoulder { size = simd_distance(a, b) }
            else if let a = frame.left.eye, let b = frame.right.eye { size = simd_distance(a, b) * 0.5 }
            guard size > 0 else { continue }
            if best == nil || size > best!.size { best = (frame, size) }
        }
        // 体が見つからなくても、顔だけ読み取れていれば、顔は使う
        guard var frame = best?.frame ?? (face != nil ? Frame() : nil) else { return nil }
        frame.face = face
        return frame
    }

    /// いちばん大きく映っている顔の、口・目・眉の形
    private static func face(from observations: [VNFaceObservation], aspect: Float) -> Frame.Face? {
        let largest = observations.filter { $0.confidence >= 0.5 }
            .max { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }
        guard let marks = largest?.landmarks else { return nil }
        let size = CGSize(width: CGFloat(aspect) * 1000, height: 1000)
        func points(_ region: VNFaceLandmarkRegion2D?) -> [SIMD2<Float>] {
            (region?.pointsInImage(imageSize: size) ?? []).map { SIMD2(Float($0.x), Float($0.y)) / 1000 }
        }
        func center(_ p: [SIMD2<Float>]) -> SIMD2<Float> { p.reduce(SIMD2<Float>.zero, +) / Float(max(p.count, 1)) }
        func extent(_ p: [SIMD2<Float>], _ axis: SIMD2<Float>) -> Float {
            let values = p.map { simd_dot($0, axis) }
            return (values.max() ?? 0) - (values.min() ?? 0)
        }
        let outer = points(marks.outerLips), inner = points(marks.innerLips)
        let leftEye = points(marks.leftEye), rightEye = points(marks.rightEye)
        guard outer.count >= 4, inner.count >= 3, leftEye.count >= 4, rightEye.count >= 4 else { return nil }
        let a = center(leftEye), b = center(rightEye)
        let gap = simd_distance(a, b)
        guard gap > 0.004 else { return nil }
        // 顔の横の向き（目と目を結ぶ線）と、縦の向き
        var along = (b - a) / gap
        if along.x < 0 { along = -along }
        let across = SIMD2<Float>(-along.y, along.x)
        let width = extent(outer, along)
        let leftWidth = extent(leftEye, along), rightWidth = extent(rightEye, along)
        guard width > 0.002, leftWidth > 0.0005, rightWidth > 0.0005 else { return nil }
        let brows = points(marks.leftEyebrow) + points(marks.rightEyebrow)
        let result = Frame.Face(
            mouth: extent(inner, across) / width,
            eye: (extent(leftEye, across) / leftWidth + extent(rightEye, across) / rightWidth) / 2,
            width: width / gap,
            brow: brows.count >= 4 ? simd_dot(center(brows) - (a + b) / 2, across) / gap : nil
        )
        guard result.mouth.isFinite, result.eye.isFinite, result.width.isFinite, result.brow?.isFinite ?? true else { return nil }
        return result
    }

    /// カメラ映像を先頭から読み、1/15 秒ごとの関節を返す。並びは素材時刻（画面映像の先頭が 0）。中止したら nil
    public static func read(cameraURL: URL, offset: Double, duration: Double, progress: (@Sendable (Double) -> Void)? = nil) async -> [Frame?]? {
        guard duration.isFinite, duration > 0, offset.isFinite else { return nil }
        let rate = AvatarBodyTrack.rate
        let total = Int((min(duration, VoiceLevels.longest) * rate).rounded(.up)) + 1
        let asset = AVURLAsset(url: cameraURL)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset)
        else { return nil }
        let length = (try? await asset.load(.duration).seconds) ?? duration
        let orientation = Self.orientation(of: (try? await track.load(.preferredTransform)) ?? .identity)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var frames = [Frame?](repeating: nil, count: total)
        var filled = [Bool](repeating: false, count: total)
        var lastReport = 0.0
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                return nil
            }
            let seconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard seconds.isFinite, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let index = Int(((seconds + offset) * rate).rounded())
            // 1/15 秒に 1 枚だけ調べる（あいだの映像は読み飛ばす）
            guard index >= 0, index < total, !filled[index] else { continue }
            filled[index] = true
            frames[index] = autoreleasepool { detect(in: buffer, orientation: orientation) }
            if let progress, length > 0, seconds - lastReport > 0.5 {
                lastReport = seconds
                progress(min(max(seconds / length, 0), 1))
            }
        }
        guard reader.status != .failed else { return nil }
        progress?(1)
        return frames
    }

    private static func orientation(of t: CGAffineTransform) -> CGImagePropertyOrientation {
        if abs(t.a) < 0.5, abs(t.d) < 0.5 { return t.b > 0 ? .right : .left }
        return t.a < 0 ? .down : .up
    }

    // MARK: 関節から姿勢へ

    /// 関節の並びを、姿勢の並びに直す。ふだんの位置や向きを 0 として、そこからの動きにする。
    /// カメラに向かって座っている人を想定している
    public static func poses(from frames: [Frame?]) -> [AvatarBodyPose] {
        struct Raw {
            var head: SIMD3<Float>?      // yaw, pitch, roll
            var torso: SIMD3<Float>?     // lean, x, y
            var width: Float?
            var upper: [SIMD2<Float>?] = [nil, nil]   // 画面の右側・左側の、肩→ひじ
            var lower: [SIMD2<Float>?] = [nil, nil]   // ひじ→手首
        }
        let raws: [Raw] = frames.map { frame in
            var raw = Raw()
            guard let frame else { return raw }
            // 顔：目の線の傾きと、目の真ん中から見た鼻の位置
            if let a = frame.left.eye, let b = frame.right.eye, let nose = frame.nose {
                let (l, r) = a.x <= b.x ? (a, b) : (b, a)
                let gap = simd_distance(l, r)
                if gap > 0.004 {
                    let along = (r - l) / gap
                    let across = SIMD2<Float>(-along.y, along.x)
                    let v = nose - (l + r) / 2
                    // 鼻は、目の面より前に出ている。顔を横に向けると、そのぶん横へずれて見える
                    let yaw = atan(simd_dot(v, along) / gap / 0.55)
                    let pitch = -simd_dot(v, across) / gap / 0.55
                    raw.head = SIMD3(yaw, pitch, atan2(along.y, along.x))
                }
            }
            // 体：肩の線の傾きと、肩の真ん中の位置
            guard let a = frame.left.shoulder, let b = frame.right.shoulder else { return raw }
            let leftIsScreenRight = a.x >= b.x
            let (r, l) = leftIsScreenRight ? (a, b) : (b, a)
            let width = simd_distance(l, r)
            guard width > 0.02 else { return raw }
            raw.width = width
            let center = (l + r) / 2
            raw.torso = SIMD3(atan2(r.y - l.y, r.x - l.x), center.x, center.y)
            let sides = leftIsScreenRight ? [frame.left, frame.right] : [frame.right, frame.left]
            for (k, side) in sides.enumerated() {
                guard let shoulder = side.shoulder, let elbow = side.elbow else { continue }
                raw.upper[k] = (elbow - shoulder) / width
                if let wrist = side.wrist { raw.lower[k] = (wrist - elbow) / width }
            }
            return raw
        }

        func median(_ values: [Float]) -> Float? {
            guard !values.isEmpty else { return nil }
            return values.sorted()[values.count / 2]
        }
        func high(_ values: [Float], fallback: Float, _ range: ClosedRange<Float>) -> Float {
            guard values.count >= 8 else { return fallback }
            let sorted = values.sorted()
            return min(max(sorted[Int(Float(sorted.count - 1) * 0.95)], range.lowerBound), range.upperBound)
        }
        // ふだんの位置と向き
        let heads = raws.compactMap(\.head)
        let torsos = raws.compactMap(\.torso)
        let scale = median(raws.compactMap(\.width)) ?? 0.3
        let restHead = SIMD3<Float>(median(heads.map(\.x)) ?? 0, median(heads.map(\.y)) ?? 0, median(heads.map(\.z)) ?? 0)
        let restTorso = SIMD3<Float>(median(torsos.map(\.x)) ?? 0, median(torsos.map(\.y)) ?? 0.5, median(torsos.map(\.z)) ?? 0.5)
        // 腕の長さ（肩幅を 1 として）。いちばん長く映ったときが、カメラに対してまっすぐ横を向いたとき。
        // それより短く映っていたら、そのぶんカメラのほうへ向いているとみなす
        let upperLength = high(raws.flatMap { $0.upper.compactMap { $0.map { simd_length($0) } } }, fallback: 0.85, 0.45...1.2)
        let lowerLength = high(raws.flatMap { $0.lower.compactMap { $0.map { simd_length($0) } } }, fallback: 0.75, 0.4...1.1)
        func direction(_ v: SIMD2<Float>, length: Float) -> SIMD3<Float> {
            let flat = simd_length(v)
            let depth = (max(length * length - flat * flat, 0)).squareRoot()
            return simd_normalize(SIMD3(v.x, v.y, depth) + SIMD3(0, -0.0001, 0))
        }

        let count = raws.count
        /// 値と確かさの並びを、見つからなかった所を前後から補いながら、なめらかにする
        func smooth(_ values: [Float?], time: Double) -> (values: [Float], weight: [Float]) {
            var sum = values.map { $0 ?? 0 }
            var weight: [Float] = values.map { $0 == nil ? 0 : 1 }
            let a = Float(1 - exp(-1 / (AvatarBodyTrack.rate * time)))
            for pass in 0..<2 {
                var s: Float = 0, w: Float = 0
                for step in 0..<count {
                    let i = pass == 0 ? step : count - 1 - step
                    s += (sum[i] - s) * a
                    w += (weight[i] - w) * a
                    sum[i] = s
                    weight[i] = w
                }
            }
            return (zip(sum, weight).map { $1 > 0.02 ? $0 / $1 : 0 }, weight)
        }
        /// 確かさを、はっきりした 0...1 にする（半端に映った腕で、ふらつかないように）
        func firm(_ w: Float) -> Float {
            let x = min(max((w - 0.35) / 0.45, 0), 1)
            return x * x * (3 - 2 * x)
        }

        let limit: Float = 1.1
        func clamp(_ v: Float, _ bound: Float) -> Float { min(max(v, -bound), bound) }
        let yaw = smooth(raws.map { $0.head.map { clamp($0.x - restHead.x, limit) } }, time: 0.12)
        let pitch = smooth(raws.map { $0.head.map { clamp($0.y - restHead.y, 0.8) } }, time: 0.12)
        let roll = smooth(raws.map { $0.head.map { clamp($0.z - restHead.z, 0.8) } }, time: 0.12)
        let lean = smooth(raws.map { $0.torso.map { clamp($0.x - restTorso.x, 0.6) } }, time: 0.15)
        let shiftX = smooth(raws.map { $0.torso.map { clamp(($0.y - restTorso.y) / scale, 1.5) } }, time: 0.15)
        let shiftY = smooth(raws.map { $0.torso.map { clamp(($0.z - restTorso.z) / scale, 1.5) } }, time: 0.15)

        // 顔：口の開き・目の閉じ具合・笑顔・眉。この映像での、ふだんの形からの変わり方にする
        func unit(_ value: Float) -> Float { min(max(value, 0), 1) }
        func level(_ values: [Float], _ fraction: Float) -> Float? {
            guard values.count >= 4 else { return nil }
            let sorted = values.sorted()
            return sorted[Int(Float(sorted.count - 1) * fraction)]
        }
        let faces = frames.map { $0?.face }
        let mouths = faces.compactMap { $0?.mouth }
        // 口を閉じているときの値と、大きく開けたときの値
        let closed = level(mouths, 0.1) ?? 0.04
        let opened = max(level(mouths, 0.97) ?? 0, closed + 0.3)
        let eyeOpen = median(faces.compactMap { $0?.eye }) ?? 0.3
        let mouthWidth = median(faces.compactMap { $0?.width }) ?? 0.8
        let browRest = median(faces.compactMap { $0?.brow }) ?? 0.3
        let mouth = smooth(faces.map { $0.map { unit(($0.mouth - closed - 0.04) / (opened - closed - 0.04)) } }, time: 0.035)
        let eyes = smooth(faces.map { $0.map { unit((0.72 * eyeOpen - $0.eye) / max(0.3 * eyeOpen, 0.01)) } }, time: 0.03)
        let smile = smooth(faces.map { $0.map { unit(($0.width / max(mouthWidth, 0.01) - 1.06) / 0.2) } }, time: 0.25)
        let brow = smooth(faces.map { $0.flatMap { $0.brow.map { clamp(($0 - browRest) / 0.07, 1) } } }, time: 0.2)

        var arms: [[(SIMD3<Float>, SIMD3<Float>, Float, Float)]] = []
        for k in 0..<2 {
            let upper = raws.map { $0.upper[k].map { direction($0, length: upperLength) } }
            let lower = raws.map { $0.lower[k].map { direction($0, length: lowerLength) } }
            let ux = smooth(upper.map { $0?.x }, time: 0.1), uy = smooth(upper.map { $0?.y }, time: 0.1), uz = smooth(upper.map { $0?.z }, time: 0.1)
            let lx = smooth(lower.map { $0?.x }, time: 0.1), ly = smooth(lower.map { $0?.y }, time: 0.1), lz = smooth(lower.map { $0?.z }, time: 0.1)
            arms.append((0..<count).map { i in
                (SIMD3(ux.values[i], uy.values[i], uz.values[i]), SIMD3(lx.values[i], ly.values[i], lz.values[i]), firm(ux.weight[i]), firm(lx.weight[i]))
            })
        }

        return (0..<count).map { i in
            var pose = AvatarBodyPose()
            pose.head = firm(yaw.weight[i])
            pose.torso = firm(lean.weight[i])
            pose.headYaw = yaw.values[i]
            pose.headPitch = pitch.values[i]
            // 顔の傾きは、体の傾きからの差にする（体ごと傾いたぶんは、体の側で付ける）
            pose.headRoll = roll.values[i] - lean.values[i] * pose.torso
            pose.lean = lean.values[i]
            pose.shiftX = shiftX.values[i]
            pose.shiftY = shiftY.values[i]
            func arm(_ a: (SIMD3<Float>, SIMD3<Float>, Float, Float)) -> AvatarBodyPose.Arm {
                func unit(_ v: SIMD3<Float>) -> SIMD3<Float> { simd_length(v) > 0.0001 ? simd_normalize(v) : SIMD3(0, -1, 0) }
                return .init(upper: unit(a.0), lower: unit(a.1), weight: a.2, lowerWeight: min(a.2, a.3))
            }
            pose.screenRight = arm(arms[0][i])
            pose.screenLeft = arm(arms[1][i])
            pose.face = firm(mouth.weight[i])
            pose.mouth = mouth.values[i]
            pose.eyes = eyes.values[i]
            pose.smile = smile.values[i]
            pose.brow = brow.weight[i] > 0.02 ? brow.values[i] : 0
            return pose
        }
    }
}

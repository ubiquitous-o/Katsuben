import Foundation
import simd

// MARK: - 体のアニメーション（3D モデルの体に付ける、用意された動き）

/// 体のアニメーションで動かす骨。名前は、VRM の人型の骨の名前（VRM 1.0 の呼び方）。
/// 並びは、親が子より先に来る
public enum AvatarMotionBone: String, CaseIterable, Sendable {
    case hips, spine, chest, upperChest, neck, head
    case leftShoulder, leftUpperArm, leftLowerArm, leftHand
    case rightShoulder, rightUpperArm, rightLowerArm, rightHand
    case leftUpperLeg, leftLowerLeg, leftFoot, leftToes
    case rightUpperLeg, rightLowerLeg, rightFoot, rightToes
    case leftThumbMetacarpal, leftThumbProximal, leftThumbDistal
    case leftIndexProximal, leftIndexIntermediate, leftIndexDistal
    case leftMiddleProximal, leftMiddleIntermediate, leftMiddleDistal
    case leftRingProximal, leftRingIntermediate, leftRingDistal
    case leftLittleProximal, leftLittleIntermediate, leftLittleDistal
    case rightThumbMetacarpal, rightThumbProximal, rightThumbDistal
    case rightIndexProximal, rightIndexIntermediate, rightIndexDistal
    case rightMiddleProximal, rightMiddleIntermediate, rightMiddleDistal
    case rightRingProximal, rightRingIntermediate, rightRingDistal
    case rightLittleProximal, rightLittleIntermediate, rightLittleDistal

    /// allCases の中での位置
    public var index: Int { Self.indexes[self] ?? 0 }

    private static let indexes: [AvatarMotionBone: Int] = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })

    /// 親の骨。腰には無い
    public var parent: AvatarMotionBone? {
        switch self {
        case .hips: nil
        case .spine: .hips
        case .chest: .spine
        case .upperChest: .chest
        case .neck: .upperChest
        case .head: .neck
        case .leftShoulder, .rightShoulder: .upperChest
        case .leftUpperArm: .leftShoulder
        case .leftLowerArm: .leftUpperArm
        case .leftHand: .leftLowerArm
        case .rightUpperArm: .rightShoulder
        case .rightLowerArm: .rightUpperArm
        case .rightHand: .rightLowerArm
        case .leftUpperLeg, .rightUpperLeg: .hips
        case .leftLowerLeg: .leftUpperLeg
        case .leftFoot: .leftLowerLeg
        case .leftToes: .leftFoot
        case .rightLowerLeg: .rightUpperLeg
        case .rightFoot: .rightLowerLeg
        case .rightToes: .rightFoot
        case .leftThumbMetacarpal, .leftIndexProximal, .leftMiddleProximal, .leftRingProximal, .leftLittleProximal: .leftHand
        case .leftThumbProximal: .leftThumbMetacarpal
        case .leftThumbDistal: .leftThumbProximal
        case .leftIndexIntermediate: .leftIndexProximal
        case .leftIndexDistal: .leftIndexIntermediate
        case .leftMiddleIntermediate: .leftMiddleProximal
        case .leftMiddleDistal: .leftMiddleIntermediate
        case .leftRingIntermediate: .leftRingProximal
        case .leftRingDistal: .leftRingIntermediate
        case .leftLittleIntermediate: .leftLittleProximal
        case .leftLittleDistal: .leftLittleIntermediate
        case .rightThumbMetacarpal, .rightIndexProximal, .rightMiddleProximal, .rightRingProximal, .rightLittleProximal: .rightHand
        case .rightThumbProximal: .rightThumbMetacarpal
        case .rightThumbDistal: .rightThumbProximal
        case .rightIndexIntermediate: .rightIndexProximal
        case .rightIndexDistal: .rightIndexIntermediate
        case .rightMiddleIntermediate: .rightMiddleProximal
        case .rightMiddleDistal: .rightMiddleIntermediate
        case .rightRingIntermediate: .rightRingProximal
        case .rightRingDistal: .rightRingIntermediate
        case .rightLittleIntermediate: .rightLittleProximal
        case .rightLittleDistal: .rightLittleIntermediate
        }
    }

    /// Mixamo の骨格（mixamorig）での名前
    var mixamoName: String {
        switch self {
        case .hips: return "Hips"
        case .spine: return "Spine"
        case .chest: return "Spine1"
        case .upperChest: return "Spine2"
        case .neck: return "Neck"
        case .head: return "Head"
        case .leftToes: return "LeftToeBase"
        case .rightToes: return "RightToeBase"
        default: break
        }
        let name = rawValue
        let isLeft = name.hasPrefix("left")
        let side = isLeft ? "Left" : "Right"
        let part = String(name.dropFirst(isLeft ? 4 : 5))
        switch part {
        case "Shoulder": return side + "Shoulder"
        case "UpperArm": return side + "Arm"
        case "LowerArm": return side + "ForeArm"
        case "Hand": return side + "Hand"
        case "UpperLeg": return side + "UpLeg"
        case "LowerLeg": return side + "Leg"
        case "Foot": return side + "Foot"
        default: break
        }
        // 指：Mixamo は付け根から 1・2・3。VRM の親指は、付け根から Metacarpal・Proximal・Distal
        let fingers = [("Thumb", "Thumb"), ("Index", "Index"), ("Middle", "Middle"), ("Ring", "Ring"), ("Little", "Pinky")]
        for (ours, theirs) in fingers where part.hasPrefix(ours) {
            let joint = String(part.dropFirst(ours.count))
            let number: Int
            switch joint {
            case "Metacarpal": number = 1
            case "Proximal": number = ours == "Thumb" ? 2 : 1
            case "Intermediate": number = 2
            default: number = 3
            }
            return "\(side)Hand\(theirs)\(number)"
        }
        return name
    }
}

/// ある時刻の体の姿勢。骨ごとの回転を、T 字に立った姿勢からの回転で表す。
/// 回転の軸は、体の向きで表す（x: 体の左、y: 上、z: 体の前）。子の骨の回転は、親の骨が回ったあとに重ねる
public struct AvatarMotionPose: Equatable, Sendable {
    public static let identity = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

    /// 骨ごとの回転。並びは AvatarMotionBone.allCases
    public var rotations: [simd_quatf]
    /// 腰の位置の、立った姿勢からのずれ（立った姿勢での腰の高さを 1 として）
    public var hips: SIMD3<Float>
    /// この姿勢をどれだけ使うか（0...1）。残りは、ふだんの姿勢
    public var weight: Float

    public init(rotations: [simd_quatf]? = nil, hips: SIMD3<Float> = .zero, weight: Float = 1) {
        self.rotations = rotations ?? [simd_quatf](repeating: Self.identity, count: AvatarMotionBone.allCases.count)
        self.hips = hips
        self.weight = weight
    }

    public func rotation(_ bone: AvatarMotionBone) -> simd_quatf {
        let i = bone.index
        return i < rotations.count ? rotations[i] : Self.identity
    }

    /// 親の骨の回転も重ねた、骨の向き（T 字に立った姿勢を基準に）
    public func worldRotation(_ bone: AvatarMotionBone) -> simd_quatf {
        var result = rotation(bone)
        var current = bone.parent
        while let b = current {
            result = rotation(b) * result
            current = b.parent
        }
        return result
    }

    /// 2 つの姿勢のあいだ。t が 0 で a、1 で b
    public static func blend(_ a: AvatarMotionPose, _ b: AvatarMotionPose, _ t: Float) -> AvatarMotionPose {
        let t = min(max(t, 0), 1)
        if t <= 0 { return a }
        if t >= 1 { return b }
        var out = a
        let count = min(a.rotations.count, b.rotations.count)
        for i in 0..<count { out.rotations[i] = simd_slerp(a.rotations[i], b.rotations[i], t) }
        out.hips = a.hips + (b.hips - a.hips) * t
        out.weight = a.weight + (b.weight - a.weight) * t
        return out
    }
}

/// 体のアニメーション 1 本。1/30 秒ごとの姿勢を持つ
public struct AvatarMotionClip: Equatable, Sendable, Identifiable {
    public static let rate = 30.0

    /// どんな場面で使うか
    public enum Category: String, CaseIterable, Sendable {
        /// 話していないあいだの立ち姿
        case idle
        /// 話しているあいだの身ぶり
        case talk
        /// あいさつ（手を振る、おじぎ）
        case greeting
        /// うなずく、同意する
        case agree
        /// 考える、問いかける
        case think
        /// 喜ぶ
        case happy
        /// 示す、説明する
        case present
        /// 驚く
        case surprise
        /// 否定する、怒る
        case dismiss
        /// 悲しむ
        case sad

        public var label: String {
            switch self {
            case .idle: L("待機", "Idle")
            case .talk: L("会話", "Talking")
            case .greeting: L("あいさつ", "Greeting")
            case .agree: L("同意", "Agreeing")
            case .think: L("思考・問いかけ", "Thinking")
            case .happy: L("喜び", "Joy")
            case .present: L("説明・強調", "Presenting")
            case .surprise: L("驚き", "Surprise")
            case .dismiss: L("否定・怒り", "Dismissing")
            case .sad: L("悲しみ", "Sorrow")
            }
        }

        /// アニメーションの名前（ファイル名）から、使う場面を決める。決められなければ、話しているあいだの身ぶり
        public static func guess(name: String) -> Category {
            let lower = name.lowercased()
            let words = Set(lower.split { !$0.isLetter }.map(String.init))
            // 英字の語は、名前の中の語の頭に合うか（「bow」が「elbow」に合わないように）。ほかの語は、含まれるか
            func has(_ parts: [String]) -> Bool {
                parts.contains { part in
                    part.allSatisfy(\.isASCII) ? words.contains { $0.hasPrefix(part) } : lower.contains(part)
                }
            }
            if has(["wav", "greet", "hello", "bow", "salut", "goodbye", "あいさつ", "挨拶", "手を振"]) { return .greeting }
            if has(["think", "thought", "ponder", "confus", "shrug", "wonder", "考え"]) { return .think }
            if has(["agree", "nod", "acknowledg", "approv", "うなず", "同意"]) || words.contains("yes") { return .agree }
            if has(["happy", "joy", "excit", "cheer", "clap", "victory", "laugh", "celebrat", "喜"]) { return .happy }
            if has(["crazy", "surpris", "shock", "amaz", "terrif", "驚"]) { return .surprise }
            if has(["dismiss", "angry", "anger", "annoy", "refus", "reject", "shak", "disagree", "否定", "怒"]) || words.contains("no") { return .dismiss }
            if has(["sad", "cry", "defeat", "disappoint", "depress", "悲"]) { return .sad }
            if has(["forward", "point", "present", "explain", "show", "説明"]) { return .present }
            if has(["idle", "breath", "待機"]), !has(["talk", "speak", "convers"]) { return .idle }
            return .talk
        }
    }

    /// 名前（読み込んだファイルの名前から、拡張子を除いたもの）
    public var name: String
    public var category: Category
    /// 姿勢の個数
    public var frames: Int
    /// 姿勢ごとの、骨の回転。骨の並びは AvatarMotionBone.allCases。姿勢ごとに続けて並べる
    var rotations: [simd_quatf]
    /// 姿勢ごとの、腰の位置のずれ
    var hips: [SIMD3<Float>]

    public var id: String { name }
    public var duration: Double { Double(max(frames - 1, 0)) / Self.rate }

    public init(name: String, category: Category? = nil, poses: [AvatarMotionPose]) {
        self.name = name
        self.category = category ?? Category.guess(name: name)
        frames = poses.count
        let count = AvatarMotionBone.allCases.count
        rotations = poses.flatMap { pose in (0..<count).map { $0 < pose.rotations.count ? pose.rotations[$0] : AvatarMotionPose.identity } }
        hips = poses.map(\.hips)
    }

    /// time の姿勢。前後の姿勢のあいだを、なめらかにつなぐ。はじめより前と終わりより後は、端の姿勢
    public func pose(at time: Double) -> AvatarMotionPose {
        guard frames > 0, time.isFinite else { return AvatarMotionPose(weight: 0) }
        let position = min(max(time * Self.rate, 0), Double(frames - 1))
        let i = Int(position)
        let j = min(i + 1, frames - 1)
        let f = Float(position - Double(i))
        let count = AvatarMotionBone.allCases.count
        var pose = AvatarMotionPose()
        for k in 0..<count {
            let a = rotations[i * count + k]
            pose.rotations[k] = f > 0 ? simd_slerp(a, rotations[j * count + k], f) : a
        }
        pose.hips = hips[i] + (hips[j] - hips[i]) * f
        return pose
    }
}

// MARK: - この Mac のアニメーション置き場

/// 読み込んだ体のアニメーションを置く場所。アニメーションのファイルは、プロジェクトにもアプリにも入れない
/// （配布元が、ファイルそのものの再配布を認めていないものが多い）
public enum AvatarMotionLibrary {
    public static var directory: URL {
        // テストでは、別の場所を置き場にする
        if let path = ProcessInfo.processInfo.environment["KATSUBEN_ANIMATIONS"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Katsuben/animations", isDirectory: true)
    }

    public enum ImportError: LocalizedError {
        case noAnimation

        public var errorDescription: String? {
            switch self {
            case .noAnimation:
                L("読み込めるアニメーションがありません。Mixamo の骨格（mixamorig）を使用した、バイナリ形式の FBX ファイルを選択してください。", "No animation could be imported. Choose binary FBX files that use the Mixamo skeleton (mixamorig).")
            }
        }
    }

    /// 1 つのファイルの大きさの上限と、置ける本数の上限
    static let maxFileSize = 64 * 1024 * 1024
    static let maxFiles = 200

    /// ふつうのファイル（フォルダでもリンクでもない）で、大きすぎないか
    static func isUsable(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= maxFileSize
        else { return false }
        return true
    }

    /// 置いてあるアニメーションのファイル。名前の順
    public static func files(in root: URL = directory) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names
            .filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".fbx") && Project.isContained($0, in: root) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .prefix(maxFiles)
            .map { root.appendingPathComponent($0) }
            .filter(isUsable)
    }

    /// 置いてあるアニメーションが、どれかを表す文字列。ファイルが増えたり変わったりすると変わる
    public static func stamp(in root: URL = directory) -> String {
        files(in: root).map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return "\(url.lastPathComponent)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)"
        }.joined(separator: "\n")
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: AvatarMotionClip] = [:]

    /// 置いてあるアニメーションを読む。読めないファイルは飛ばす。時間がかかるので、メインスレッドの外から呼ぶ
    public static func clips(in root: URL = directory) -> [AvatarMotionClip] {
        var clips: [AvatarMotionClip] = []
        var seen: Set<String> = []
        for url in files(in: root) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let key = "\(url.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)"
            lock.lock()
            let cached = cache[key]
            lock.unlock()
            var clip = cached
            if clip == nil {
                clip = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap {
                    FBXAnimation.clip(data: $0, name: url.deletingPathExtension().lastPathComponent)
                }
                if let clip {
                    lock.lock()
                    if cache.count > maxFiles * 2 { cache.removeAll() }
                    cache[key] = clip
                    lock.unlock()
                }
            }
            if let clip, seen.insert(clip.name).inserted { clips.append(clip) }
        }
        return clips
    }

    /// アニメーションのファイル（またはファイルの入ったフォルダ）を、置き場にコピーする。同じ名前のものは置き換える。
    /// 読み込めた本数を返す。1 本も読めなければ、エラー
    @discardableResult
    public static func importFiles(_ sources: [URL], into root: URL = directory) throws -> Int {
        let files = FileManager.default
        var candidates: [URL] = []
        for source in sources {
            var isDirectory: ObjCBool = false
            guard files.fileExists(atPath: source.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let names = ((try? files.contentsOfDirectory(atPath: source.path)) ?? []).sorted()
                candidates += names.filter { !$0.hasPrefix(".") }.map { source.appendingPathComponent($0) }
            } else {
                candidates.append(source)
            }
        }
        candidates = candidates.filter { $0.pathExtension.lowercased() == "fbx" && Project.isSafeFileName($0.lastPathComponent) && isUsable($0) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        var imported = 0
        for source in candidates.prefix(maxFiles) {
            // アニメーションとして読めるものだけを置く
            guard let data = try? Data(contentsOf: source, options: .mappedIfSafe),
                  FBXAnimation.clip(data: data, name: source.deletingPathExtension().lastPathComponent) != nil
            else { continue }
            let target = root.appendingPathComponent(source.lastPathComponent)
            let temporary = root.appendingPathComponent(".\(UUID().uuidString).fbx")
            do {
                try data.write(to: temporary, options: .atomic)
                if files.fileExists(atPath: target.path) {
                    _ = try files.replaceItemAt(target, withItemAt: temporary)
                } else {
                    try files.moveItem(at: temporary, to: target)
                }
                imported += 1
            } catch {
                try? files.removeItem(at: temporary)
                throw error
            }
        }
        guard imported > 0 else { throw ImportError.noAnimation }
        return imported
    }
}

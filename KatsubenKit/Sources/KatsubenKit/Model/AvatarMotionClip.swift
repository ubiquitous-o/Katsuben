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

    /// 体の左の側の骨か、右の側の骨か。まんなかの骨は nil
    public var isLeft: Bool? {
        if rawValue.hasPrefix("left") { return true }
        if rawValue.hasPrefix("right") { return false }
        return nil
    }

    /// 手もとの動きで動かす骨か（上腕・前腕・手・指）
    public var isArm: Bool {
        guard isLeft != nil else { return false }
        return !["Shoulder", "Leg", "Foot", "Toes"].contains { rawValue.hasSuffix($0) }
    }

    /// 指の骨か
    public var isFinger: Bool {
        ["Thumb", "Index", "Middle", "Ring", "Little"].contains { rawValue.contains($0) }
    }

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
        /// 動画の最後のあいさつ（手を振る、おじぎ）
        case greeting

        public var label: String {
            switch self {
            case .idle: L("待機", "Idle")
            case .talk: L("会話", "Talking")
            case .greeting: L("最後のあいさつ", "Closing Greeting")
            }
        }
    }

    /// 名前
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

    public init(name: String, category: Category = .talk, poses: [AvatarMotionPose]) {
        self.name = name
        self.category = category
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

import Foundation
import simd

// MARK: - アプリに入っている体のアニメーション

/// アプリに入っている体のアニメーションを、コードで作る。
/// どれも Katsuben のために作った動きで、ほかの配布物のデータは入っていない（アニメーションのファイルを同梱しない）。
/// 立ち姿（待機）を土台にして、腕・頭・上半身・腰の動きを、時刻ごとの姿勢（キー）で足す
enum AvatarMotionAuthor {
    /// 腕の姿勢（キー）。向きは、体の向きで表す（x: 体の外側、y: 上、z: 前）。左右どちらの腕にも、同じ数値を使う
    struct Arm {
        var time: Double
        /// 上腕と前腕の向き
        var upper: SIMD3<Float>
        var lower: SIMD3<Float>
        /// 手のひらを向ける先。決めないなら nil（腕なりの向き）
        var palm: SIMD3<Float>?
        /// 手首を、手のひらの側へ曲げる角度（度）
        var flex: Float = 0
        /// 指の曲げ具合（0: 伸ばす、1: にぎる）
        var fingers: Float = 0.3
        /// この姿勢をどれだけ使うか（0: 立ち姿のまま、1: この姿勢）
        var weight: Float = 1

        var values: [Float] {
            let p = palm ?? .zero
            return [upper.x, upper.y, upper.z, lower.x, lower.y, lower.z, p.x, p.y, p.z, palm == nil ? 0 : 1, flex, fingers, weight]
        }
    }

    /// 頭や上半身の回転（度）。pitch: 前へ倒す、yaw: 体の左へ向ける、roll: 体の右へ傾ける
    struct Turn {
        var time: Double
        var pitch: Float = 0
        var yaw: Float = 0
        var roll: Float = 0

        var values: [Float] { [pitch, yaw, roll] }
    }

    /// 腰の位置のずれ（立った姿勢での腰の高さを 1 として）。x: 体の左、y: 上、z: 前
    struct Shift {
        var time: Double
        var x: Float = 0
        var y: Float = 0
        var z: Float = 0

        var values: [Float] { [x, y, z] }
    }

    struct Gesture {
        var name: String
        var category: AvatarMotionClip.Category
        var duration: Double
        var left: [Arm] = []
        var right: [Arm] = []
        var head: [Turn] = []
        var torso: [Turn] = []
        var hips: [Shift] = []
    }

    // MARK: キーのあいだ

    /// キーのあいだの値。前後のキーも見て、なめらかにつなぐ
    static func sample(_ keys: [(time: Double, values: [Float])], at time: Double) -> [Float]? {
        guard let first = keys.first, let last = keys.last else { return nil }
        if time <= first.time { return first.values }
        if time >= last.time { return last.values }
        var i = 0
        while i + 2 < keys.count, keys[i + 1].time <= time { i += 1 }
        let a = keys[i], b = keys[i + 1]
        let span = b.time - a.time
        guard span > 1e-6, a.values.count == b.values.count else { return b.values }
        let count = a.values.count
        func slope(_ index: Int) -> [Float] {
            guard index > 0, index + 1 < keys.count, keys[index - 1].values.count == count, keys[index + 1].values.count == count else {
                return [Float](repeating: 0, count: count)
            }
            let width = Float(keys[index + 1].time - keys[index - 1].time)
            guard width > 1e-6 else { return [Float](repeating: 0, count: count) }
            return (0..<count).map { (keys[index + 1].values[$0] - keys[index - 1].values[$0]) / width }
        }
        let ma = slope(i), mb = slope(i + 1)
        let u = Float((time - a.time) / span)
        let u2 = u * u, u3 = u2 * u
        let h00 = 2 * u3 - 3 * u2 + 1, h10 = u3 - 2 * u2 + u, h01 = -2 * u3 + 3 * u2, h11 = u3 - u2
        let s = Float(span)
        return (0..<count).map { h00 * a.values[$0] + h10 * s * ma[$0] + h01 * b.values[$0] + h11 * s * mb[$0] }
    }

    // MARK: 腕

    private static func degrees(_ value: Float) -> Float { value * .pi / 180 }
    private static let xAxis = SIMD3<Float>(1, 0, 0)
    private static let yAxis = SIMD3<Float>(0, 1, 0)
    private static let zAxis = SIMD3<Float>(0, 0, 1)

    private static func direction(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let length = simd_length(v)
        return length > 1e-4 && length.isFinite ? v / length : fallback
    }

    private static func smooth(_ low: Float, _ high: Float, _ x: Float) -> Float {
        let t = min(max((x - low) / (high - low), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// 左腕の、上腕・前腕・手の回転（T 字の姿勢から）。ひじは、体の前の側へだけ曲がるように、上腕をひねる
    static func arm(_ values: [Float]) -> (upper: simd_quatf, lower: simd_quatf, hand: simd_quatf) {
        let upper = direction(SIMD3(values[0], values[1], values[2]), fallback: -yAxis)
        let lower = direction(SIMD3(values[3], values[4], values[5]), fallback: upper)
        let shoulder = simd_quatf(from: xAxis, to: upper)
        var local = shoulder.inverse.act(lower)
        let bend = (local.y * local.y + local.z * local.z).squareRoot()
        let roll = atan2(local.y, local.z) * smooth(0.04, 0.3, bend)
        let twisted = shoulder * simd_quatf(angle: roll, axis: xAxis)
        local = simd_quatf(angle: -roll, axis: xAxis).act(local)
        let elbow = simd_quatf(from: xAxis, to: direction(local, fallback: xAxis))
        // 手のひらの向き：前腕を軸にひねる。ひねりは、前腕と手首に半分ずつ分ける（手首だけをひねると、手首がねじれて見える）。
        // 人の前腕は、手のひらを下にした向きから、前を経て上へ半回転まで回る。逆へは、ほとんど回らない
        var twist: Float = 0
        let palm = SIMD3(values[6], values[7], values[8])
        if values[9] > 0.001, simd_length(palm) > 1e-3 {
            let wanted = (twisted * elbow).inverse.act(simd_normalize(palm))
            var angle = atan2(-wanted.z, -wanted.y)
            if angle > 1 { angle -= 2 * .pi }
            twist = min(max(angle, -.pi), 0.35) * min(values[9], 1)
        }
        let forearm = elbow * simd_quatf(angle: twist * 0.5, axis: xAxis)
        let hand = simd_quatf(angle: twist * 0.5, axis: xAxis) * simd_quatf(angle: -degrees(values[10]), axis: zAxis)
        return (twisted, forearm, hand)
    }

    /// 左右を入れ替えた回転
    private static func mirrored(_ q: simd_quatf) -> simd_quatf {
        simd_quatf(ix: q.imag.x, iy: -q.imag.y, iz: -q.imag.z, r: q.real)
    }

    private static func turn(_ values: [Float], scale: Float) -> simd_quatf {
        simd_quatf(angle: degrees(values[1] * scale), axis: yAxis)
            * simd_quatf(angle: degrees(values[0] * scale), axis: xAxis)
            * simd_quatf(angle: degrees(values[2] * scale), axis: zAxis)
    }

    // MARK: 立ち姿（待機）

    /// 待機のひと回りの長さ（秒）
    static let loop = 6.0
    /// 足の長さ（腰から足首まで。立った姿勢での腰の高さを 1 として）
    private static let leg: Float = 0.9

    /// 立ち姿の腕。呼吸に合わせて、わずかに開く
    private static func idleArm(left: Bool, phase: Float) -> [Float] {
        let breath = sin(2 * phase), drift = sin(phase + (left ? 0.4 : 2.1))
        let upper = left
            ? SIMD3<Float>(0.25 + 0.012 * breath, -0.96, 0.01 + 0.015 * drift)
            : SIMD3<Float>(0.22 + 0.012 * breath, -0.97, -0.03 + 0.015 * drift)
        let lower = left
            ? SIMD3<Float>(0.15, -0.97, 0.19 + 0.02 * drift)
            : SIMD3<Float>(0.11, -0.98, 0.14 + 0.02 * drift)
        return Arm(time: 0, upper: upper, lower: lower, flex: 6, fingers: 0.32).values
    }

    /// time の姿勢。gesture が無ければ、立ち姿
    static func pose(at time: Double, gesture: Gesture? = nil) -> AvatarMotionPose {
        var pose = AvatarMotionPose()
        func set(_ bone: AvatarMotionBone, _ q: simd_quatf) { pose.rotations[bone.index] = simd_normalize(q) }
        let phase = Float(time / loop * 2 * .pi)
        let breath = sin(2 * phase), sway = sin(phase), slow = sin(phase + 1.1)

        // 腕
        for left in [true, false] {
            // 立ち姿の腕と、動きの腕を、向きのまま混ぜてから回転にする（回転どうしを混ぜると、途中で腕が外へ開く）
            var values = idleArm(left: left, phase: phase)
            if let keys = gesture.map({ left ? $0.left : $0.right }), let wanted = sample(keys.map { ($0.time, $0.values) }, at: time) {
                let weight = min(max(wanted[12], 0), 1)
                for i in [0, 1, 2, 3, 4, 5, 10, 11] { values[i] += (wanted[i] - values[i]) * weight }
                for i in 6...8 { values[i] = wanted[i] }
                values[9] = min(max(wanted[9], 0), 1) * weight
            }
            let rotations = arm(values)
            let fingers = min(max(values[11], 0), 1)
            // 肩は少し下げて、呼吸でわずかに上下する
            let shoulder = simd_quatf(angle: -degrees(3 - 0.5 * breath), axis: zAxis)
            let curl = simd_quatf(angle: -degrees(72 * fingers), axis: zAxis)
            // 親指は、にぎるほど手のひらの側へ寄せて、先を曲げる
            let thumbRoot = simd_quatf(angle: degrees(34 * fingers), axis: xAxis)
            let thumbTip = simd_quatf(angle: degrees(42 * fingers), axis: yAxis)
            func side(_ q: simd_quatf) -> simd_quatf { left ? q : mirrored(q) }
            let prefix = left ? "left" : "right"
            for bone in AvatarMotionBone.allCases where bone.rawValue.hasPrefix(prefix) {
                let part = bone.rawValue.dropFirst(prefix.count)
                switch part {
                case "Shoulder": set(bone, side(shoulder))
                case "UpperArm": set(bone, side(rotations.upper))
                case "LowerArm": set(bone, side(rotations.lower))
                case "Hand": set(bone, side(rotations.hand))
                case "ThumbMetacarpal": set(bone, side(thumbRoot))
                case "ThumbProximal", "ThumbDistal": set(bone, side(thumbTip))
                default:
                    if part.hasPrefix("Index") || part.hasPrefix("Middle") || part.hasPrefix("Ring") || part.hasPrefix("Little") { set(bone, side(curl)) }
                }
            }
        }

        // 頭と上半身。立ち姿では、ゆっくり見回し、呼吸で胸がわずかに動く
        var head: [Float] = [0.8 * sin(2 * phase + 0.6), 1.6 * slow, 0.6 * sway]
        var torso: [Float] = [0, 0, -0.7 * sway]
        if let gesture {
            if let values = sample(gesture.head.map { ($0.time, $0.values) }, at: time) { head = zip(head, values).map(+) }
            if let values = sample(gesture.torso.map { ($0.time, $0.values) }, at: time) { torso = zip(torso, values).map(+) }
        }
        set(.neck, turn(head, scale: 0.4))
        set(.head, turn(head, scale: 0.6))
        set(.spine, turn(torso, scale: 0.4))
        set(.chest, turn(torso, scale: 0.35) * simd_quatf(angle: -degrees(0.7 * breath), axis: xAxis))
        set(.upperChest, turn(torso, scale: 0.25) * simd_quatf(angle: -degrees(0.4 * breath), axis: xAxis))

        // 腰。ひざを少しゆるめて立ち、ゆっくり左右に体重を移す
        var hips = SIMD3<Float>(0.007 * sway, -0.007 + 0.0015 * breath, 0)
        if let gesture, let values = sample(gesture.hips.map { ($0.time, $0.values) }, at: time) {
            hips += SIMD3(values[0], values[1], values[2])
        }
        pose.hips = hips

        // 足。足首の位置は変えずに、腰の位置に合わせて、ももとひざを曲げる。足の裏は、床に付けたまま
        let stance: [(upper: AvatarMotionBone, lower: AvatarMotionBone, foot: AvatarMotionBone, ankle: SIMD3<Float>, toe: Float)] = [
            (.leftUpperLeg, .leftLowerLeg, .leftFoot, SIMD3(0.028, -leg, 0.045), 9),
            (.rightUpperLeg, .rightLowerLeg, .rightFoot, SIMD3(-0.03, -leg, -0.012), -11),
        ]
        for item in stance {
            let reach = item.ankle - hips
            let length = simd_length(reach)
            let bend = length < leg ? acos(min(max(length / leg, -1), 1)) : 0
            let thigh = simd_quatf(from: -yAxis, to: direction(reach, fallback: -yAxis)) * simd_quatf(angle: -bend, axis: xAxis)
            let shin = simd_quatf(angle: 2 * bend, axis: xAxis)
            set(item.upper, thigh)
            set(item.lower, shin)
            set(item.foot, (thigh * shin).inverse * simd_quatf(angle: degrees(item.toe), axis: yAxis))
        }
        return pose
    }

    static func clip(_ gesture: Gesture) -> AvatarMotionClip {
        let frames = Int((gesture.duration * AvatarMotionClip.rate).rounded()) + 1
        let poses = (0..<frames).map { pose(at: Double($0) / AvatarMotionClip.rate, gesture: gesture) }
        return AvatarMotionClip(name: gesture.name, category: gesture.category, poses: poses)
    }

    // MARK: 動きの一覧

    /// 立ち姿の腕（キーのはじめと終わりに置く。weight は 0）
    private static func rest(_ time: Double) -> Arm {
        Arm(time: time, upper: SIMD3(0.25, -0.96, 0.01), lower: SIMD3(0.15, -0.97, 0.19), flex: 6, fingers: 0.32, weight: 0)
    }

    private static func key(_ time: Double, _ upper: SIMD3<Float>, _ lower: SIMD3<Float>, palm: SIMD3<Float>? = nil, flex: Float = 0, fingers: Float = 0.15, weight: Float = 1) -> Arm {
        Arm(time: time, upper: upper, lower: lower, palm: palm, flex: flex, fingers: fingers, weight: weight)
    }

    static let gestures: [Gesture] = {
        typealias V = SIMD3<Float>
        var list: [Gesture] = []

        // 待機：立ち姿のまま
        list.append(Gesture(name: "Idle", category: .idle, duration: loop))

        // 手を振る
        do {
            let up = V(0.80, -0.48, 0.36), palm = V(0, 0.1, 1)
            let out = V(0.60, 0.76, 0.25), inward = V(0.05, 0.97, 0.24), middle = V(0.30, 0.90, 0.30)
            list.append(Gesture(
                name: "Wave", category: .greeting, duration: 2.8,
                right: [
                    rest(0), key(0.5, up, middle, palm: palm, fingers: 0.02), key(0.8, up, out, palm: palm, fingers: 0.02),
                    key(1.1, up, inward, palm: palm, fingers: 0.02), key(1.4, up, out, palm: palm, fingers: 0.02),
                    key(1.7, up, inward, palm: palm, fingers: 0.02), key(2.0, up, out, palm: palm, fingers: 0.02),
                    key(2.25, up, middle, palm: palm, fingers: 0.02), rest(2.8),
                ],
                head: [Turn(time: 0), Turn(time: 0.6, pitch: -2, roll: -4), Turn(time: 2.2, pitch: -2, roll: -4), Turn(time: 2.8)],
                torso: [Turn(time: 0), Turn(time: 0.6, roll: -2), Turn(time: 2.2, roll: -2), Turn(time: 2.8)]
            ))
        }

        // おじぎ
        do {
            let arms = [rest(0), key(0.7, V(0.12, -0.97, 0.2), V(-0.05, -0.90, 0.43), fingers: 0.2, weight: 0.9), key(1.25, V(0.12, -0.97, 0.2), V(-0.05, -0.90, 0.43), fingers: 0.2, weight: 0.9), rest(2.0), rest(2.6)]
            list.append(Gesture(
                name: "Bow", category: .greeting, duration: 2.6,
                left: arms, right: arms,
                head: [Turn(time: 0), Turn(time: 0.7, pitch: 10), Turn(time: 1.25, pitch: 10), Turn(time: 2.0), Turn(time: 2.6)],
                torso: [Turn(time: 0), Turn(time: 0.7, pitch: 26), Turn(time: 1.25, pitch: 26), Turn(time: 2.0), Turn(time: 2.6)],
                hips: [Shift(time: 0), Shift(time: 0.7, z: -0.05), Shift(time: 1.25, z: -0.05), Shift(time: 2.0), Shift(time: 2.6)]
            ))
        }

        // うなずく
        list.append(Gesture(
            name: "Nod", category: .agree, duration: 1.9,
            head: [Turn(time: 0), Turn(time: 0.3, pitch: 13), Turn(time: 0.58, pitch: -2), Turn(time: 0.86, pitch: 11), Turn(time: 1.2), Turn(time: 1.9)],
            torso: [Turn(time: 0), Turn(time: 0.3, pitch: 3), Turn(time: 0.58), Turn(time: 0.86, pitch: 2), Turn(time: 1.2), Turn(time: 1.9)]
        ))

        // 考える：片手をあごに、もう片方の手でひじを支える
        do {
            let chin = key(0, V(0.20, -0.90, 0.38), V(-0.42, 0.80, 0.43), flex: 25, fingers: 0.75)
            let support = key(0, V(0.10, -0.96, 0.26), V(-0.80, -0.10, 0.59), fingers: 0.4)
            func at(_ arm: Arm, _ time: Double) -> Arm { var a = arm; a.time = time; return a }
            list.append(Gesture(
                name: "Think", category: .think, duration: 3.6,
                left: [rest(0), at(support, 0.65), at(support, 2.9), rest(3.6)],
                right: [rest(0), at(chin, 0.65), at(chin, 2.9), rest(3.6)],
                head: [
                    Turn(time: 0), Turn(time: 0.7, pitch: 5, yaw: -5, roll: 6), Turn(time: 1.5, pitch: 8, yaw: -5, roll: 6),
                    Turn(time: 1.9, pitch: 4, yaw: -5, roll: 6), Turn(time: 2.4, pitch: 8, yaw: -5, roll: 6), Turn(time: 2.9, pitch: 5, yaw: -5, roll: 6), Turn(time: 3.6),
                ]
            ))
        }

        // 喜ぶ：両手をにぎって、小さく弾む
        do {
            let low = (V(0.36, -0.78, 0.51), V(0.10, 0.82, 0.56)), high = (V(0.38, -0.66, 0.65), V(0.10, 0.90, 0.43))
            let palm = V(-1, 0, 0.2)
            func k(_ time: Double, _ p: (V, V)) -> Arm { key(time, p.0, p.1, palm: palm, fingers: 0.95) }
            let arms = [rest(0), k(0.35, low), k(0.6, high), k(0.85, low), k(1.1, high), k(1.35, low), k(1.8, low), rest(2.5)]
            list.append(Gesture(
                name: "Joy", category: .happy, duration: 2.5,
                left: arms, right: arms,
                head: [Turn(time: 0), Turn(time: 0.4, pitch: -5, roll: 3), Turn(time: 1.1, pitch: -5, roll: -3), Turn(time: 1.8, pitch: -4), Turn(time: 2.5)],
                hips: [Shift(time: 0), Shift(time: 0.25, y: -0.03), Shift(time: 0.5), Shift(time: 0.8, y: -0.025), Shift(time: 1.05), Shift(time: 1.3, y: -0.02), Shift(time: 1.6), Shift(time: 2.5)]
            ))
        }

        // 驚く：両手を開いて上げ、上半身を引く
        do {
            let palm = V(0, 0, 1)
            let arms = [
                rest(0), key(0.22, V(0.74, -0.58, 0.34), V(0.36, 0.80, 0.48), palm: palm, fingers: 0),
                key(0.5, V(0.70, -0.62, 0.36), V(0.40, 0.74, 0.54), palm: palm, fingers: 0.03),
                key(1.4, V(0.70, -0.62, 0.36), V(0.40, 0.74, 0.54), palm: palm, fingers: 0.05), rest(2.3),
            ]
            list.append(Gesture(
                name: "Surprise", category: .surprise, duration: 2.3,
                left: arms, right: arms,
                head: [Turn(time: 0), Turn(time: 0.22, pitch: -7), Turn(time: 0.5, pitch: -5), Turn(time: 1.4, pitch: -4), Turn(time: 2.3)],
                torso: [Turn(time: 0), Turn(time: 0.22, pitch: -8), Turn(time: 0.5, pitch: -6), Turn(time: 1.4, pitch: -5), Turn(time: 2.3)],
                hips: [Shift(time: 0), Shift(time: 0.22, z: -0.02), Shift(time: 1.4, z: -0.02), Shift(time: 2.3)]
            ))
        }

        // 示す：両手を前へ出して、手のひらを上に向ける
        do {
            let up = V(0.28, -0.84, 0.46), palm = V(0, 1, 0)
            func k(_ time: Double, _ lower: V) -> Arm { key(time, up, lower, palm: palm, fingers: 0.1) }
            let arms = [rest(0), k(0.45, V(0.26, 0.02, 0.97)), k(0.85, V(0.30, -0.16, 0.94)), k(1.25, V(0.26, 0.04, 0.97)), k(1.65, V(0.36, -0.14, 0.92)), k(2.1, V(0.30, 0, 0.95)), rest(2.9)]
            list.append(Gesture(
                name: "Present", category: .present, duration: 2.9,
                left: arms, right: arms,
                head: [Turn(time: 0), Turn(time: 0.85, pitch: 4), Turn(time: 1.25), Turn(time: 1.65, pitch: 4), Turn(time: 2.1), Turn(time: 2.9)]
            ))
        }

        // 示す：片手を横へ出して、そちらを見る
        do {
            let up = V(0.46, -0.82, 0.33), palm = V(0, 1, 0.2)
            list.append(Gesture(
                name: "Show", category: .present, duration: 2.7,
                left: [rest(0), key(0.5, up, V(0.80, 0, 0.60), palm: palm, fingers: 0.05), key(1.2, up, V(0.86, 0.06, 0.50), palm: palm, fingers: 0.05), key(1.9, up, V(0.80, 0, 0.60), palm: palm, fingers: 0.05), rest(2.7)],
                head: [Turn(time: 0), Turn(time: 0.6, yaw: 9), Turn(time: 1.8, yaw: 9), Turn(time: 2.7)],
                torso: [Turn(time: 0), Turn(time: 0.6, yaw: 4), Turn(time: 1.8, yaw: 4), Turn(time: 2.7)]
            ))
        }

        // 悲しむ：うつむいて、肩を落とす
        do {
            let arms = [rest(0), key(0.9, V(0.10, -0.98, 0.16), V(-0.04, -0.97, 0.24), fingers: 0.4, weight: 0.8), key(2.4, V(0.10, -0.98, 0.16), V(-0.04, -0.97, 0.24), fingers: 0.4, weight: 0.8), rest(3.4)]
            list.append(Gesture(
                name: "Sad", category: .sad, duration: 3.4,
                left: arms, right: arms,
                head: [Turn(time: 0), Turn(time: 0.9, pitch: 19, roll: 4), Turn(time: 2.4, pitch: 21, roll: 4), Turn(time: 3.4)],
                torso: [Turn(time: 0), Turn(time: 0.9, pitch: 8), Turn(time: 2.4, pitch: 8), Turn(time: 3.4)],
                hips: [Shift(time: 0), Shift(time: 0.9, y: -0.01), Shift(time: 2.4, y: -0.01), Shift(time: 3.4)]
            ))
        }

        // 否定する：手を前で左右に振り、首を横に振る
        do {
            let up = V(0.30, -0.82, 0.48), palm = V(0, 0, 1)
            func k(_ time: Double, _ lower: V) -> Arm { key(time, up, lower, palm: palm, fingers: 0.02) }
            list.append(Gesture(
                name: "No", category: .dismiss, duration: 2.3,
                right: [rest(0), k(0.4, V(-0.22, 0.40, 0.89)), k(0.72, V(0.52, 0.36, 0.78)), k(1.02, V(-0.12, 0.40, 0.91)), k(1.32, V(0.52, 0.36, 0.78)), k(1.6, V(0.2, 0.4, 0.9)), rest(2.3)],
                head: [Turn(time: 0), Turn(time: 0.45, yaw: -9), Turn(time: 0.75, yaw: 9), Turn(time: 1.05, yaw: -8), Turn(time: 1.35, yaw: 7), Turn(time: 1.8), Turn(time: 2.3)]
            ))
        }

        // 話す：片手で拍子を取る
        do {
            let up = V(0.22, -0.90, 0.37)
            list.append(Gesture(
                name: "Talk 1", category: .talk, duration: 3.0,
                right: [
                    rest(0), key(0.4, up, V(0.10, 0.12, 0.99), fingers: 0.25), key(0.7, up, V(0.12, -0.12, 0.98), fingers: 0.25),
                    key(1.0, up, V(0.14, 0.15, 0.98), fingers: 0.25), key(1.3, up, V(0.14, -0.10, 0.98), fingers: 0.2),
                    key(1.75, up, V(0.40, 0.06, 0.91), palm: V(0, 1, 0.3), fingers: 0.08), key(2.2, up, V(0.40, 0.04, 0.91), palm: V(0, 1, 0.3), fingers: 0.08), rest(3.0),
                ],
                head: [Turn(time: 0), Turn(time: 0.7, pitch: 3, yaw: -3), Turn(time: 1.0, yaw: -3), Turn(time: 1.3, pitch: 3, yaw: -3), Turn(time: 1.75, yaw: -3, roll: -2), Turn(time: 2.2, yaw: -2), Turn(time: 3.0)]
            ))
        }

        // 話す：片手を開いて差し出す
        do {
            let up = V(0.24, -0.90, 0.36), palm = V(0, 1, 0.2)
            func k(_ time: Double, _ lower: V) -> Arm { key(time, up, lower, palm: palm, fingers: 0.1) }
            list.append(Gesture(
                name: "Talk 2", category: .talk, duration: 3.2,
                left: [rest(0), k(0.5, V(0.22, 0.05, 0.97)), k(0.9, V(0.42, -0.08, 0.90)), k(1.5, V(0.20, 0.10, 0.97)), k(1.9, V(0.44, -0.05, 0.90)), k(2.4, V(0.30, 0, 0.95)), rest(3.2)],
                head: [Turn(time: 0), Turn(time: 0.9, pitch: 3, yaw: 4, roll: -2), Turn(time: 1.5, yaw: 4, roll: -2), Turn(time: 1.9, pitch: 3, yaw: 4, roll: -2), Turn(time: 2.4, yaw: 3), Turn(time: 3.2)]
            ))
        }

        // 話す：両手を開いたり寄せたりする
        do {
            let up = V(0.24, -0.89, 0.39), palm = V(0, 1, 0.2)
            let arms = [
                rest(0), key(0.45, up, V(0.16, 0.04, 0.99), fingers: 0.15), key(0.85, up, V(0.46, -0.06, 0.89), palm: palm, fingers: 0.08),
                key(1.3, up, V(0.14, 0.06, 0.99), fingers: 0.15), key(1.75, up, V(0.46, -0.04, 0.89), palm: palm, fingers: 0.08),
                key(2.4, up, V(0.20, 0, 0.98), fingers: 0.15), rest(3.3),
            ]
            list.append(Gesture(
                name: "Talk 3", category: .talk, duration: 3.3,
                left: arms, right: arms,
                head: [Turn(time: 0), Turn(time: 0.85, pitch: 2, roll: 3), Turn(time: 1.3), Turn(time: 1.75, pitch: 2, roll: -3), Turn(time: 2.4), Turn(time: 3.3)]
            ))
        }
        return list
    }()
}

extension AvatarMotionLibrary {
    /// アプリに入っている体のアニメーション（待機、会話、あいさつなど）
    public static let builtin: [AvatarMotionClip] = AvatarMotionAuthor.gestures.map(AvatarMotionAuthor.clip)

    /// 使う体のアニメーション。読み込んだものがある場面は、読み込んだものを使う。無い場面は、アプリに入っているもの
    public static func merged(imported: [AvatarMotionClip]) -> [AvatarMotionClip] {
        let covered = Set(imported.map(\.category))
        return imported + builtin.filter { !covered.contains($0.category) }
    }
}

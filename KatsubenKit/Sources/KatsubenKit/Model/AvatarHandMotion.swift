import Foundation
import simd

// MARK: - 手もとの動き（3D モデルが、キーボードを打つ・ゲームコントローラーを操作する）

/// 体の前面の位置（高さごと）。手と小道具を、体にめり込まない所へ出すのに使う
public struct AvatarBodyFront: Sendable, Equatable {
    /// いちばん下の区切りの、下の端の高さ（両肩のまんなかから。下は負）
    public var bottom: Float
    /// 区切り 1 つの高さ
    public var step: Float
    /// 区切りごとの、体の前面までの距離（両肩のまんなかから前へ）。体が無い高さは 0
    public var depths: [Float]

    public init(bottom: Float, step: Float, depths: [Float]) {
        self.bottom = bottom
        self.step = step
        self.depths = depths
    }

    /// 測れていない（体の厚みを考えない）
    public static let none = AvatarBodyFront(bottom: 0, step: 0, depths: [])

    /// 区切りの数の上限。これより多い値は、使わない
    static let limit = 256

    /// 高さ low...high のあいだで、いちばん前に出ている所までの距離。測れていない高さは 0
    public func depth(from low: Float, to high: Float) -> Float {
        guard step.isFinite, step > 1e-6, bottom.isFinite, !depths.isEmpty, depths.count <= Self.limit, low.isFinite, high.isFinite else { return 0 }
        let count = Float(depths.count)
        let a = (min(low, high) - bottom) / step, b = (max(low, high) - bottom) / step
        guard a.isFinite, b.isFinite, a < count, b >= 0 else { return 0 }
        let first = Int(max(a.rounded(.down), 0)), last = Int(min(b.rounded(.down), count - 1))
        guard first <= last else { return 0 }
        var out: Float = 0
        for i in first...last where depths[i].isFinite { out = max(out, depths[i]) }
        return out
    }
}

/// 3D モデルの腕の寸法（モデルの座標での長さ）。手を置く場所と、小道具の大きさを決めるのに使う
public struct AvatarArmGeometry: Sendable, Equatable {
    /// 体のまんなかから、肩（上腕の付け根）までの横の距離
    public var shoulder: Float
    /// 上腕（肩からひじ）と、前腕（ひじから手首）の長さ
    public var upper: Float
    public var lower: Float
    /// 手の長さ（手首から指先）
    public var hand: Float
    /// 体の前面の位置（腕を除く）
    public var front: AvatarBodyFront
    /// 頭のてっぺんから腰までの高さ。小道具が、画面の中で小さくなりすぎないようにするのに使う。測れていなければ 0
    public var body: Float

    public init(shoulder: Float, upper: Float, lower: Float, hand: Float, front: AvatarBodyFront = .none, body: Float = 0) {
        self.shoulder = shoulder
        self.upper = upper
        self.lower = lower
        self.hand = hand
        self.front = front
        self.body = body
    }

    /// 体つきがわからないときの寸法（人の体のおおよその寸法。メートル）
    public static let standard = AvatarArmGeometry(shoulder: 0.17, upper: 0.26, lower: 0.24, hand: 0.17)

    /// どの寸法も測れているか（0・負・数でない値が無い）
    public var isMeasured: Bool {
        [shoulder, upper, lower, hand].allSatisfy { $0.isFinite && $0 > 1e-4 && $0 < 1e4 }
    }

    /// 計算に使える寸法。測れていない値（0・負・数でない値）があれば、標準の寸法にする。
    /// 腕に対して極端な肩幅や手の長さは、腕の長さに合わせて収める
    public var resolved: AvatarArmGeometry {
        guard isMeasured else { return .standard }
        let arm = upper + lower
        var out = self
        out.upper = min(max(upper, arm * 0.2), arm * 0.8)
        out.lower = min(max(lower, arm * 0.2), arm * 0.8)
        out.shoulder = min(max(shoulder, arm * 0.1), arm * 1.5)
        out.hand = min(max(hand, arm * 0.15), arm * 0.6)
        // 体の前面：数でない値・負の値は 0 に。腕に対して極端に遠い値は、収める（小道具が、はるか先へ行かないように）
        if front.depths.count > AvatarBodyFront.limit || !(front.step.isFinite && front.bottom.isFinite) {
            out.front = .none
        } else {
            out.front.depths = front.depths.map { $0.isFinite ? min(max($0, 0), arm * 4) : 0 }
        }
        // 体の高さ：数でない値・負の値は 0（測れていない）。腕に対して極端に大きい値は、収める
        out.body = body.isFinite ? min(max(body, 0), (arm + out.hand) * 6) : 0
        return out
    }

    /// 小道具の大きさのもとにする長さ。手の長さ・腕の長さ・肩幅・体の厚み・体の高さから決める。
    /// 手の小さいモデル、腕の短いモデル、体の大きいモデルでも、小道具が体に対して（画面の中で）小さくなりすぎないように
    public var propUnit: Float {
        let arm = upper + lower
        return max(hand, arm * 0.34, shoulder * 0.6, front.depth(from: -arm, to: 0) * 0.45, body * Self.bodyRatio)
    }

    /// 小道具の大きさのもとにする長さの下限（体の高さ（頭のてっぺんから腰まで）に対する比）
    static let bodyRatio: Float = 0.23
}

/// 小道具（キーボード・ゲームコントローラー）の置き方
public struct AvatarPropPose: Sendable, Equatable {
    public var activity: AvatarActivity
    /// 両肩のまんなかからの位置。体の向きで表す（x: 体の左、y: 上、z: 体の前）。長さは、モデルの座標での値
    public var position: SIMD3<Float>
    /// 向き。小道具は、x が体の左、y が表の面の向き、z が奥（体から離れる向き）
    public var rotation: simd_quatf
    /// 大きさ。小道具の形は、人の手の長さを 1 として作ってある
    public var scale: Float
}

/// ある時刻の、手もとの姿勢
public struct AvatarHandsPose: Sendable, Equatable {
    /// 腕・手・指の回転。使うのは、腕の骨（AvatarMotionBone.isArm）だけ
    public var pose: AvatarMotionPose
    /// 指の骨が無いモデルで、手に使う回転。指の代わりに、手首で打つ・握る動きを見せる
    public var bareLeftHand: simd_quatf
    public var bareRightHand: simd_quatf
    public var prop: AvatarPropPose
}

/// 手もとの動きの予定表。同じ設定・同じ記録からは、いつも同じ動きになる（編集画面と書き出しで同じ絵にするため）
public struct AvatarHandMotion: Sendable {
    /// 打鍵 1 回
    struct Stroke: Equatable, Sendable {
        var time: Double
        /// 左手か
        var left: Bool
        /// 指（0: 親指、1: 人差し指、2: 中指、3: 薬指、4: 小指）
        var finger: Int
        /// キーの場所。x は、キーボードのまんなかから体の左へ、キーいくつ分か。row は、まんなかの段から奥へ、何段か（2: 数字の段、−1: 手前の段）
        var x: Float = 0
        var row: Float = 0
    }

    /// キー 1 つの幅と、1 段の奥行き（小道具の大きさを 1 として。AvatarStage のキーボードの形と合わせる）
    static let keyPitch: Float = 2.0 / 15
    static let keyRow: Float = 0.136
    /// 文字キーの並びで、左の端から、左右の手の境目（G と H のあいだ）まで（キーいくつ分か）。
    /// 小道具のキーボードは、体のまんなかに置く。左右の手が対称になるように、この境目を、キーボードのまんなかとして扱う
    /// （小道具のキーに文字は無いので、実物の並びとのずれは見えない）
    static let keyCenter: Float = 6.75
    /// 手を置く所（人差し指が F と J に乗る）の x
    static let homeKey: Float = 1.5

    public let activity: AvatarActivity
    public let arms: AvatarArmGeometry
    /// 小道具の大きさ
    let size: Float
    /// 置く所。キーボードでは、手首を置く所（片方の腕ぶん。x は外側）。ゲームコントローラーでは、コントローラーのまんなか
    let home: SIMD3<Float>
    /// 位置の調整のうち、左右のずれ（体の左へ。モデルの座標での長さ）。上下と前後のずれは、home に入っている
    let sideways: Float
    /// 録画したキー入力から作った打鍵。記録を使わない（ずっと動かす）なら nil
    let strokes: [Stroke]?

    /// 録画したキー入力の時刻に合わせて動かすか
    public var followsRecord: Bool { strokes != nil }

    /// keys の記録に合わせて打つか。文字キーの記録が 1 つでもあれば、合わせる
    public static func followsRecord(keys: [KeyEvent]) -> Bool {
        keys.contains { !$0.isShortcut && $0.t.isFinite }
    }

    /// 標準のモードでは、手もとの動きは無い（nil）。
    /// keys は録画したキー入力。キーボードのモードで、文字キーの記録があれば、その時刻に合わせて打つ。
    /// 記録が無いか、ショートカットだけの記録（文字キーを記録しない設定での録画）なら、ずっと打ち続ける。
    /// offset は、小道具の位置と大きさの調整。手も、いっしょに動く。体の前面より手前へは、動かない
    public init?(activity: AvatarActivity, keys: [KeyEvent] = [], arms: AvatarArmGeometry = .standard, offset: AvatarPropOffset = AvatarPropOffset()) {
        guard activity != .standard else { return nil }
        self.activity = activity
        let arms = arms.resolved
        self.arms = arms
        // 調整の値は、作り直して範囲に収める
        let offset = AvatarPropOffset(x: offset.x, y: offset.y, z: offset.z, size: offset.size)
        size = arms.propUnit * (activity == .controller ? Self.controllerSize : Self.keyboardSize) * Float(offset.size)
        // 位置の調整：1 が、腕の長さの半分
        let shift = SIMD3<Float>(Float(offset.x), Float(offset.y), Float(offset.z)) * (arms.upper + arms.lower) * Self.offsetReach
        sideways = shift.x
        home = activity == .controller ? Self.controllerHome(arms: arms, size: size, shift: shift) : Self.keyboardHome(arms: arms, size: size, shift: shift)
        if activity == .keyboard, Self.followsRecord(keys: keys) {
            strokes = keys.filter { $0.t.isFinite }.sorted { $0.t < $1.t }.map(Self.stroke)
        } else {
            strokes = nil
        }
    }

    // MARK: 打鍵

    /// キーごとの、打つ指（QWERTY の並びでの、ふつうの運指）と、キーの場所。値は、左手か・指・x・段
    private static let fingering: [String: (Bool, Int, Float, Float)] = {
        var map: [String: (Bool, Int, Float, Float)] = [:]
        // 段ごとに、左から右へ。start は、はじめのキーの左の端（キーいくつ分か）。指は、左の小指から右の小指へ
        let rows: [(String, Float, Float)] = [("1234567890-=", 1, 2), ("QWERTYUIOP[]", 1.5, 1), ("ASDFGHJKL;'", 1.75, 0), ("ZXCVBNM,./", 2.25, -1)]
        let fingers: [(Bool, Int)] = [
            (true, 4), (true, 3), (true, 2), (true, 1), (true, 1),
            (false, 1), (false, 1), (false, 2), (false, 3), (false, 4), (false, 4), (false, 4),
        ]
        for (keys, start, row) in rows {
            for (i, character) in keys.enumerated() where i < fingers.count {
                map[String(character)] = (fingers[i].0, fingers[i].1, keyCenter - (start + Float(i) + 0.5), row)
            }
        }
        // スペースは、手を置いた所から親指で打つ
        map["␣"] = (false, 0, -homeKey, -0.3)
        map["⌫"] = (false, 4, -7.25, 2)
        map["↩"] = (false, 4, -7.1, 0)
        map["⇥"] = (true, 4, 6, 1)
        map["⎋"] = (true, 4, 6.25, 2)
        for (arrow, x) in [("←", Float(-5.6)), ("↓", -6.4), ("↑", -6.4), ("→", -7.2)] { map[arrow] = (false, 2, x, -2) }
        return map
    }()

    private static func stroke(_ key: KeyEvent) -> Stroke {
        if let (left, finger, x, row) = fingering[key.key] {
            return Stroke(time: key.t, left: left, finger: finger, x: x, row: row)
        }
        // 知らないキー（ほかの配列、ファンクションキーなど）は、名前から決める。同じキーは、いつも同じ指・同じ場所
        var seed: UInt64 = 0x4B45_5953
        for unit in key.key.utf8 { seed = hash(seed ^ UInt64(unit)) }
        let left = unit(seed, 1) < 0.5
        let x = Float(0.6 + unit(seed, 4) * 6)
        return Stroke(time: key.t, left: left, finger: 1 + Int(unit(seed, 2) * 4) % 4, x: left ? x : -x, row: Float((unit(seed, 3) * 4).rounded(.down)) - 1)
    }

    private static func hash(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0...1 の、決まった乱数
    private static func unit(_ index: UInt64, _ salt: UInt64) -> Double {
        Double(hash(index &* 0x0000_0100_0000_01B3 ^ hash(salt)) >> 11) / Double(UInt64(1) << 53)
    }

    private static func unit(_ index: Int, _ salt: UInt64) -> Double { unit(UInt64(bitPattern: Int64(index)), salt) }

    /// −1...1 の、なめらかにゆれる値。x が 1 進むあいだに、1 回くらい向きを変える
    static func noise(_ x: Double, _ salt: UInt64) -> Float {
        guard x.isFinite, abs(x) < 1e12 else { return 0 }
        let base = x.rounded(.down)
        let f = x - base
        let a = unit(Int(base), salt) * 2 - 1, b = unit(Int(base) + 1, salt) * 2 - 1
        return Float(a + (b - a) * f * f * (3 - 2 * f))
    }

    private static func smooth(_ x: Double) -> Float {
        let x = min(max(x, 0), 1)
        return Float(x * x * (3 - 2 * x))
    }

    /// 打鍵の前後の、指の下がり具合（0...1）。dt は、打鍵の時刻からの秒数。打つ少し前から下がり、打ったあとに戻る
    static func press(_ dt: Double, before: Double = 0.07, after: Double = 0.14) -> Float {
        guard dt > -before, dt < after else { return 0 }
        return dt < 0 ? smooth((dt + before) / before) : 1 - smooth(dt / after)
    }

    /// 記録が無いときの打鍵の間隔（秒）。1 秒に 7〜8 回
    private static let slot = 0.13

    /// 記録が無いときの打鍵。区切り index に打つなら、その打鍵。しばらく打っては、少し休む
    private static func typed(_ index: Int) -> Stroke? {
        // 8 区切り（1 秒ほど）ごとに、打つか休むかを決める
        let block = Int((Double(index) / 8).rounded(.down))
        let busy = unit(block, 11) < 0.8
        guard unit(index, 12) < (busy ? 0.86 : 0.06) else { return nil }
        // 左右は、かわるがわるになりやすい
        let left = unit(index, 13) < 0.72 ? index % 2 == 0 : index % 2 != 0
        let pick = unit(index, 14)
        let finger = pick < 0.12 ? 0 : pick < 0.42 ? 1 : pick < 0.68 ? 2 : pick < 0.86 ? 3 : 4
        let time = (Double(index) + 0.5 + (unit(index, 15) - 0.5) * 0.4) * slot
        // 親指は、手を置いた所でスペースを打つ
        if finger == 0 { return Stroke(time: time, left: left, finger: 0, x: left ? homeKey : -homeKey, row: -0.3) }
        // ほかの指は、キーボードの片側の全体を打つ。打つあたりが、ゆっくり移りながら、1 打ごとに散る。ときどき、端のキーまで手を伸ばす
        let salt: UInt64 = left ? 30 : 40
        var x = 3.5 + 2.3 * noise(time * 0.42, salt) + Float(unit(index, 17) * 2 - 1) * 1.5
        var row = 0.4 + 1.1 * noise(time * 0.35, salt + 1) + Float(unit(index, 16) * 2 - 1) * 0.9
        if unit(index, 18) < 0.07 {
            x = 6.6
            row = Float((unit(index, 19) * 3).rounded(.down))
        }
        x = min(max(x, 0.5), 6.9)
        return Stroke(time: time, left: left, finger: finger, x: left ? x : -x, row: min(max(row.rounded(), -1), 2))
    }

    /// time の前後 window 秒にある打鍵
    func strokes(around time: Double, window: Double = 0.3) -> [Stroke] {
        guard time.isFinite else { return [] }
        if let strokes {
            // time − window 以降の、はじめの打鍵を探す
            var low = 0, high = strokes.count
            while low < high {
                let mid = (low + high) / 2
                if strokes[mid].time < time - window { low = mid + 1 } else { high = mid }
            }
            var found: [Stroke] = []
            // キーを押し続けたときなどの、極端に詰まった記録でも、見るのは近くの 64 回まで
            while low < strokes.count, strokes[low].time <= time + window, found.count < 64 {
                found.append(strokes[low])
                low += 1
            }
            return found
        }
        guard abs(time) < 1e9 else { return [] }
        let first = Int(((time - window) / Self.slot).rounded(.down)) - 1
        let last = Int(((time + window) / Self.slot).rounded(.up)) + 1
        return (first...last).compactMap(Self.typed).filter { abs($0.time - time) <= window }
    }

    // MARK: 腕

    private typealias Author = AvatarMotionAuthor

    /// 体の左の腕で、手首を target に届かせる上腕と前腕の向き。届かない所は、届く所まで。
    /// 位置は、両肩のまんなかから（x: 体の外側、y: 上、z: 前）。ひじは pole の向きへ出す
    static func reach(_ target: SIMD3<Float>, arms: AvatarArmGeometry, pole: SIMD3<Float> = SIMD3(0.5, -0.75, -0.45)) -> (upper: SIMD3<Float>, lower: SIMD3<Float>, wrist: SIMD3<Float>) {
        let shoulder = SIMD3<Float>(arms.shoulder, 0, 0)
        let a = arms.upper, b = arms.lower
        var offset = target - shoulder
        if !(offset.x.isFinite && offset.y.isFinite && offset.z.isFinite) { offset = SIMD3(0, -1, 0.3) * (a + b) * 0.7 }
        let wanted = simd_length(offset)
        let along = wanted > 1e-5 ? offset / wanted : SIMD3<Float>(0, -1, 0)
        // 伸ばしきらず、たたみきらない長さに収める
        let distance = min(max(wanted, abs(a - b) + (a + b) * 0.05), (a + b) * 0.985)
        let cosine = min(max((a * a + distance * distance - b * b) / (2 * a * distance), -1), 1)
        let sine = (1 - cosine * cosine).squareRoot()
        var out = pole - along * simd_dot(pole, along)
        if simd_length(out) < 1e-4 { out = simd_cross(along, SIMD3(0, 0, 1)) }
        if simd_length(out) < 1e-4 { out = SIMD3(1, 0, 0) }
        out = simd_normalize(out)
        let elbow = shoulder + along * (a * cosine) + out * (a * sine)
        let wrist = shoulder + along * distance
        return (simd_normalize(elbow - shoulder), simd_normalize(wrist - elbow), wrist)
    }

    /// 体の左の手の、世界での向き。fingers は指の付け根が向く先、palm は手のひらが向く先
    private static func handRotation(fingers: SIMD3<Float>, palm: SIMD3<Float>) -> simd_quatf {
        let f = Author.direction(fingers, fallback: SIMD3(0, 0, 1))
        var back = -(palm - f * simd_dot(palm, f))
        if simd_length(back) < 1e-4 { back = simd_cross(SIMD3(0, 0, 1), f) }
        if simd_length(back) < 1e-4 { back = SIMD3(0, 1, 0) }
        back = simd_normalize(back)
        return simd_quatf(simd_float3x3(columns: (f, back, simd_cross(f, back))))
    }

    /// 片方の手の、指の曲げ具合（度）。指ごとに、付け根・まんなか・先
    private struct Fingers {
        /// 人差し指・中指・薬指・小指
        var curl: [SIMD3<Float>]
        /// 人差し指を、親指の側へ開く角度
        var spread: Float = 0
        /// 親指：手のひらの側へ寄せる角度と、指の並びの側へ倒す角度、先を曲げる角度
        var thumb: SIMD3<Float>
    }

    /// 片方の腕の姿勢を、pose に書き込む。位置と向きは、体の左の腕として渡す（右の腕は、左右を入れ替えた値を渡す）
    private func set(_ pose: inout AvatarMotionPose, left: Bool, wrist: SIMD3<Float>, hand: simd_quatf, fingers: Fingers) -> simd_quatf {
        let found = Self.reach(wrist, arms: arms)
        // 手のひらの向きを渡して、前腕のひねりを決める（ひねりを手首だけに負わせると、手首がねじれて見える）
        let palm = hand.act(SIMD3(0, -1, 0))
        let values = Author.Arm(time: 0, upper: found.upper, lower: found.lower, palm: palm).values
        let rotations = Author.arm(values)
        // 手は、決めた向きにぴったり合わせる
        let local = simd_normalize((rotations.upper * rotations.lower).inverse * hand)
        func side(_ q: simd_quatf) -> simd_quatf { simd_normalize(left ? q : Author.mirrored(q)) }
        func write(_ name: String, _ q: simd_quatf) {
            guard let bone = AvatarMotionBone(rawValue: (left ? "left" : "right") + name) else { return }
            pose.rotations[bone.index] = side(q)
        }
        write("UpperArm", rotations.upper)
        write("LowerArm", rotations.lower)
        write("Hand", local)
        for (i, name) in ["Index", "Middle", "Ring", "Little"].enumerated() {
            let curl = fingers.curl[i]
            for (j, part) in ["Proximal", "Intermediate", "Distal"].enumerated() {
                var q = simd_quatf(angle: -Author.degrees(min(max(curl[j], -25), 110)), axis: Author.zAxis)
                if i == 0, j == 0 { q = simd_quatf(angle: -Author.degrees(min(max(fingers.spread, -20), 45)), axis: Author.yAxis) * q }
                write(name + part, q)
            }
        }
        let thumb = fingers.thumb
        write("ThumbMetacarpal", simd_quatf(angle: Author.degrees(thumb.x), axis: Author.xAxis) * simd_quatf(angle: Author.degrees(thumb.y), axis: Author.yAxis))
        write("ThumbProximal", simd_quatf(angle: Author.degrees(thumb.z), axis: Author.yAxis))
        write("ThumbDistal", simd_quatf(angle: Author.degrees(thumb.z), axis: Author.yAxis))
        return local
    }

    /// 手首を、手のひらの側へ曲げた回転（度）。指の骨が無いモデルで使う
    private static func flexed(_ hand: simd_quatf, by angle: Float, left: Bool) -> simd_quatf {
        let q = simd_normalize(hand * simd_quatf(angle: -Author.degrees(angle), axis: Author.zAxis))
        return left ? q : Author.mirrored(q)
    }

    // MARK: 置く所

    /// 小道具の大きさ（AvatarArmGeometry.propUnit に掛ける）
    static let keyboardSize: Float = 1.35
    static let controllerSize: Float = 1.4

    /// キーボードの傾き（度）。奥を下げて、正面から見てもキーの面が見えるようにする。前腕も、同じだけ下げる
    static let keyboardTilt: Float = 16
    /// ゲームコントローラーの、表の面を顔のほうへ起こす角度（度）
    static let controllerLift: Float = 34

    /// 位置の調整の 1 が、腕の長さ（肩から手首まで）のどれだけか
    static let offsetReach: Float = 0.5

    /// 小道具の、いちばん遠い端までの水平の距離（左右の肩のまんなかを通る縦の軸から。モデルの座標での長さ）。
    /// モデルの向きを変えても、小道具はこの距離より外へ出ない。表示範囲の外の余白を決めるのに使う
    public var reach: Float {
        let h = arms.hand
        let far: Float
        switch activity {
        case .controller:
            // まんなかが動く幅（傾ける・引く・ゆれ）と、向きを変えても収まる半径
            far = simd_length(SIMD2(abs(sideways) + 0.24 * h, max(home.z, 0) + 0.09 * h)) + 0.75 * size
        default:
            // 奥の角。幅は 2.1、奥行きは 0.76（大きさ 1 のとき）
            far = simd_length(SIMD2(abs(sideways) + 1.05 * size, max(home.z, 0) + 0.74 * h + 0.38 * size))
        }
        return far.isFinite ? far : 0
    }

    /// 体の前に出す。置く所の候補を、wanted から fallback（x と y）へ少しずつ動かしながら、
    /// 体の前面より前（needed が返す z 以上）に置いても手首が届く、はじめの候補を返す。
    /// どれも届かない体つき（腕が短く、体が厚い）では、いちばん届きやすい候補。腕は、そこへ向けて伸ばす。
    /// shift は、利用者による位置の調整（上下と前後）。決めた所から動かす。体の前面より手前へは、動かさない
    private static func placed(
        _ wanted: SIMD3<Float>, toward fallback: SIMD2<Float>, arms: AvatarArmGeometry, shift: SIMD3<Float>,
        wrist: (SIMD3<Float>) -> SIMD3<Float>, needed: (Float) -> Float
    ) -> SIMD3<Float> {
        var point = settled(wanted, toward: fallback, arms: arms, wrist: wrist, needed: needed)
        guard shift.y != 0 || shift.z != 0 else { return point }
        point.y += shift.y
        point.z = max(point.z + shift.z, needed(point.y))
        return point
    }

    private static func settled(
        _ wanted: SIMD3<Float>, toward fallback: SIMD2<Float>, arms: AvatarArmGeometry,
        wrist: (SIMD3<Float>) -> SIMD3<Float>, needed: (Float) -> Float
    ) -> SIMD3<Float> {
        let reachable = (arms.upper + arms.lower) * 0.97
        var best = wanted, slack = -Float.greatestFiniteMagnitude
        for i in 0...8 {
            let t = Float(i) / 8
            var point = SIMD3(wanted.x + (fallback.x - wanted.x) * t, wanted.y + (fallback.y - wanted.y) * t, wanted.z)
            point.z = max(wanted.z, needed(point.y))
            let room = reachable - simd_length(wrist(point) - SIMD3(arms.shoulder, 0, 0))
            guard room.isFinite else { continue }
            if room >= 0 { return point }
            if room > slack {
                slack = room
                best = point
            }
        }
        return best
    }

    /// キーボードを打つときの、手首を置く所。ひじを体の横に置いて、手を体の前に出した所。体が厚いモデルでは、体の前面より前へ出す
    private static func keyboardHome(arms: AvatarArmGeometry, size: Float, shift: SIMD3<Float>) -> SIMD3<Float> {
        let h = arms.hand, arm = arms.upper + arms.lower
        let tilt = Author.degrees(keyboardTilt)
        // 手首から、キーボードの手前の縁までの、前への距離
        let edge = (0.74 * h - 0.38 * size) * cos(tilt)
        let wanted = SIMD3<Float>(homeKey * keyPitch * size + 0.12 * h, -1.12 * arms.upper, 1.02 * arms.lower)
        // 届かないときは、手を上げ、肩の前へ寄せる（キーボードの上からは出ない）
        let fallback = SIMD2<Float>(max(wanted.x, min(arms.shoulder, 0.8 * size)), -0.15 * arm)
        return placed(wanted, toward: fallback, arms: arms, shift: shift, wrist: { $0 }) { y in
            max(
                arms.front.depth(from: y - 0.45 * h - 0.15 * size, to: y + 0.15 * h) + 0.12 * size - edge,
                arms.front.depth(from: y - 0.25 * h, to: y + 0.25 * h) + 0.2 * h
            )
        }
    }

    /// ゲームコントローラーのまんなかから手首まで（コントローラーの向きで。体の左の手）
    private static func controllerGrip(arms: AvatarArmGeometry, size: Float) -> SIMD3<Float> {
        SIMD3(0.35 * size + 0.39 * arms.hand, -0.13 * size + 0.07 * arms.hand, -0.33 * size - 0.11 * arms.hand)
    }

    /// ゲームコントローラーを持つ所（コントローラーのまんなか）。体が厚いモデルでは、体の前面より前へ出す
    private static func controllerHome(arms: AvatarArmGeometry, size: Float, shift: SIMD3<Float>) -> SIMD3<Float> {
        let h = arms.hand, arm = arms.upper + arms.lower
        let lifted = simd_quatf(angle: -Author.degrees(controllerLift), axis: Author.xAxis)
        let grip = lifted.act(controllerGrip(arms: arms, size: size))
        // 持ち手の先（体にいちばん近い所）
        let end = lifted.act(SIMD3(0, -0.22, -0.5) * size)
        let wanted = SIMD3<Float>(0, -0.98 * arms.upper, 1.2 * arms.lower)
        return placed(wanted, toward: SIMD2(0, -0.15 * arm), arms: arms, shift: shift, wrist: { $0 + grip }) { y in
            max(
                arms.front.depth(from: y + end.y - 0.1 * size, to: y + 0.15 * size) + 0.1 * size - end.z,
                arms.front.depth(from: y + grip.y - 0.3 * h, to: y + grip.y + 0.3 * h) + 0.2 * h - grip.z
            )
        }
    }

    // MARK: 姿勢

    /// time の手もとの姿勢
    public func pose(at time: Double) -> AvatarHandsPose {
        let time = time.isFinite ? time : 0
        switch activity {
        case .controller: return controller(at: time)
        case .keyboard, .standard: return keyboard(at: time)
        }
    }

    /// キーボードを打つ。ひじを体の横に置いて、両手を体の前に出す。手は、打つキーの上まで動き、打鍵ごとに、手と指が下がる
    private func keyboard(at time: Double) -> AvatarHandsPose {
        let h = arms.hand
        let tilt = Author.degrees(Self.keyboardTilt)
        // キーボードの面に沿った奥の向きと、面の向き
        let along = SIMD3<Float>(0, -sin(tilt), cos(tilt)), normal = SIMD3<Float>(0, cos(tilt), sin(tilt))
        let pitch = Self.keyPitch * size, depth = Self.keyRow * size

        let near = strokes(around: time, window: 0.4)
        var pose = AvatarMotionPose()
        var bare: [simd_quatf] = []
        for left in [true, false] {
            let salt: UInt64 = left ? 100 : 200
            // 指ごとの下がり具合と、手を運ぶ先（手を置いた所からのずれ。外側へ、奥へ）
            var pressed = [Float](repeating: 0, count: 5)
            var total: Float = 0
            var shift = SIMD2<Float>(0, 0)
            for stroke in near where stroke.left == left {
                let p = Self.press(time - stroke.time)
                let finger = min(max(stroke.finger, 0), 4)
                pressed[finger] = max(pressed[finger], p)
                // 手は、打つ前からキーの上へ動き、打った時刻には、キーの上にある
                let w = Self.smooth(1 - abs(time - stroke.time) / 0.34)
                total += w
                let outward = (left ? stroke.x : -stroke.x) - Self.homeKey
                shift += SIMD2(outward * pitch, min(max(stroke.row, -2), 2) * depth) * w
            }
            // 打つキーが無いあいだは、手を置いた所へ戻る
            shift = shift / max(total, 1)
            // 手は、体のまんなかを越えない（左右の手が重ならないように）
            shift.x = max(shift.x, 0.34 * h - home.x)
            let down = pressed.max() ?? 0
            // 手は、キーから少し浮かせておく。打つときに下げ、運ぶあいだは、さらに浮かせる
            let moving = min(total, 1) * (1 - down)
            let hover = (0.05 + 0.05 * moving - 0.09 * down) * h
            // 打っていないあいだも、わずかに動く
            let drift = SIMD3(Self.noise(time * 0.31, salt + 1), Self.noise(time * 0.27, salt + 2), Self.noise(time * 0.23, salt + 3)) * 0.012 * h
            // 位置の調整の左右のずれは、左右の手を同じ向きへ動かす（x は外側なので、右の手では向きが逆）
            let wrist = home + drift + SIMD3(shift.x + (left ? sideways : -sideways), 0, 0) + along * shift.y + normal * hover

            // 手は、キーボードの面に沿って奥を向く。親指の側を、少し上げる。外へ運んだ手は、少し外を向く
            let turn = min(max(shift.x / (3 * pitch), -1), 1) * 0.16
            let hand = Self.handRotation(fingers: along + SIMD3(-0.06 + turn, 0, 0) + normal * (0.1 - 0.12 * down), palm: -normal + SIMD3(-0.14, 0, 0))
            var fingers = Fingers(curl: [SIMD3(14, 30, 18), SIMD3(17, 32, 18), SIMD3(17, 30, 16), SIMD3(12, 26, 16)], thumb: SIMD3(22, 24, 10))
            for i in 0..<4 {
                let p = pressed[i + 1]
                // となりの指も、つられて少し下がる
                let dragged = 0.22 * max(i > 0 ? pressed[i] : 0, i < 3 ? pressed[i + 2] : 0)
                let wiggle = 2 * Self.noise(time * 0.9, salt + 10 + UInt64(i))
                // 打たない指は、少し持ち上げる。打つ指は、付け根から下げて、先を伸ばす
                let lifted = 4 * down * (1 - p)
                fingers.curl[i] += SIMD3(20 * max(p, dragged) - lifted + wiggle, -8 * p, -5 * p)
            }
            fingers.thumb.x += 14 * pressed[0] + 1.5 * Self.noise(time * 0.8, salt + 20)
            let local = set(&pose, left: left, wrist: wrist, hand: hand, fingers: fingers)
            bare.append(Self.flexed(local, by: 18 * down, left: left))
        }
        // キーボードは、体のまんなか、手首の少し先・少し下。キーの面は、指先が下りる高さ
        let position = SIMD3<Float>(sideways, home.y, home.z) + along * (0.74 * h) - normal * (0.154 * h + 0.046 * size)
        let prop = AvatarPropPose(activity: .keyboard, position: position, rotation: simd_quatf(angle: tilt, axis: Author.xAxis), scale: size)
        return AvatarHandsPose(pose: pose, bareLeftHand: bare[0], bareRightHand: bare[1], prop: prop)
    }

    /// 区切りごとに、ときどき起きる動き（ボタンを押す、コントローラーを傾ける）。time での大きさ（0...1）と、向き（−1...1。大きさを掛けた値）。
    /// before と after は、動きはじめてから山までと、山から戻るまでの秒数
    private static func taps(_ time: Double, every: Double, chance: Double, salt: UInt64, before: Double = 0.06, after: Double = 0.16) -> (press: Float, aim: Float) {
        guard every > 0, abs(time) < 1e9 else { return (0, 0) }
        let index = Int((time / every).rounded(.down))
        var best: Float = 0, aim: Float = 0
        for i in (index - 1)...(index + 1) where unit(i, salt) < chance {
            let at = (Double(i) + 0.3 + unit(i, salt + 1) * 0.4) * every
            let p = press(time - at, before: before, after: after)
            if p > best {
                best = p
                aim = Float(unit(i, salt + 2) * 2 - 1)
            }
        }
        return (best, aim * best)
    }

    /// ゲームコントローラーを、両手で体の前に持つ。親指でスティックとボタンを、人差し指でトリガーを操作しながら、
    /// コントローラーごと傾け、振り、引き上げる（ゲームに力が入っている動き）
    private func controller(at time: Double) -> AvatarHandsPose {
        let h = arms.hand
        func n(_ rate: Double, _ salt: UInt64) -> Float { Self.noise(time * rate, salt) }
        // ときどき、コントローラーごと大きく傾ける（ハンドルを切る、よける）。ときどき、引き上げる（力が入る）
        let lean = Self.taps(time, every: 1.1, chance: 0.6, salt: 320, before: 0.2, after: 0.5).aim
        let pull = Self.taps(time, every: 2.1, chance: 0.5, salt: 330, before: 0.16, after: 0.6).press
        // ボタンを押すたびに、わずかに沈む
        let mash = Self.taps(time, every: 0.24, chance: 0.5, salt: 520).press
        // コントローラーの向き：表の面を、顔のほうへ起こす。そこから、左右に傾け、ひねり、起こし具合を変える
        let lift = Author.degrees(Self.controllerLift + 6 * n(0.5, 301) + 3 * n(1.6, 302) + 13 * pull)
        let roll = Author.degrees(10 * n(0.45, 303) + 5 * n(1.4, 304) + 24 * lean)
        let yaw = Author.degrees(8 * n(0.6, 305) - 9 * lean)
        let rotation = simd_quatf(angle: -lift, axis: Author.xAxis) * simd_quatf(angle: yaw, axis: Author.yAxis) * simd_quatf(angle: roll, axis: Author.zAxis)
        // 置く所：ゆっくり揺れながら、傾けた側へ寄り、引き上げる
        let center = home + SIMD3(n(0.4, 306), n(0.5, 307), n(0.45, 308)) * SIMD3(0.08, 0.05, 0.04) * h
            + SIMD3(0.16 * lean, 0.15 * pull - 0.025 * mash, 0.05 * pull) * h + SIMD3(sideways, 0, 0)
        let grip = Self.controllerGrip(arms: arms, size: size)
        // 手に対して大きいコントローラーでは、握る指を開く
        let open = min(max(size / h - 1, 0), 2) * 9

        var pose = AvatarMotionPose()
        var bare: [simd_quatf] = []
        for left in [true, false] {
            let salt: UInt64 = left ? 400 : 500
            // 右の手は、左右を入れ替えた向きで計算する
            let turned = left ? rotation : Author.mirrored(rotation)
            let middle = SIMD3<Float>(left ? center.x : -center.x, center.y, center.z)
            // 手首は、持ち手の外側・手前
            let wrist = middle + turned.act(grip)
            // 手は、持ち手を外と下から包む。指の付け根は内側の下を向き、手のひらは内側の上を向く。親指の側が、表の面に来る
            let hand = turned * Self.handRotation(fingers: SIMD3(-0.8, -0.42, 0.42), palm: SIMD3(-0.62, 0.72, -0.3))

            // 中指・薬指・小指は、持ち手を握る。人差し指は、トリガーに掛ける
            let squeeze = 3 * n(0.7, salt + 1)
            let trigger = Self.taps(time, every: 0.5, chance: left ? 0.16 : 0.32, salt: salt + 30).press
            var fingers = Fingers(
                curl: [
                    SIMD3(18 + 14 * trigger, 34 + 16 * trigger, 24),
                    SIMD3(48 + squeeze - open, 66 - open, 42), SIMD3(54 + squeeze - open, 70 - open, 44), SIMD3(58 + squeeze - open, 70 - open, 44),
                ],
                spread: 30, thumb: SIMD3(30, 4, 14)
            )
            var busy: Float
            if left {
                // 左の親指：スティックを倒す
                let stick = SIMD2(n(1.3, salt + 10), n(1.1, salt + 11))
                fingers.thumb += SIMD3(9 * stick.y, 12 * stick.x, 5 * stick.x)
                busy = simd_length(stick) * 0.5
            } else {
                // 右の親指：ボタンを押す
                let tap = Self.taps(time, every: 0.24, chance: 0.5, salt: 520)
                fingers.thumb += SIMD3(11 * tap.press, 12 * tap.aim, 6 * tap.press)
                busy = tap.press
            }
            busy = max(busy, trigger)
            let local = set(&pose, left: left, wrist: wrist, hand: hand, fingers: fingers)
            bare.append(Self.flexed(local, by: 9 * busy, left: left))
        }
        let prop = AvatarPropPose(activity: .controller, position: center, rotation: simd_normalize(rotation), scale: size)
        return AvatarHandsPose(pose: pose, bareLeftHand: bare[0], bareRightHand: bare[1], prop: prop)
    }
}

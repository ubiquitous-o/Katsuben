import Foundation

/// アバターの動きの予定表。声の大きさから口の開きを決め、まばたきの時刻も決めておく。
/// どの時刻の絵も、時刻だけから同じに決まる（好きな位置から再生でき、プレビューと書き出しが一致する）
public struct AvatarTrack: Sendable {
    private static let rate = VoiceLevels.rate
    /// まばたきで目を閉じている秒数
    private static let blinkLength = 0.12
    /// 話し始めの弾みにかける秒数
    private static let hopLength = 0.28

    /// 口の開き（0...1）。1/60 秒ごと
    private let mouth: [Float]
    /// 口を開いた絵を出すか。2 枚の絵を切り替えるとき用に、細かくばたつかないようにしてある
    private let open: [Bool]
    /// しばらく黙ったあとに話し始めた時刻
    public let onsets: [Double]
    /// まばたきを始める時刻
    public let blinks: [Double]

    /// 何も動かさない
    public static let still = AvatarTrack(levels: nil, duration: 0, sensitivity: 0.5)

    /// sensitivity は口の感度（0...1）。大きいほど、小さな声でも口が開く
    public init(levels: VoiceLevels?, duration: Double, sensitivity: Double) {
        let (mouth, open) = Self.mouthTrack(levels: levels, sensitivity: min(max(sensitivity, 0), 1))
        self.mouth = mouth
        self.open = open

        // 0.4 秒より長く閉じていたあとに開いたら、話し始め
        var onsets: [Double] = []
        var closedRun = Int.max / 2
        for (i, isOpen) in open.enumerated() {
            if isOpen {
                if closedRun >= Int(0.4 * Self.rate) { onsets.append(Double(i) / Self.rate) }
                closedRun = 0
            } else {
                closedRun += 1
            }
        }
        self.onsets = onsets

        // まばたきは 2〜6 秒おき。ときどき 2 回続ける。乱数の種を固定して、毎回同じ時刻にする
        var blinks: [Double] = []
        var random = SplitMix(seed: 0x4B41_5453_5542_454E)
        var t = 1.2 + random.unit() * 2
        while t < duration {
            blinks.append(t)
            if random.unit() < 0.18 { blinks.append(t + 0.3) }
            t += 2.2 + random.unit() * 3.8
        }
        self.blinks = blinks
    }

    private static func mouthTrack(levels: VoiceLevels?, sensitivity: Double) -> (mouth: [Float], open: [Bool]) {
        // 全体がごく小さい音なら、声は入っていないとみなす
        guard let levels, !levels.values.isEmpty, levels.peak > -60 else { return ([], []) }
        // 大きい声より drop だけ小さい音から、口を開く。ただし、静かなときの音（雑音）では開かない
        let drop = 12 + 24 * sensitivity
        let threshold = max(levels.peak - drop, levels.floor + 6)
        let span = 14.0
        // 開くときは速く、閉じるときは少しゆっくり
        let attack = Float(1 - exp(-1 / (rate * 0.03)))
        let release = Float(1 - exp(-1 / (rate * 0.08)))

        var target = levels.values.map { value in
            Float(min(max((VoiceLevels.decibels(value) - threshold) / span, 0), 1)).squareRoot()
        }
        // キーボードを打つ音のような一瞬の音（0.07 秒未満）では、口を開かない。
        // 録画のあとで調べるので、音の長さを先まで見てから決められる
        var start: Int?
        for i in 0...target.count {
            if i < target.count, target[i] > 0 {
                if start == nil { start = i }
            } else if let s = start {
                if i - s < 4 { for j in s..<i { target[j] = 0 } }
                start = nil
            }
        }

        var mouth = [Float](repeating: 0, count: target.count)
        var y: Float = 0
        for (i, x) in target.enumerated() {
            y += (x - y) * (x > y ? attack : release)
            mouth[i] = y
        }

        // 開く・閉じるの境目を分けて、境目の近くで行ったり来たりしないようにする
        var open = [Bool](repeating: false, count: mouth.count)
        var state = false
        for (i, m) in mouth.enumerated() {
            if state { if m < 0.15 { state = false } } else if m > 0.3 { state = true }
            open[i] = state
        }
        // 一瞬だけ（0.05 秒未満）の開閉は無かったことにする
        fill(&open, runsOf: false, shorterThan: 3, with: true)
        fill(&open, runsOf: true, shorterThan: 3, with: false)
        return (mouth, open)
    }

    /// value が続く区間のうち、短いものを replacement で埋める。端にかかる区間はそのまま
    private static func fill(_ flags: inout [Bool], runsOf value: Bool, shorterThan limit: Int, with replacement: Bool) {
        var start: Int?
        for i in 0...flags.count {
            let matches = i < flags.count && flags[i] == value
            if matches {
                if start == nil { start = i }
            } else if let s = start {
                if s > 0, i < flags.count, i - s < limit {
                    for j in s..<i { flags[j] = replacement }
                }
                start = nil
            }
        }
    }

    /// 口の開き（0...1）
    public func mouthOpenness(at time: Double) -> Double {
        guard !mouth.isEmpty, time >= 0 else { return 0 }
        let position = time * Self.rate
        let i = Int(position)
        guard i < mouth.count else { return 0 }
        let a = Double(mouth[i])
        let b = i + 1 < mouth.count ? Double(mouth[i + 1]) : a
        return a + (b - a) * (position - Double(i))
    }

    /// 口を開いた絵を出すか
    public func isMouthOpen(at time: Double) -> Bool {
        let i = Int(time * Self.rate)
        return time >= 0 && i < open.count && open[i]
    }

    public func isBlinking(at time: Double) -> Bool {
        guard let last = Self.last(in: blinks, atOrBefore: time) else { return false }
        return time - last < Self.blinkLength
    }

    /// 話し始めの弾み（0...1）。話し始めに 1 回だけ持ち上がって戻る
    public func hop(at time: Double) -> Double {
        guard let last = Self.last(in: onsets, atOrBefore: time) else { return 0 }
        let p = (time - last) / Self.hopLength
        return p < 1 ? sin(.pi * p) : 0
    }

    /// 小さい順に並んだ times の中で、time 以前の最後の値
    private static func last(in times: [Double], atOrBefore time: Double) -> Double? {
        var low = 0, high = times.count
        while low < high {
            let mid = (low + high) / 2
            if times[mid] <= time { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? times[low - 1] : nil
    }
}

/// 種から同じ並びを作る乱数
private struct SplitMix {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 以上 1 未満
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

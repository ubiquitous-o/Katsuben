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
    /// 話している度合い（0...1）。話し始めるとなめらかに上がり、黙るとゆっくり下がる。身ぶりの大きさに使う
    private let talk: [Float]
    /// 声の高さ（-1...1）。ふだんの高さを 0 として、高いと正
    private let intonation: [Float]
    /// 強く言った所の山（0...1）
    private let emphasis: [Float]
    /// 強く言った時刻
    public let beats: [Double]
    /// 字幕ごとの気分
    private let moods: [MoodSpan]
    /// しばらく黙ったあとに話し始めた時刻
    public let onsets: [Double]
    /// まばたきを始める時刻
    public let blinks: [Double]

    /// 何も動かさない
    public static let still = AvatarTrack(levels: nil, duration: 0, sensitivity: 0.5)

    /// sensitivity は口の感度（0...1）。大きいほど、小さな声でも口が開く。
    /// captions は話している言葉（字幕）。気分を読み取って、表情と身ぶりに使う
    public init(levels: VoiceLevels?, duration: Double, sensitivity: Double, captions: [CaptionSegment] = []) {
        let (mouth, open) = Self.mouthTrack(levels: levels, sensitivity: min(max(sensitivity, 0), 1))
        self.mouth = mouth
        self.open = open
        let intonation = Self.intonationTrack(pitch: levels?.pitch ?? [], count: mouth.count)
        self.intonation = intonation
        (emphasis, beats) = Self.emphasisTrack(mouth: mouth, intonation: intonation)
        moods = captions
            .filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
            .map { MoodSpan(start: $0.start, end: $0.end, mood: AvatarMood.estimate(text: $0.text)) }
            .filter { $0.mood != .neutral }
            .sorted { $0.start < $1.start }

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

        // 息つぎ（0.6 秒まで）のあいだは、話し続けているとみなす。そのうえで、上がり下がりをなめらかにする
        var speaking = open
        Self.fill(&speaking, runsOf: false, shorterThan: Int(0.6 * Self.rate), with: true)
        let rise = Float(1 - exp(-1 / (Self.rate * 0.18)))
        let fall = Float(1 - exp(-1 / (Self.rate * 0.45)))
        var talk = [Float](repeating: 0, count: speaking.count)
        var level: Float = 0
        for (i, on) in speaking.enumerated() {
            let target: Float = on ? 1 : 0
            level += (target - level) * (target > level ? rise : fall)
            talk[i] = level
        }
        self.talk = talk

        // まばたきは 2〜6 秒おき。ときどき 2 回続ける。乱数の種を固定して、毎回同じ時刻にする
        var blinks: [Double] = []
        var random = SplitMix(seed: 0x4B41_5453_5542_454E)
        var t = 1.2 + random.unit() * 2
        // 長さは保存ファイルから来る。壊れた値で終わらなくならないよう、上限を付ける
        let end = duration.isFinite ? min(duration, VoiceLevels.longest) : 0
        while t < end {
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

    /// 声の高さを、ふだんの高さからの上がり下がり（-1...1）に直す。声の高さが決まらない所は、ゆっくり 0 に戻す
    private static func intonationTrack(pitch: [Float], count: Int) -> [Float] {
        var result = [Float](repeating: 0, count: count)
        let voiced = pitch.filter { $0 > 0 }.map { log2($0) }.sorted()
        // 声の高さが測れた所が少なすぎる（0.5 秒未満）なら、使わない
        guard count > 0, voiced.count >= 30 else { return result }
        func pick(_ fraction: Double) -> Float { voiced[Int((Double(voiced.count - 1) * fraction).rounded())] }
        let middle = pick(0.5)
        // 上下の幅。抑揚の少ない声でも大きく振れすぎないよう、下限（約 2 半音）を付ける
        let span = max((pick(0.9) - pick(0.1)) / 2, 0.17)
        let follow = Float(1 - exp(-1 / (rate * 0.1)))
        let fade = Float(1 - exp(-1 / (rate * 0.5)))
        var y: Float = 0
        for i in 0..<count {
            if i < pitch.count, pitch[i] > 0 {
                let target = min(max((log2(pitch[i]) - middle) / span, -1), 1)
                y += (target - y) * follow
            } else {
                y -= y * fade
            }
            result[i] = y
        }
        return result
    }

    /// 強く言った所を探す。口の開き（声の大きさ）が、前後より目立って大きくなった瞬間
    private static func emphasisTrack(mouth: [Float], intonation: [Float]) -> (emphasis: [Float], beats: [Double]) {
        let count = mouth.count
        var emphasis = [Float](repeating: 0, count: count)
        guard count > 0 else { return (emphasis, []) }
        // 前後 0.35 秒の平均
        var prefix = [Float](repeating: 0, count: count + 1)
        for i in 0..<count { prefix[i + 1] = prefix[i] + mouth[i] }
        let half = Int(0.35 * rate)
        let near = Int(0.12 * rate)
        var found: [(index: Int, strength: Float)] = []
        for i in 0..<count where mouth[i] > 0.35 {
            let a = max(i - half, 0), b = min(i + half + 1, count)
            let average = (prefix[b] - prefix[a]) / Float(b - a)
            let excess = mouth[i] - average
            guard excess > 0.1 else { continue }
            let lo = max(i - near, 0), hi = min(i + near, count - 1)
            guard !(lo...hi).contains(where: { mouth[$0] > mouth[i] || (mouth[$0] == mouth[i] && $0 < i) }) else { continue }
            let strength = min(0.4 + 1.6 * excess + 0.25 * max(intonation[i], 0), 1)
            // 近すぎる（0.4 秒未満）ものは、強いほうだけ残す
            if let last = found.last, i - last.index < Int(0.4 * rate) {
                if strength > last.strength { found[found.count - 1] = (i, strength) }
            } else {
                found.append((i, strength))
            }
        }
        // 山の形：すばやく上がって（0.08 秒）、ゆっくり戻る（0.4 秒）
        let rise = Int(0.08 * rate), fall = Int(0.4 * rate)
        for (index, strength) in found {
            for j in max(index - rise, 0)...min(index + fall, count - 1) {
                let p: Float = j < index ? 1 - Float(index - j) / Float(rise) : pow(1 - Float(j - index) / Float(fall), 2)
                emphasis[j] = max(emphasis[j], strength * p)
            }
        }
        return (emphasis, found.map { Double($0.index) / rate })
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

    /// 話している度合い（0...1）。口の開きより、ゆっくり変わる
    public func talkAmount(at time: Double) -> Double {
        guard !talk.isEmpty, time >= 0 else { return 0 }
        let position = time * Self.rate
        let i = Int(position)
        guard i < talk.count else { return 0 }
        let a = Double(talk[i])
        let b = i + 1 < talk.count ? Double(talk[i + 1]) : a
        return a + (b - a) * (position - Double(i))
    }

    /// 声の高さ（-1...1）
    public func intonation(at time: Double) -> Double { Self.value(in: intonation, at: time) }

    /// 強く言った所の山（0...1）
    public func emphasis(at time: Double) -> Double { Self.value(in: emphasis, at: time) }

    /// 字幕の言葉から読み取った気分。字幕の頭でなめらかに現れ、終わったあとにゆっくり消える。
    /// 問いかけは、文の終わりに向けて強くなる
    public func mood(at time: Double) -> AvatarMood {
        guard !moods.isEmpty else { return .neutral }
        var low = 0, high = moods.count
        while low < high {
            let mid = (low + high) / 2
            if moods[mid].start - Self.moodLead <= time { low = mid + 1 } else { high = mid }
        }
        var mood = AvatarMood.neutral
        // 直前の字幕が消えかけているあいだに、次の字幕が始まることがある。2 つまで見る
        for index in [low - 1, low - 2] where index >= 0 {
            let span = moods[index]
            let appear = min(max((time - span.start + Self.moodLead) / 0.25, 0), 1)
            let vanish = min(max((span.end + 0.5 - time) / 0.5, 0), 1)
            var part = span.mood.scaled(by: appear * vanish)
            let progress = min(max((time - span.start) / (span.end - span.start), 0), 1)
            part.question = span.mood.question * vanish * min(max((progress - 0.35) / 0.4, 0), 1)
            mood = mood.adding(part)
        }
        return mood
    }

    /// 声と言葉の調子をまとめたもの
    public func cue(at time: Double) -> AvatarCue {
        AvatarCue(
            intonation: intonation(at: time), emphasis: emphasis(at: time),
            beat: Self.count(in: beats, atOrBefore: time + 0.08), mood: mood(at: time)
        )
    }

    /// 気分が、字幕の頭より少し先に現れ始める秒数
    private static let moodLead = 0.1

    private static func value(in values: [Float], at time: Double) -> Double {
        guard !values.isEmpty, time >= 0 else { return 0 }
        let position = time * rate
        let i = Int(position)
        guard i < values.count else { return 0 }
        let a = Double(values[i])
        let b = i + 1 < values.count ? Double(values[i + 1]) : a
        return a + (b - a) * (position - Double(i))
    }

    /// 話している最中か。息つぎの短い間は、話しているうちに入れる。体の絵を差し替えるのに使う
    public func isTalking(at time: Double) -> Bool { talkAmount(at: time) > 0.5 }

    /// 口を開いた絵を出すか
    public func isMouthOpen(at time: Double) -> Bool {
        let i = Int(time * Self.rate)
        return time >= 0 && i < open.count && open[i]
    }

    public func isBlinking(at time: Double) -> Bool {
        guard let last = Self.last(in: blinks, atOrBefore: time) else { return false }
        return time - last < Self.blinkLength
    }

    /// 目の閉じ具合（0...1）。すばやく閉じて、少しゆっくり開く。3D モデルのまぶたに使う
    public func blinkAmount(at time: Double) -> Double {
        guard let last = Self.last(in: blinks, atOrBefore: time) else { return 0 }
        let p = (time - last) / Self.blinkLength
        guard p < 1 else { return 0 }
        return p < 0.4 ? p / 0.4 : (1 - p) / 0.6
    }

    /// 話し始めの弾み（0...1）。話し始めに 1 回だけ持ち上がって戻る
    public func hop(at time: Double) -> Double {
        guard let last = Self.last(in: onsets, atOrBefore: time) else { return 0 }
        let p = (time - last) / Self.hopLength
        return p < 1 ? sin(.pi * p) : 0
    }

    /// 小さい順に並んだ times の中で、time 以前の最後の値
    private static func last(in times: [Double], atOrBefore time: Double) -> Double? {
        let n = count(in: times, atOrBefore: time)
        return n > 0 ? times[n - 1] : nil
    }

    /// 小さい順に並んだ times の中で、time 以前の値の個数
    private static func count(in times: [Double], atOrBefore time: Double) -> Int {
        var low = 0, high = times.count
        while low < high {
            let mid = (low + high) / 2
            if times[mid] <= time { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

/// 字幕 1 つぶんの気分
private struct MoodSpan: Sendable {
    var start: Double
    var end: Double
    var mood: AvatarMood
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

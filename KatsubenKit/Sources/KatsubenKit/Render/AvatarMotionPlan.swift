import Foundation
import simd

/// 体のアニメーションの予定表。話しているあいだに、会話のアニメーションを順に付ける。
/// 字幕の言葉に合うもの（あいさつ、うなずき、驚きなど）があれば、その言葉の所で使う。
/// 話していないあいだは、待機のアニメーションを繰り返す（待機のアニメーションが無ければ、何も付けない）。
/// 同じ声・字幕・アニメーションからは、いつも同じ予定表ができる（編集画面と書き出しで同じ絵にするため）
public struct AvatarMotionPlan: Sendable {
    struct Item: Equatable, Sendable {
        /// clips の中の位置
        var clip: Int
        /// アニメーションを始める時刻（元の録画の時刻）
        var start: Double
        /// 話しているひと続きの、はじめと終わり
        var spanStart: Double
        var spanEnd: Double
        /// ひと続きの、はじめの 1 本か
        var first: Bool
    }

    public let clips: [AvatarMotionClip]
    private(set) var items: [Item] = []
    /// 待機のアニメーション（clips の中の位置）
    private(set) var idle: Int?

    /// アニメーションどうしを、なめらかにつなぐ時間
    static let fade = 0.4
    /// 話し始めに、ふだんの立ち姿からアニメーションへ移る時間と、話し終わりに戻る時間
    static let enter = 0.4
    static let leave = 0.7

    /// track は声の予定表、captions は字幕（元の録画の時刻）、duration は録画の長さ
    public init?(clips: [AvatarMotionClip], track: AvatarTrack, captions: [CaptionSegment], duration: Double) {
        let clips = clips.filter { $0.frames >= 2 && $0.duration >= 0.5 }
        guard !clips.isEmpty, duration.isFinite, duration > 0 else { return nil }
        self.clips = clips
        idle = clips.firstIndex { $0.category == .idle }

        // 話しているひと続きを探す。短い間（息つぎ）は、つなげる
        let step = 0.05
        let count = Int(min(duration, VoiceLevels.longest) / step)
        var spans: [(start: Double, end: Double)] = []
        var began: Double?
        for i in 0...max(count, 0) {
            let time = Double(i) * step
            let on = i < count && track.talkAmount(at: time) >= 0.5
            if on {
                if began == nil { began = time }
            } else if let b = began {
                if let last = spans.last, b - last.end < 0.9 {
                    spans[spans.count - 1].end = time
                } else {
                    spans.append((b, time))
                }
                began = nil
            }
        }
        spans = spans.filter { $0.end - $0.start >= 0.35 }.map { (max($0.start - 0.2, 0), $0.end) }

        // 場面ごとのアニメーション。待機のものは、話しているあいだには使わない
        var pools: [AvatarMotionClip.Category: [Int]] = [:]
        for (index, clip) in clips.enumerated() where clip.category != .idle { pools[clip.category, default: []].append(index) }
        let talkPool = pools[.talk] ?? clips.indices.filter { clips[$0].category != .idle }
        // 話していない（または会話のアニメーションが無い）なら、待機だけ
        guard !spans.isEmpty, !talkPool.isEmpty else {
            if idle == nil { return nil }
            return
        }

        // 字幕ごとの場面。話しているあいだの身ぶりで足りるものは nil
        let cues: [(start: Double, end: Double, category: AvatarMotionClip.Category)] = captions
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }
            .compactMap { caption in
                guard let category = Self.category(text: caption.text), pools[category] != nil else { return nil }
                return (caption.start, caption.end, category)
            }
        var usedCue = [Bool](repeating: false, count: cues.count)
        var lastCueTime = -Double.infinity
        var lastCategoryTime: [AvatarMotionClip.Category: Double] = [:]

        var random = SplitMix(seed: 0x4B41_5453_5542_4D4F)
        var lastUsed = [Int](repeating: -1, count: clips.count)
        var turn = 0
        var previous: Int?
        func pick(_ pool: [Int]) -> Int {
            var candidates = pool.count > 1 ? pool.filter { $0 != previous } : pool
            // しばらく使っていないものから選ぶ
            let oldest = candidates.map { lastUsed[$0] }.min() ?? -1
            candidates = candidates.filter { lastUsed[$0] == oldest }
            let chosen = candidates[Int(random.unit() * Double(candidates.count)) % candidates.count]
            turn += 1
            lastUsed[chosen] = turn
            previous = chosen
            return chosen
        }
        /// time で使える、言葉に合った場面。from...to に始まる字幕から探す
        func cue(from: Double, to: Double, before limit: Double) -> Int? {
            for (index, cue) in cues.enumerated() where !usedCue[index] {
                if cue.start > to { break }
                guard cue.start >= from, cue.start < limit else { continue }
                // 同じ場面の動きを続けて使わない。言葉に合わせた動きどうしも、少し間をあける
                guard cue.start - lastCueTime >= 2.5, cue.start - (lastCategoryTime[cue.category] ?? -.infinity) >= 10 else { continue }
                return index
            }
            return nil
        }

        var items: [Item] = []
        for (number, span) in spans.enumerated() {
            let nextStart = number + 1 < spans.count ? spans[number + 1].start : Double.infinity
            var time = span.start
            var first = true
            var end = span.end
            let begin = items.count
            while first || time < span.end - 0.3 {
                var chosen: Int
                var isCue = false
                // いま出ている（すぐ出る）字幕の言葉に合う動きがあれば、それを使う
                if let index = cue(from: time - 1.2, to: time + 0.4, before: span.end) {
                    usedCue[index] = true
                    lastCueTime = time
                    lastCategoryTime[cues[index].category] = time
                    chosen = pick(pools[cues[index].category] ?? talkPool)
                    isCue = true
                } else {
                    chosen = pick(talkPool)
                }
                let length = clips[chosen].duration
                var next = time + max(length - Self.fade, 0.5)
                if isCue {
                    // 言葉に合わせた動きは、話し終わっても最後までやる（次に話し始めるまで）
                    end = max(end, min(time + length - Self.leave, nextStart - 0.3))
                } else if let index = cue(from: time + 1.0, to: next - 0.3, before: span.end - 0.4) {
                    // 途中で、言葉に合う動きの字幕が始まる。そこで切り替える
                    next = max(cues[index].start - 0.1, time + 0.5)
                }
                items.append(Item(clip: chosen, start: time, spanStart: span.start, spanEnd: span.end, first: first))
                time = next
                first = false
                if items.count > 20_000 { break }
            }
            for i in begin..<items.count { items[i].spanEnd = end }
        }
        self.items = items
    }

    private static func smooth(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// time 以前に始まった、最後のアニメーション
    private func index(at time: Double) -> Int? {
        var low = 0, high = items.count
        while low < high {
            let mid = (low + high) / 2
            if items[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? low - 1 : nil
    }

    /// time の、待機の姿勢。待機のアニメーションを、繰り返して使う。無ければ nil
    public func idlePose(at time: Double) -> AvatarMotionPose? {
        guard time.isFinite, let idle else { return nil }
        let clip = clips[idle]
        let length = clip.duration
        guard length > 0 else { return nil }
        var local = time.truncatingRemainder(dividingBy: length)
        if local < 0 { local += length }
        return clip.pose(at: local)
    }

    /// time に付けている、話しているあいだのアニメーションと、その強さ
    private func talking(at time: Double) -> (index: Int, weight: Double)? {
        guard time.isFinite, let index = index(at: time) else { return nil }
        let item = items[index]
        let weight = Self.smooth((time - item.spanStart) / Self.enter) * (1 - Self.smooth((time - item.spanEnd) / Self.leave))
        return weight > 0.0005 ? (index, weight) : nil
    }

    /// time の姿勢。話しているあいだは会話のアニメーション、そのほかは待機。どちらも無い時刻は nil
    public func pose(at time: Double) -> AvatarMotionPose? {
        let base = idlePose(at: time)
        guard let (index, weight) = talking(at: time) else { return base }
        let item = items[index]
        var pose = clips[item.clip].pose(at: time - item.start)
        if !item.first, index > 0, time - item.start < Self.fade {
            let before = items[index - 1]
            pose = .blend(clips[before.clip].pose(at: time - before.start), pose, Float(Self.smooth((time - item.start) / Self.fade)))
        }
        if let base {
            // 待機の姿勢から、なめらかに移る
            pose = .blend(base, pose, Float(weight))
            pose.weight = 1
        } else {
            pose.weight = Float(weight)
        }
        return pose
    }

    /// time に付けている、話しているあいだのアニメーションの名前。待機のあいだは nil
    public func clipName(at time: Double) -> String? {
        guard let (index, _) = talking(at: time) else { return nil }
        return clips[items[index].clip].name
    }

    /// 付けたアニメーションの名前と、始める時刻
    public var schedule: [(name: String, start: Double)] { items.map { (clips[$0.clip].name, $0.start) } }

    // MARK: 言葉から場面を決める

    private static let greetings = [
        "こんにちは", "こんばんは", "おはよう", "はじめまして", "初めまして", "よろしく", "さようなら", "バイバイ", "ばいばい", "またね", "また次回", "ご視聴",
        "hello", "hi there", "hi everyone", "welcome", "goodbye", "bye", "see you", "thanks for watching", "good morning", "good evening",
    ]
    private static let agreements = ["はい", "そうです", "そうそう", "なるほど", "その通り", "そのとおり", "たしかに", "確かに", "うん", "ええ、", "yes", "right", "exactly", "sure", "of course", "indeed"]
    private static let refusals = ["いいえ", "違います", "違う", "ちがいます", "ちがう", "ダメ", "だめ", "やめましょう", "無理", "いりません", "不要", "ではありません", "no,", "no.", "don't", "do not", "never", "wrong"]
    private static let pointers = [
        "こちら", "これが", "これは", "これを", "ここ", "ご覧", "見てください", "見てみ", "まず", "次に", "つぎに", "最後に", "ポイント", "重要", "大事", "注目", "例えば", "たとえば", "つまり",
        "this is", "here", "look", "first", "next", "finally", "important", "for example", "let's", "notice",
    ]

    /// 字幕の言葉に合う場面。話しているあいだの身ぶりで足りるなら nil
    static func category(text: String) -> AvatarMotionClip.Category? {
        let text = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has(greetings) { return .greeting }
        let mood = AvatarMood.estimate(text: text)
        switch mood.dominant {
        case .surprise: return .surprise
        case .anger: return .dismiss
        case .sorrow: return .sad
        case .joy where mood.joy >= 0.7: return .happy
        default: break
        }
        if agreements.contains(where: { text.hasPrefix($0) }) { return .agree }
        if has(refusals) { return .dismiss }
        if mood.question >= 0.7 { return .think }
        if has(pointers) { return .present }
        return nil
    }
}

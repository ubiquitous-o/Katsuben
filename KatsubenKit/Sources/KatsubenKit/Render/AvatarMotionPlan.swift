import Foundation
import simd

/// 体のアニメーションの予定表。話しているあいだに、会話のアニメーションを順不同で付ける。
/// 動画の最後には、あいさつのアニメーション（手を振る、おじぎ）のどれか 1 本を付ける。
/// 話していないあいだは、待機のアニメーションを繰り返す（待機のアニメーションが無ければ、何も付けない）。
/// 同じ声・アニメーションからは、いつも同じ予定表ができる（編集画面と書き出しで同じ絵にするため）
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

    /// 動画の終わりから、最後のあいさつが終わるまでの間
    static let tail = 0.2

    /// track は声の予定表、duration は録画の長さ、end は動画が終わる時刻（元の録画の時刻。nil なら録画の終わり）
    public init?(clips: [AvatarMotionClip], track: AvatarTrack, duration: Double, end: Double? = nil) {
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

        // 話しているあいだに使うものと、最後のあいさつに使うもの
        let talkPool = clips.indices.filter { clips[$0].category == .talk }
        let closers = clips.indices.filter { clips[$0].category == .greeting }

        var random = SplitMix(seed: 0x4B41_5453_5542_4D4F)
        var recent: [Int] = []
        /// 順不同で選ぶ。直前の 2 本（候補が少なければ 1 本）は、続けて選ばない
        func pick(_ pool: [Int]) -> Int {
            let avoided = recent.suffix(min(2, max(pool.count - 2, pool.count > 1 ? 1 : 0)))
            let candidates = pool.filter { !avoided.contains($0) }
            let chosen = candidates[Int(random.unit() * Double(candidates.count)) % candidates.count]
            recent.append(chosen)
            if recent.count > 2 { recent.removeFirst() }
            return chosen
        }

        var items: [Item] = []
        if !talkPool.isEmpty {
            for span in spans {
                var time = span.start
                var first = true
                while first || time < span.end - 0.3 {
                    let chosen = pick(talkPool)
                    items.append(Item(clip: chosen, start: time, spanStart: span.start, spanEnd: span.end, first: first))
                    time += max(clips[chosen].duration - Self.fade, 0.5)
                    first = false
                    if items.count > 20_000 { break }
                }
            }
        }

        // 動画の最後に、あいさつを 1 本。動画の終わりの少し前に終わるように始める
        let finish = min(max(end ?? duration, 0), duration)
        if !closers.isEmpty {
            let chosen = closers[Int(random.unit() * Double(closers.count)) % closers.count]
            let length = clips[chosen].duration
            let start = finish - length - Self.tail
            if start >= 0 {
                items.removeAll { $0.start >= start }
                var item = Item(clip: chosen, start: start, spanStart: start, spanEnd: start + length - Self.leave, first: true)
                if let last = items.last, start < last.spanEnd + Self.leave {
                    // 話している途中か、話し終わってすぐ。会話のアニメーションから、そのままつなぐ
                    item.first = false
                    item.spanStart = last.spanStart
                    for i in items.indices where items[i].spanStart == last.spanStart { items[i].spanEnd = item.spanEnd }
                }
                items.append(item)
            }
        }
        if items.isEmpty, idle == nil { return nil }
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

    /// time に付けている、会話か最後のあいさつのアニメーションと、その強さ
    private func talking(at time: Double) -> (index: Int, weight: Double)? {
        guard time.isFinite, let index = index(at: time) else { return nil }
        let item = items[index]
        let weight = Self.smooth((time - item.spanStart) / Self.enter) * (1 - Self.smooth((time - item.spanEnd) / Self.leave))
        return weight > 0.0005 ? (index, weight) : nil
    }

    /// time の姿勢。話しているあいだは会話のアニメーション、動画の最後はあいさつ、そのほかは待機。どれも無い時刻は nil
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

    /// time に付けている、会話か最後のあいさつのアニメーションの名前。待機のあいだは nil
    public func clipName(at time: Double) -> String? {
        guard let (index, _) = talking(at: time) else { return nil }
        return clips[items[index].clip].name
    }

    /// 付けたアニメーションの名前と、始める時刻
    public var schedule: [(name: String, start: Double)] { items.map { (clips[$0.clip].name, $0.start) } }
}

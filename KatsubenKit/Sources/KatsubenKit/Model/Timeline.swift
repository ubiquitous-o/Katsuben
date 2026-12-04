import Foundation

/// 映像トラックに並ぶもの 1 つ。クリップ（元の録画の一部）か、空白
public struct TimelineItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case clip, gap
    }

    public var id = UUID()
    public var kind: Kind
    /// クリップが使う、元の録画の範囲（秒）。空白では使わない
    public var sourceStart: Double
    public var sourceEnd: Double
    /// クリップの再生速度。1 が等速
    public var rate: Double
    /// 空白の長さ（秒）。クリップでは使わない
    public var gapDuration: Double

    public static func clip(sourceStart: Double, sourceEnd: Double, rate: Double = 1, id: UUID = UUID()) -> TimelineItem {
        TimelineItem(id: id, kind: .clip, sourceStart: sourceStart, sourceEnd: sourceEnd, rate: rate, gapDuration: 0)
    }

    public static func gap(_ duration: Double) -> TimelineItem {
        TimelineItem(kind: .gap, sourceStart: 0, sourceEnd: 0, rate: 1, gapDuration: duration)
    }

    public var isClip: Bool { kind == .clip }

    /// タイムライン上（書き出した動画）での長さ
    public var duration: Double {
        kind == .gap ? max(0, gapDuration) : max(0, sourceEnd - sourceStart) / max(rate, 0.01)
    }
}

/// 映像トラックの編集内容
public struct EditSettings: Codable, Equatable, Sendable {
    /// クリップと空白の並び。空なら未編集（録画全体が 1 つのクリップ）。
    /// クリップは元の録画の時刻の順に並び、重ならない
    public var items: [TimelineItem] = []

    public static let minimumLength = 0.1
    public static let rates: [Double] = [0.5, 1, 1.5, 2, 4, 8, 16]
    /// 未編集のときの、録画全体を表すクリップの ID
    public static let wholeClipID = UUID(uuidString: "00000000-0000-0000-0000-00000000C11F")!

    public init() {}

    enum CodingKeys: String, CodingKey {
        case items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([TimelineItem].self, forKey: .items) ?? []
    }

    /// 並びを整える：短すぎるものを除き、隣り合う空白をまとめ、末尾の空白を落とす
    public mutating func normalize() {
        var result: [TimelineItem] = []
        for item in items where item.duration > 1e-4 {
            if item.kind == .gap, let last = result.last, last.kind == .gap {
                result[result.count - 1].gapDuration += item.gapDuration
            } else {
                result.append(item)
            }
        }
        while result.last?.kind == .gap { result.removeLast() }
        items = result
    }
}

/// 以前の形式（トリム、カット・早送りの区間、分割位置）。読み込みのときだけ使う
struct LegacyEdits: Decodable {
    struct Range: Decodable {
        var start: Double
        var end: Double
        var kind: String
        var rate: Double?
    }

    struct Trim: Decodable {
        var start: Double?
        var end: Double?
    }

    var ranges: [Range]?
    var splits: [Double]?

    /// 以前の形式を、クリップの並びにする。カットされていた区間は詰める（空白にしない）
    func items(trim: Trim?, duration: Double) -> [TimelineItem] {
        let start = min(max(0, trim?.start ?? 0), max(0, duration - 0.1))
        let end = min(duration, max(start + 0.1, trim?.end ?? duration))
        let sorted = (ranges ?? []).sorted { $0.start < $1.start }
        guard !sorted.isEmpty || !(splits ?? []).isEmpty || start > 1e-6 || end < duration - 1e-6 else { return [] }

        var pieces: [(a: Double, b: Double, rate: Double)] = []
        var cursor = start
        for range in sorted {
            let a = max(range.start, cursor), b = min(range.end, end)
            guard b > a else { continue }
            if a > cursor { pieces.append((cursor, a, 1)) }
            if range.kind == "speed" { pieces.append((a, b, min(max(range.rate ?? 4, 0.25), 32))) }
            cursor = b
        }
        if end > cursor { pieces.append((cursor, end, 1)) }

        var items: [TimelineItem] = []
        for piece in pieces {
            let cuts = (splits ?? []).filter { $0 > piece.a + 1e-6 && $0 < piece.b - 1e-6 }.sorted()
            var a = piece.a
            for cut in cuts + [piece.b] {
                items.append(.clip(sourceStart: a, sourceEnd: cut, rate: piece.rate))
                a = cut
            }
        }
        return items
    }
}

/// 並びの 1 つと、タイムライン上の開始・終了時刻
public struct TimelineEntry: Identifiable, Equatable, Sendable {
    public var item: TimelineItem
    public var start: Double
    public var end: Double

    public var id: UUID { item.id }
}

public extension ProjectManifest {
    /// 映像トラックの並び。未編集なら、録画全体のクリップ 1 つ
    var timeline: [TimelineItem] {
        edits.items.isEmpty
            ? [.clip(sourceStart: 0, sourceEnd: media.duration, id: EditSettings.wholeClipID)]
            : edits.items
    }

    /// 並びと、それぞれのタイムライン上の開始・終了時刻
    var timelineLayout: [TimelineEntry] {
        var t = 0.0
        return timeline.map { item in
            let start = t
            t += item.duration
            return TimelineEntry(item: item, start: start, end: t)
        }
    }

    /// タイムライン上の時刻にあるもの
    func timelineItem(at time: Double) -> TimelineEntry? {
        let layout = timelineLayout
        return layout.first { time >= $0.start && time < $0.end } ?? (time >= (layout.last?.end ?? 0) - 1e-6 ? nil : layout.first)
    }

    /// 元の録画の時刻と、編集後の時刻の対応
    var timeMap: TimeMap { TimeMap(items: timeline) }

    /// タイムライン上の時刻でクリップを分割する。空白や、端に近すぎる位置では何もしない（false）
    @discardableResult
    mutating func splitTimeline(at time: Double) -> Bool {
        var items = timeline
        guard let found = timelineItem(at: time), found.item.isClip,
              let index = items.firstIndex(where: { $0.id == found.item.id }) else { return false }
        let limit = EditSettings.minimumLength
        guard time - found.start >= limit, found.end - time >= limit else { return false }
        let source = found.item.sourceStart + (time - found.start) * found.item.rate
        var right = found.item
        right.id = UUID()
        right.sourceStart = source
        items[index].sourceEnd = source
        items.insert(right, at: index + 1)
        edits.items = items
        return true
    }

    /// 削除する。クリップは同じ長さの空白になる。空白は取り除かれ、後ろが前に詰まる。
    /// 最後のクリップは削除できない（false）
    @discardableResult
    mutating func deleteTimelineItem(_ id: UUID) -> Bool {
        var items = timeline
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        if items[index].isClip {
            guard items.filter(\.isClip).count > 1 else { return false }
            items[index] = .gap(items[index].duration)
        } else {
            items.remove(at: index)
        }
        edits.items = items
        edits.normalize()
        return true
    }

    /// クリップの再生速度を変える
    mutating func setTimelineRate(_ rate: Double, for id: UUID) {
        var items = timeline
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].isClip else { return }
        items[index].rate = min(max(rate, 0.25), 32)
        edits.items = items
    }
}

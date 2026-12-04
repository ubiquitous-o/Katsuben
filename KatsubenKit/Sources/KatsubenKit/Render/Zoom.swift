import CoreGraphics
import Foundation

public struct ZoomState: Equatable, Sendable {
    public var scale: Double
    public var center: CGPoint

    public static let identity = ZoomState(scale: 1, center: CGPoint(x: 0.5, y: 0.5))

    /// 映す範囲（録画対象に対する正規化座標・左上原点）。端からはみ出さないよう中心を寄せる
    public var cropRect: CGRect {
        let s = max(1, scale)
        let w = 1 / s
        let cx = min(max(center.x, w / 2), 1 - w / 2)
        let cy = min(max(center.y, w / 2), 1 - w / 2)
        return CGRect(x: cx - w / 2, y: cy - w / 2, width: w, height: w)
    }
}

/// ズーム区間の並びから、任意の時刻のズーム状態を求める
public struct ZoomTimeline: Sendable {
    public let segments: [ZoomSegment]
    public let transition: Double
    /// カーソルに追従する区間の、中心の軌道（segments と同じ並び）。追従しない区間は nil
    private let tracks: [FollowTrack?]

    /// mouse を渡すと、追従する区間（follow）は、映す範囲がカーソルの動きを追う。
    /// 渡さないとき、カーソルの記録が無いときは、どの区間も中心に固定する
    public init(segments: [ZoomSegment], transition: Double, mouse: [MouseSample] = []) {
        let sorted = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        let transition = max(0.05, transition)
        self.segments = sorted
        self.transition = transition
        tracks = sorted.map { segment in
            segment.follow && !mouse.isEmpty ? FollowTrack(segment: segment, transition: transition, mouse: mouse) : nil
        }
    }

    /// 区間 i の、時刻 t での中心
    private func center(_ i: Int, at t: Double) -> CGPoint {
        tracks[i]?.center(at: t) ?? CGPoint(x: segments[i].centerX, y: segments[i].centerY)
    }

    private static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    private static func mix(_ a: ZoomState, _ b: ZoomState, _ p: Double) -> ZoomState {
        ZoomState(
            scale: a.scale + (b.scale - a.scale) * p,
            center: CGPoint(x: a.center.x + (b.center.x - a.center.x) * p, y: a.center.y + (b.center.y - a.center.y) * p)
        )
    }

    public func state(at t: Double) -> ZoomState {
        guard let i = segments.lastIndex(where: { $0.start <= t }) else { return .identity }
        let s = segments[i]
        guard t <= s.end else { return .identity }
        let target = ZoomState(scale: s.scale, center: center(i, at: t))
        let d = min(transition, (s.end - s.start) / 2)
        guard d > 0 else { return target }
        // 前後の区間とつながっているときは、引かずにそのまま横へ移動する
        let previous = i > 0 && abs(segments[i - 1].end - s.start) < 0.03 ? segments[i - 1] : nil
        let hasNext = i + 1 < segments.count && abs(segments[i + 1].start - s.end) < 0.03
        if t < s.start + d {
            let from = previous.map { ZoomState(scale: $0.scale, center: center(i - 1, at: $0.end)) }
                ?? ZoomState(scale: 1, center: target.center)
            return Self.mix(from, target, Self.ease((t - s.start) / d))
        }
        if !hasNext, t > s.end - d {
            return Self.mix(ZoomState(scale: 1, center: target.center), target, Self.ease((s.end - t) / d))
        }
        return target
    }
}

/// カーソルに追従するズームの、中心の軌道。
/// 寄り終えたあと、カーソルが映している範囲の中央あたり（遊び）から出たときだけ、
/// 出たぶんだけ範囲を動かす。小さな動きでは動かさない。動きは前後の時刻でならして、なめらかにする
struct FollowTrack: Sendable {
    /// 軌道を作る時間の刻み（秒）
    static let step = 1.0 / 60
    /// 遊びの大きさ（映す範囲の半分に対する割合）。カーソルがこの内側にあるあいだは動かさない
    static let slack = 0.5
    /// 動きをならす時間（秒）
    static let smoothing = 0.15
    /// 軌道を作る長さの上限（秒）。これより先は動かさない。
    /// 受け取ったプロジェクトの値が壊れていても、軌道が際限なく大きくならないようにする
    static let maximumDuration = 2.0 * 60 * 60

    let start: Double
    let centers: [CGPoint]

    init(segment: ZoomSegment, transition: Double, mouse: [MouseSample]) {
        let half = 0.5 / max(1, segment.scale)
        let zone = half * Self.slack
        /// 中心の範囲。映す範囲が録画対象からはみ出さないところまで
        func bounded(_ v: Double) -> Double { min(max(v, half), 1 - half) }
        /// カーソルの位置。録画対象の外にあるときは、端にあるものとして扱う
        func cursor(_ t: Double) -> CGPoint? {
            mouse.position(at: t).map { CGPoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
        }
        /// いまの位置 from を、カーソル p が遊びに収まるところまで、最小限だけ動かす
        func pulled(_ from: Double, toward p: Double) -> Double {
            bounded(min(max(from, p - zone), p + zone))
        }

        // 寄り終える時刻
        let arrival = segment.start + min(transition, (segment.end - segment.start) / 2)
        // 寄る先。自動ズームは、きっかけの操作の位置。それ以外は、寄り終えるときのカーソルの位置
        var x = segment.centerX, y = segment.centerY
        if !segment.auto, let p = cursor(arrival) {
            x = p.x
            y = p.y
        }
        x = bounded(x)
        y = bounded(y)

        // 軌道を作る範囲。カーソルの記録が無いところでは動かないので、記録のある範囲だけ作る
        let lower = max(segment.start, (mouse.first?.t ?? segment.start) - 1)
        let upper = min(segment.end, (mouse.last?.t ?? segment.end) + 1)
        let span = upper - lower
        let length = span.isFinite && lower.isFinite ? min(max(span, 0), Self.maximumDuration) : 0
        start = lower.isFinite ? lower : 0
        let count = Int((length / Self.step).rounded(.up)) + 1
        var xs = [Double](repeating: x, count: count)
        var ys = [Double](repeating: y, count: count)
        for k in 0..<count {
            let t = start + Double(k) * Self.step
            // 寄っている途中は動かさない。寄り終えてから追う
            if t >= arrival, let p = cursor(t) {
                x = pulled(x, toward: p.x)
                y = pulled(y, toward: p.y)
            }
            xs[k] = x
            ys[k] = y
        }
        // 前から後ろへ、後ろから前へ、の 2 回ならす。遅れが出ず、カーソルが遊びを出る少し前から動き始める
        let alpha = 1 - exp(-Self.step / Self.smoothing)
        Self.smooth(&xs, alpha)
        Self.smooth(&ys, alpha)
        centers = zip(xs, ys).map { CGPoint(x: $0, y: $1) }
    }

    private static func smooth(_ values: inout [Double], _ alpha: Double) {
        guard values.count > 1 else { return }
        for k in 1..<values.count { values[k] = values[k - 1] + (values[k] - values[k - 1]) * alpha }
        for k in stride(from: values.count - 2, through: 0, by: -1) { values[k] = values[k + 1] + (values[k] - values[k + 1]) * alpha }
    }

    func center(at t: Double) -> CGPoint {
        let offset = (t - start) / Self.step
        guard offset.isFinite else { return centers[0] }
        let position = min(max(offset, 0), Double(centers.count - 1))
        let i = min(Int(position), centers.count - 1)
        let j = min(i + 1, centers.count - 1)
        let f = position - Double(i)
        return CGPoint(x: centers[i].x + (centers[j].x - centers[i].x) * f, y: centers[i].y + (centers[j].y - centers[i].y) * f)
    }
}

/// 自動ズーム。「ここを見てほしい」という操作を見つけて、そこへのズームを作る。
/// きっかけは 2 つ：クリック（押す少し前から寄る）と、カーソルを小さく回す・振る動き。
/// カーソルが止まっているだけでは、ズームしない。
/// 操作のあとは引いて全体を見せる。寄ったまま続けるのは、ほぼ同じ場所を続けて操作しているあいだだけ。
/// 次々に操作しているときは、全部には寄らない
public enum AutoZoom {
    /// ズームのきっかけになった操作 1 つ
    struct Trigger: Equatable {
        var start: Double
        var end: Double
        var x: Double
        var y: Double
    }

    public static func generate(events: RecordedEvents, duration: Double, params: AutoZoomParams, transition: Double) -> [ZoomSegment] {
        guard duration > 0 else { return [] }
        var triggers: [Trigger] = []
        if params.onClick {
            // 録画対象の外（別のウィンドウ上など）のクリックでは、ズームしない
            for click in events.clicks where click.t >= 0 && click.t <= duration && inside(click.x, click.y) {
                triggers.append(Trigger(start: click.t, end: click.t, x: click.x, y: click.y))
            }
        }
        if params.onWiggle {
            triggers += wiggles(events.mouse).filter { $0.start <= duration }
        }
        triggers.sort { $0.start < $1.start }

        let scale = max(1, params.scale)
        // 操作の少し前に寄り終わる。操作のあと hold 秒は寄ったままにして、それから引く
        let lead = max(0, transition) + 0.15
        let tail = max(0, params.hold) + max(0, transition)
        /// 引き始める前に、最低でも寄ったままにする秒数
        let minimumHold = 0.3
        /// 次に寄る前に、引いた全体を見せておく秒数
        let rest = 0.8
        var result: [ZoomSegment] = []
        // 直前のズームに入れた操作のうち、最後のものが終わった時刻
        var lastAction = 0.0
        for trigger in triggers {
            let start = max(0, trigger.start - lead)
            let end = min(duration, trigger.end + tail)
            guard end - start > 0.2 else { continue }
            let segment = ZoomSegment(start: start, end: end, scale: scale, centerX: trigger.x, centerY: trigger.y, auto: true)
            guard var last = result.last, start < last.end + rest else {
                // 前のズームを引き終えてから、間がある：新しく寄る
                result.append(segment)
                lastAction = trigger.end
                continue
            }
            // 「ほぼ同じ場所」は、いま映っている範囲の中央あたり（幅の 4 割）
            let view = ZoomState(scale: last.scale, center: CGPoint(x: last.centerX, y: last.centerY)).cropRect
            let margin = view.width * 0.3
            if start < last.end, view.insetBy(dx: margin, dy: margin).contains(CGPoint(x: trigger.x, y: trigger.y)) {
                // 寄っているあいだに、ほぼ同じ場所を続けて操作した：寄ったまま延ばす
                last.end = max(last.end, end)
                result[result.count - 1] = last
                lastAction = max(lastAction, trigger.end)
            } else if lastAction + minimumHold + max(0, transition) + rest <= start {
                // 別の場所、または引いたあと：前のズームを早めに引いて、全体を見せてから寄り直す
                last.end = min(last.end, start - rest)
                result[result.count - 1] = last
                result.append(segment)
                lastAction = trigger.end
            }
            // 引いて全体を見せる間もなく続けて操作しているときは、寄らない。
            // （つないで寄り続けると、ずっと寄ったままになって全体が見えない）
        }
        return result
    }

    private static func inside(_ x: Double, _ y: Double) -> Bool {
        x >= 0 && x <= 1 && y >= 0 && y <= 1
    }

    /// カーソルを小さな範囲で回す・振る動き（「ここ」と示す動き）を見つける。
    /// 1 秒ほどのあいだに、動いた範囲の差し渡しの何倍も動いていれば、それとみなす。
    /// まっすぐ動かしただけ、ゆっくり動かしただけ、止まっているときの小さな揺れは当てはまらない
    static func wiggles(_ samples: [MouseSample]) -> [Trigger] {
        /// 見る時間の幅（秒）
        let window = 1.0
        /// 動いた範囲の差し渡しの下限と、縦横の上限（録画対象に対する割合）
        let minSize = 0.02, maxSize = 0.22
        /// 差し渡しの何倍動いたら、回した・振ったとみなすか
        let turns = 3.0

        func distance(_ a: MouseSample, _ b: MouseSample) -> Double { hypot(b.x - a.x, b.y - a.y) }

        // 当てはまった範囲（サンプルの番号）。重なるものは 1 つにする
        var spans: [(first: Int, last: Int)] = []
        var j = 0
        var path = 0.0
        for i in samples.indices {
            if j < i {
                j = i
                path = 0
            }
            while j + 1 < samples.count, samples[j + 1].t - samples[i].t <= window {
                path += distance(samples[j], samples[j + 1])
                j += 1
            }
            if samples[j].t - samples[i].t >= window * 0.6 {
                var minX = samples[i].x, maxX = minX, minY = samples[i].y, maxY = minY
                for k in i...j {
                    minX = min(minX, samples[k].x); maxX = max(maxX, samples[k].x)
                    minY = min(minY, samples[k].y); maxY = max(maxY, samples[k].y)
                }
                let size = hypot(maxX - minX, maxY - minY)
                if size >= minSize, max(maxX - minX, maxY - minY) <= maxSize, path >= turns * size {
                    if let last = spans.last, i <= last.last {
                        spans[spans.count - 1].last = max(last.last, j)
                    } else {
                        spans.append((i, j))
                    }
                }
            }
            if i < j { path -= distance(samples[i], samples[i + 1]) }
        }

        return spans.compactMap { span in
            var minX = samples[span.first].x, maxX = minX, minY = samples[span.first].y, maxY = minY
            for k in span.first...span.last {
                minX = min(minX, samples[k].x); maxX = max(maxX, samples[k].x)
                minY = min(minY, samples[k].y); maxY = max(maxY, samples[k].y)
            }
            let x = (minX + maxX) / 2, y = (minY + maxY) / 2
            guard inside(x, y) else { return nil }
            return Trigger(start: samples[span.first].t, end: samples[span.last].t, x: x, y: y)
        }
    }
}

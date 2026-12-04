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

    public init(segments: [ZoomSegment], transition: Double) {
        self.segments = segments.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        self.transition = max(0.05, transition)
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
        let target = ZoomState(scale: s.scale, center: CGPoint(x: s.centerX, y: s.centerY))
        let d = min(transition, (s.end - s.start) / 2)
        guard d > 0 else { return target }
        // 前後の区間とつながっているときは、引かずにそのまま横へ移動する
        let previous = i > 0 && abs(segments[i - 1].end - s.start) < 0.03 ? segments[i - 1] : nil
        let hasNext = i + 1 < segments.count && abs(segments[i + 1].start - s.end) < 0.03
        if t < s.start + d {
            let from = previous.map { ZoomState(scale: $0.scale, center: CGPoint(x: $0.centerX, y: $0.centerY)) }
                ?? ZoomState(scale: 1, center: target.center)
            return Self.mix(from, target, Self.ease((t - s.start) / d))
        }
        if !hasNext, t > s.end - d {
            return Self.mix(ZoomState(scale: 1, center: target.center), target, Self.ease((s.end - t) / d))
        }
        return target
    }
}

/// カーソルがしばらく同じ場所にとどまった区間を見つけて、そこへのズームを作る
public enum AutoZoom {
    public static func generate(events: RecordedEvents, duration: Double, params: AutoZoomParams, transition: Double) -> [ZoomSegment] {
        let samples = events.mouse
        guard !samples.isEmpty, duration > 0 else { return [] }
        let limit = max(0.005, params.radius) * 2
        let minLength = max(params.dwell, transition * 1.5)

        var result: [ZoomSegment] = []
        var i = 0
        while i < samples.count {
            var minX = samples[i].x, maxX = samples[i].x
            var minY = samples[i].y, maxY = samples[i].y
            var sumX = 0.0, sumY = 0.0, weight = 0.0
            var j = i
            // i から始めて、範囲内に収まるあいだ伸ばす
            while j + 1 < samples.count {
                let n = samples[j + 1]
                let nMinX = min(minX, n.x), nMaxX = max(maxX, n.x)
                let nMinY = min(minY, n.y), nMaxY = max(maxY, n.y)
                if nMaxX - nMinX > limit || nMaxY - nMinY > limit { break }
                // サンプル j の位置に、次のサンプルまでとどまっていた
                let dt = n.t - samples[j].t
                sumX += samples[j].x * dt
                sumY += samples[j].y * dt
                weight += dt
                minX = nMinX; maxX = nMaxX; minY = nMinY; maxY = nMaxY
                j += 1
            }
            let start = samples[i].t
            let end = j + 1 < samples.count ? samples[j + 1].t : duration
            let tail = max(0, end - samples[j].t)
            sumX += samples[j].x * tail
            sumY += samples[j].y * tail
            weight += tail
            if end - start >= minLength, weight > 0 {
                let cx = sumX / weight
                let cy = sumY / weight
                // 録画対象の外（別のウィンドウ上など）にいるときはズームしない
                if cx >= 0, cx <= 1, cy >= 0, cy <= 1 {
                    result.append(ZoomSegment(start: max(0, start), end: min(duration, end), scale: params.scale, centerX: cx, centerY: cy, auto: true))
                }
            }
            i = j + 1
        }

        // すぐ次のズームが続くときは、いったん引かずにつなげる
        var merged: [ZoomSegment] = []
        for seg in result {
            if var last = merged.last, seg.start - last.end < max(1.0, transition * 2) {
                let near = abs(last.centerX - seg.centerX) < params.radius && abs(last.centerY - seg.centerY) < params.radius
                if near {
                    last.end = seg.end
                    merged[merged.count - 1] = last
                } else {
                    last.end = seg.start
                    merged[merged.count - 1] = last
                    merged.append(seg)
                }
            } else {
                merged.append(seg)
            }
        }
        return merged
    }
}

import CoreGraphics
import Foundation

/// 画面に出すキー表示 1 つ。続けて打った文字は 1 つにまとめる
public struct KeyBadge: Equatable, Sendable {
    public var parts: [Part]
    public var isTyping: Bool
    /// true なら、新しい部分が前の部分を置き換える（「左クリック」→「ダブルクリック」）。false なら後ろにつなぐ
    public var replaces = false
    /// 最後の部分より後まで続く操作（スクロール）の、終わりの時刻
    public var until: Double?

    public struct Part: Equatable, Sendable {
        public var t: Double
        public var text: String
    }

    public var start: Double { parts.first?.t ?? 0 }
    public var end: Double { max(parts.last?.t ?? 0, until ?? 0) }

    public func text(at t: Double) -> String {
        let shown = parts.filter { $0.t <= t }
        return replaces ? (shown.last?.text ?? "") : shown.map(\.text).joined()
    }

    /// キー入力とマウス操作（クリックの種類・スクロール・ピンチ）を、時刻の順にならべる
    public static func build(events: RecordedEvents, mode: KeyDisplayMode, mouse: Bool) -> [KeyBadge] {
        var badges = build(keys: events.keys, mode: mode)
        guard mouse else { return badges }
        var last: (click: ClickEvent, index: Int)?
        for click in events.clicks.sorted(by: { $0.t < $1.t }) {
            // ダブルクリックは、1 回目のクリックの表示を書き換える
            if (click.count ?? 1) >= 2, let previous = last, previous.click.button == click.button, click.t - previous.click.t < 0.8 {
                badges[previous.index].parts.append(Part(t: click.t, text: click.label))
                last = (click, previous.index)
            } else {
                badges.append(KeyBadge(parts: [Part(t: click.t, text: click.label)], isTyping: false, replaces: true))
                last = (click, badges.count - 1)
            }
        }
        for scroll in events.scrolls {
            badges.append(KeyBadge(parts: [Part(t: scroll.t, text: scroll.label)], isTyping: false, until: scroll.end))
        }
        return badges.sorted { $0.start < $1.start }
    }

    public static func build(keys: [KeyEvent], mode: KeyDisplayMode) -> [KeyBadge] {
        var badges: [KeyBadge] = []
        for key in keys.sorted(by: { $0.t < $1.t }) {
            if key.isShortcut {
                badges.append(KeyBadge(parts: [Part(t: key.t, text: key.display)], isTyping: false))
            } else if mode == .all {
                if var last = badges.last, last.isTyping, key.t - last.end < 1.0, last.parts.count < 28 {
                    last.parts.append(Part(t: key.t, text: key.key))
                    badges[badges.count - 1] = last
                } else {
                    badges.append(KeyBadge(parts: [Part(t: key.t, text: key.key)], isTyping: true))
                }
            }
        }
        return badges
    }
}

/// 1 フレームを描くのに必要な情報のスナップショット
public struct RenderState: Sendable {
    public var manifest: ProjectManifest
    public var events: RecordedEvents
    public var zoom: ZoomTimeline
    public var badges: [KeyBadge]
    /// 元の録画の時刻と、編集後の時刻の対応
    public var timeMap: TimeMap
    /// ワイプの背景に使う画像の場所。使わないなら nil
    public var backdropURL: URL?

    /// directory はプロジェクトのフォルダ。ワイプの背景画像を探すのに使う
    public init(manifest: ProjectManifest, events: RecordedEvents, directory: URL? = nil) {
        self.manifest = manifest
        self.events = events
        timeMap = manifest.timeMap
        backdropURL = directory.flatMap { manifest.cameraBackdropURL(in: $0) }
        zoom = ZoomTimeline(segments: manifest.zoom.segments, transition: manifest.zoom.transition)
        badges = KeyBadge.build(events: events, mode: manifest.keys.mode, mouse: manifest.keys.showsMouse)
    }
}

/// 合成スレッドと編集画面で共有する入れ物。編集のたびに中身を差し替える
public final class RenderStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: RenderState

    public init(_ state: RenderState) {
        value = state
    }

    public var state: RenderState {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }
}

/// キャンバス上の配置。Core Image の座標（左下原点・ピクセル）で持つ
public struct FrameLayout: Sendable {
    public let canvas: CGSize
    /// 画面映像を置く矩形
    public let frame: CGRect
    /// キャンバスの短辺。各種サイズの基準
    public let unit: CGFloat
    public let cornerRadius: CGFloat

    public init(canvas: CGSize, source: CGSize, settings: CanvasSettings) {
        self.canvas = canvas
        unit = min(canvas.width, canvas.height)
        let pad = unit * CGFloat(min(max(settings.padding, 0), 0.4))
        let area = CGRect(origin: .zero, size: canvas).insetBy(dx: pad, dy: pad)
        let sourceRatio = source.height > 0 ? source.width / source.height : 16.0 / 9.0
        var w = area.width
        var h = w / sourceRatio
        if h > area.height {
            h = area.height
            w = h * sourceRatio
        }
        frame = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h).integral
        cornerRadius = unit * CGFloat(max(0, settings.cornerRadius))
    }

    /// 録画対象の正規化座標（左上原点）→ キャンバス座標（左下原点）
    public func canvasPoint(_ p: CGPoint, crop: CGRect) -> CGPoint {
        let u = (p.x - crop.minX) / crop.width
        let v = (p.y - crop.minY) / crop.height
        return CGPoint(x: frame.minX + u * frame.width, y: frame.maxY - v * frame.height)
    }

    /// キャンバス上の割合位置（左上原点・0...1）→ 録画対象の正規化座標。映像の外なら nil
    public func sourcePoint(canvasFraction p: CGPoint, crop: CGRect) -> CGPoint? {
        let x = p.x * canvas.width
        let y = (1 - p.y) * canvas.height
        guard frame.contains(CGPoint(x: x, y: y)) else { return nil }
        let u = (x - frame.minX) / frame.width
        let v = (frame.maxY - y) / frame.height
        return CGPoint(x: crop.minX + u * crop.width, y: crop.minY + v * crop.height)
    }
}

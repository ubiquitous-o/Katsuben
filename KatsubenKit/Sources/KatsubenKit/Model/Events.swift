import Foundation

/// 録画中に記録した入力イベント。時刻は画面映像の先頭フレームからの秒数。
/// 座標は録画対象（ディスプレイ or ウィンドウ）に対する正規化座標で、左上が (0,0)。
public struct RecordedEvents: Codable, Equatable, Sendable {
    public var mouse: [MouseSample] = []
    public var clicks: [ClickEvent] = []
    public var keys: [KeyEvent] = []

    public init(mouse: [MouseSample] = [], clicks: [ClickEvent] = [], keys: [KeyEvent] = []) {
        self.mouse = mouse
        self.clicks = clicks
        self.keys = keys
    }

    /// 時刻 t のカーソル位置（サンプル間は線形補間）。サンプルが無ければ nil。
    public func cursorPosition(at t: Double) -> CGPoint? {
        guard !mouse.isEmpty else { return nil }
        var lo = 0
        var hi = mouse.count - 1
        if t <= mouse[lo].t { return CGPoint(x: mouse[lo].x, y: mouse[lo].y) }
        if t >= mouse[hi].t { return CGPoint(x: mouse[hi].x, y: mouse[hi].y) }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if mouse[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = mouse[lo]
        let b = mouse[hi]
        let span = b.t - a.t
        // 間が空いているときはカーソルが止まっていた、とみなす
        if span > 0.25 { return CGPoint(x: a.x, y: a.y) }
        let f = span > 0 ? (t - a.t) / span : 0
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}

public struct MouseSample: Codable, Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double
    public init(t: Double, x: Double, y: Double) {
        self.t = t
        self.x = x
        self.y = y
    }
}

public struct ClickEvent: Codable, Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double
    /// 0 = 左, 1 = 右, 2 = その他
    public var button: Int
    public init(t: Double, x: Double, y: Double, button: Int) {
        self.t = t
        self.x = x
        self.y = y
        self.button = button
    }
}

public struct KeyEvent: Codable, Equatable, Sendable {
    public var t: Double
    /// 表示用のキー名（"A", "↩", "F5" など）
    public var key: String
    /// 修飾キーの記号（"⌃", "⌥", "⇧", "⌘" の順）
    public var modifiers: [String]
    /// 文字キー以外（Return, Esc, 矢印, F キーなど）
    public var special: Bool

    public init(t: Double, key: String, modifiers: [String], special: Bool) {
        self.t = t
        self.key = key
        self.modifiers = modifiers
        self.special = special
    }

    /// ⌘ / ⌃ / ⌥ を含む、または特殊キー
    public var isShortcut: Bool {
        special || modifiers.contains("⌘") || modifiers.contains("⌃") || modifiers.contains("⌥")
    }

    public var display: String { modifiers.joined() + key }
}

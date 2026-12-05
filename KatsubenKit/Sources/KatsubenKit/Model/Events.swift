import Foundation

/// 録画中に記録した入力イベント。時刻は画面映像の先頭フレームからの秒数。
/// 座標は録画対象（ディスプレイ or ウィンドウ）に対する正規化座標で、左上が (0,0)。
public struct RecordedEvents: Codable, Equatable, Sendable {
    public var mouse: [MouseSample] = []
    public var clicks: [ClickEvent] = []
    public var keys: [KeyEvent] = []
    /// スクロールとピンチ
    public var scrolls: [ScrollEvent] = []

    public init(mouse: [MouseSample] = [], clicks: [ClickEvent] = [], keys: [KeyEvent] = [], scrolls: [ScrollEvent] = []) {
        self.mouse = mouse
        self.clicks = clicks
        self.keys = keys
        self.scrolls = scrolls
    }

    enum CodingKeys: String, CodingKey {
        case mouse, clicks, keys, scrolls
    }

    /// 項目が増えても、以前の録画を読めるようにする
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mouse = try c.decodeIfPresent([MouseSample].self, forKey: .mouse) ?? []
        clicks = try c.decodeIfPresent([ClickEvent].self, forKey: .clicks) ?? []
        keys = try c.decodeIfPresent([KeyEvent].self, forKey: .keys) ?? []
        scrolls = try c.decodeIfPresent([ScrollEvent].self, forKey: .scrolls) ?? []
    }

    /// 時刻 t のカーソル位置（サンプル間は線形補間）。サンプルが無ければ nil。
    public func cursorPosition(at t: Double) -> CGPoint? {
        mouse.position(at: t)
    }

    /// 記録が 1 つも無いか
    public var isEmpty: Bool {
        mouse.isEmpty && clicks.isEmpty && keys.isEmpty && scrolls.isEmpty
    }
}

extension Array where Element == MouseSample {
    /// 時刻 t のカーソル位置（サンプル間は線形補間）。サンプルが無ければ nil。時刻順に並んでいること
    public func position(at t: Double) -> CGPoint? {
        guard !isEmpty else { return nil }
        var lo = 0
        var hi = count - 1
        if t <= self[lo].t { return CGPoint(x: self[lo].x, y: self[lo].y) }
        if t >= self[hi].t { return CGPoint(x: self[hi].x, y: self[hi].y) }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if self[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = self[lo]
        let b = self[hi]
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
    /// 0 = 左, 1 = 右, 2 = 中（ホイール）, 3 以上 = そのほかのボタン
    public var button: Int
    /// 続けて押した回数（2 = ダブルクリック）。以前の録画には無い
    public var count: Int?
    /// 押していた修飾キーの記号（"⌃", "⌥", "⇧", "⌘" の順）。以前の録画には無い
    public var modifiers: [String]?

    public init(t: Double, x: Double, y: Double, button: Int, count: Int? = nil, modifiers: [String]? = nil) {
        self.t = t
        self.x = x
        self.y = y
        self.button = button
        self.count = count
        self.modifiers = modifiers
    }

    /// 画面に出す名前（「右クリック」「⌘ 左クリック」など）
    public var label: String {
        let name: String
        switch button {
        case 0: name = (count ?? 1) >= 2 ? L("ダブルクリック", "Double Click") : L("左クリック", "Left Click")
        case 1: name = L("右クリック", "Right Click")
        case 2: name = L("中クリック", "Middle Click")
        default: name = L("ボタン \(button + 1)", "Button \(button + 1)")
        }
        return mouseLabel(name, modifiers: modifiers ?? [])
    }
}

/// スクロール（ホイール・トラックパッド）またはピンチ。続けて動かしたものは 1 つにまとめてある
public struct ScrollEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case scroll, pinch
    }

    /// 始めた時刻
    public var t: Double
    /// 最後に動かした時刻
    public var end: Double
    public var x: Double
    public var y: Double
    /// 動かした量の合計。スクロールでは dy が正なら上、dx が正なら左。ピンチでは dy が正なら拡大
    public var dx: Double
    public var dy: Double
    public var modifiers: [String]
    public var kind: Kind

    public init(t: Double, end: Double, x: Double, y: Double, dx: Double, dy: Double, modifiers: [String] = [], kind: Kind = .scroll) {
        self.t = t
        self.end = end
        self.x = x
        self.y = y
        self.dx = dx
        self.dy = dy
        self.modifiers = modifiers
        self.kind = kind
    }

    /// 向き。0 = 上（拡大）, 1 = 下（縮小）, 2 = 左, 3 = 右
    public static func direction(dx: Double, dy: Double) -> Int {
        abs(dy) >= abs(dx) ? (dy >= 0 ? 0 : 1) : (dx >= 0 ? 2 : 3)
    }

    /// 画面に出す名前（「スクロール ↓」「⌘ スクロール ↑」「ピンチ（拡大）」など）
    public var label: String {
        let direction = Self.direction(dx: dx, dy: dy)
        let name: String
        switch kind {
        case .pinch:
            name = direction == 0 ? L("ピンチ（拡大）", "Pinch (Zoom In)") : L("ピンチ（縮小）", "Pinch (Zoom Out)")
        case .scroll:
            name = L("スクロール", "Scroll") + " " + ["↑", "↓", "←", "→"][direction]
        }
        return mouseLabel(name, modifiers: modifiers)
    }
}

private func mouseLabel(_ name: String, modifiers: [String]) -> String {
    modifiers.isEmpty ? name : modifiers.joined() + " " + name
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

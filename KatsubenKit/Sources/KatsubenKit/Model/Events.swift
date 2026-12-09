import Foundation

/// 録画中に記録した入力イベント。時刻は画面映像の先頭フレームからの秒数。
/// 座標は録画対象（ディスプレイ or ウィンドウ）に対する正規化座標で、左上が (0,0)。
public struct RecordedEvents: Codable, Equatable, Sendable {
    public var mouse: [MouseSample] = []
    public var clicks: [ClickEvent] = []
    public var keys: [KeyEvent] = []
    /// スクロールとピンチ
    public var scrolls: [ScrollEvent] = []
    /// ゲームコントローラーの状態。変わったときだけ記録してある（次の記録まで、同じ状態が続く）。時刻順
    public var gamepad: [GamepadSample] = []

    public init(mouse: [MouseSample] = [], clicks: [ClickEvent] = [], keys: [KeyEvent] = [], scrolls: [ScrollEvent] = [], gamepad: [GamepadSample] = []) {
        self.mouse = mouse
        self.clicks = clicks
        self.keys = keys
        self.scrolls = scrolls
        self.gamepad = gamepad
    }

    enum CodingKeys: String, CodingKey {
        case mouse, clicks, keys, scrolls, gamepad
    }

    /// 項目が増えても、以前の録画を読めるようにする
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mouse = try c.decodeIfPresent([MouseSample].self, forKey: .mouse) ?? []
        clicks = try c.decodeIfPresent([ClickEvent].self, forKey: .clicks) ?? []
        keys = try c.decodeIfPresent([KeyEvent].self, forKey: .keys) ?? []
        scrolls = try c.decodeIfPresent([ScrollEvent].self, forKey: .scrolls) ?? []
        // 時刻順でないと、ある時刻の状態を探せない。手で書き換えたファイルに備えて、並べ直す
        gamepad = (try c.decodeIfPresent([GamepadSample].self, forKey: .gamepad) ?? []).filter(\.t.isFinite).sorted { $0.t < $1.t }
    }

    /// 時刻 t のカーソル位置（サンプル間は線形補間）。サンプルが無ければ nil。
    public func cursorPosition(at t: Double) -> CGPoint? {
        mouse.position(at: t)
    }

    /// 記録が 1 つも無いか
    public var isEmpty: Bool {
        mouse.isEmpty && clicks.isEmpty && keys.isEmpty && scrolls.isEmpty && gamepad.isEmpty
    }

    /// ゲームコントローラーを操作した記録があるか（つないだだけで、何も押していない録画は含めない）
    public var hasGamepadInput: Bool { gamepad.contains { !$0.isNeutral } }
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

/// ゲームコントローラーのボタン。押しているものを、ビットの組で持つ。
/// 名前は、ボタンの並びでの位置（下・右・左・上）で付ける。刻印（A / × など）は機種で違う
public struct GamepadButtons: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// 右手側の 4 つのボタン。下（Xbox の A、PlayStation の ×）、右、左、上
    public static let south = GamepadButtons(rawValue: 1 << 0)
    public static let east = GamepadButtons(rawValue: 1 << 1)
    public static let west = GamepadButtons(rawValue: 1 << 2)
    public static let north = GamepadButtons(rawValue: 1 << 3)
    /// 上側の左右のボタン（L1 / R1、LB / RB）
    public static let leftShoulder = GamepadButtons(rawValue: 1 << 4)
    public static let rightShoulder = GamepadButtons(rawValue: 1 << 5)
    /// スティックの押し込み（L3 / R3）
    public static let leftStick = GamepadButtons(rawValue: 1 << 6)
    public static let rightStick = GamepadButtons(rawValue: 1 << 7)
    /// 十字キー
    public static let up = GamepadButtons(rawValue: 1 << 8)
    public static let down = GamepadButtons(rawValue: 1 << 9)
    public static let left = GamepadButtons(rawValue: 1 << 10)
    public static let right = GamepadButtons(rawValue: 1 << 11)
    /// 中央の右のボタン（メニュー、OPTIONS、＋）と、左のボタン（表示、シェア、−）
    public static let menu = GamepadButtons(rawValue: 1 << 12)
    public static let options = GamepadButtons(rawValue: 1 << 13)
    /// 中央のボタン（ホーム、PS、Xbox）。届けば記録するが、図には出さない
    public static let home = GamepadButtons(rawValue: 1 << 14)

    /// 図に出すもの全部。新しい順ではなく、ビットの順
    public static let all: [GamepadButtons] = (0...14).map { GamepadButtons(rawValue: 1 << $0) }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(Int.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// ある時刻からの、ゲームコントローラーの状態
public struct GamepadSample: Codable, Equatable, Sendable {
    public var t: Double
    public var buttons: GamepadButtons
    /// 左右のスティックの傾き（-1...1）。x は右が正、y は上が正
    public var lx: Double
    public var ly: Double
    public var rx: Double
    public var ry: Double
    /// 左右のトリガー（L2 / R2、LT / RT）の押し込み（0...1）
    public var lt: Double
    public var rt: Double

    public init(t: Double, buttons: GamepadButtons = [], lx: Double = 0, ly: Double = 0, rx: Double = 0, ry: Double = 0, lt: Double = 0, rt: Double = 0) {
        self.t = t
        self.buttons = buttons
        self.lx = lx
        self.ly = ly
        self.rx = rx
        self.ry = ry
        self.lt = lt
        self.rt = rt
    }

    enum CodingKeys: String, CodingKey {
        case t, buttons, lx, ly, rx, ry, lt, rt
    }

    /// 無い項目は 0（倒していない・押していない）。値は範囲に収める
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys, _ range: ClosedRange<Double>) throws -> Double {
            guard let value = try c.decodeIfPresent(Double.self, forKey: key), value.isFinite else { return 0 }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        t = try c.decode(Double.self, forKey: .t)
        buttons = try c.decodeIfPresent(GamepadButtons.self, forKey: .buttons) ?? []
        lx = try number(.lx, -1...1)
        ly = try number(.ly, -1...1)
        rx = try number(.rx, -1...1)
        ry = try number(.ry, -1...1)
        lt = try number(.lt, 0...1)
        rt = try number(.rt, 0...1)
    }

    /// 0 の値は書かない（ほとんどの時刻で、スティックもトリガーも動いていない）
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(t, forKey: .t)
        if !buttons.isEmpty { try c.encode(buttons, forKey: .buttons) }
        for (key, value) in [(CodingKeys.lx, lx), (.ly, ly), (.rx, rx), (.ry, ry), (.lt, lt), (.rt, rt)] where value != 0 {
            try c.encode(value, forKey: key)
        }
    }

    /// 何も押しておらず、スティックもトリガーも動かしていない
    public var isNeutral: Bool {
        buttons.isEmpty && lx == 0 && ly == 0 && rx == 0 && ry == 0 && lt == 0 && rt == 0
    }

    /// 時刻のほかが同じか
    public func hasSameState(as other: GamepadSample) -> Bool {
        var a = self
        a.t = other.t
        return a == other
    }
}

extension Array where Element == GamepadSample {
    /// 時刻 t の状態の番号（t 以前で、いちばん新しい記録）。それより前なら nil。時刻順に並んでいること
    public func index(at t: Double) -> Int? {
        guard let first, first.t <= t else { return nil }
        var lo = 0
        var hi = count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if self[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
}

import AppKit
import CoreGraphics
import Foundation

public enum KeyRecordMode: String, CaseIterable, Sendable {
    case none, shortcuts, all

    public var label: String {
        switch self {
        case .none: L("記録しない", "Off")
        case .shortcuts: L("ショートカットのみ", "Shortcuts Only")
        case .all: L("すべてのキー", "All Keys")
        }
    }
}

private func katsubenEventTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        Unmanaged<EventRecorder>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}

/// マウス・キーボードのイベントを記録する。メインスレッドから使う。
/// 時刻は起動からの秒数（映像フレームの PTS と同じホスト時計）で貯め、最後に相対化する。
final class EventRecorder {
    var keyMode: KeyRecordMode = .all
    /// 録画対象の画面上の位置（グローバル座標・左上原点・ポイント）
    var contentRect: CGRect = .zero

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var fallbackMonitor: Any?
    private var magnifyMonitor: Any?

    private var mouse: [MouseSample] = []
    private var clicks: [ClickEvent] = []
    private var keys: [KeyEvent] = []
    private var scrolls: [ScrollEvent] = []
    private var lastMoveTime: Double = 0

    /// 入力監視の権限があり、キーも取れる状態か
    private(set) var hasFullAccess = false

    func start() {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        if let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: katsubenEventTapCallback, userInfo: refcon
        ) {
            self.tap = tap
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            hasFullAccess = true
        } else {
            // 入力監視の権限が無い: マウスだけ記録する
            hasFullAccess = false
            fallbackMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
                .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
            ]) { [weak self] event in
                self?.handleFallback(event)
            }
        }
        // ピンチ（トラックパッドの拡大・縮小）はイベントタップでは取れないので、別に見張る
        magnifyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .magnify) { [weak self] event in
            self?.handleFallback(event)
        }
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        tap = nil
        runLoopSource = nil
        if let fallbackMonitor { NSEvent.removeMonitor(fallbackMonitor) }
        fallbackMonitor = nil
        if let magnifyMonitor { NSEvent.removeMonitor(magnifyMonitor) }
        magnifyMonitor = nil
    }

    /// origin（先頭フレームのホスト時刻・秒）からの相対時刻に直して返す
    func finalize(origin: Double, duration: Double) -> RecordedEvents {
        func inRange(_ t: Double) -> Bool { t >= 0 && t <= duration }
        var out = RecordedEvents()
        out.mouse = mouse.map { MouseSample(t: $0.t - origin, x: $0.x, y: $0.y) }.filter { inRange($0.t) }
        // 録画開始より前の最後の位置を t=0 として残す（開始時点のカーソル位置がわかるように）
        if let before = mouse.last(where: { $0.t - origin < 0 }) {
            out.mouse.insert(MouseSample(t: 0, x: before.x, y: before.y), at: 0)
        }
        out.clicks = clicks.map { click in
            var click = click
            click.t -= origin
            return click
        }.filter { inRange($0.t) }
        out.scrolls = scrolls.map { scroll in
            var scroll = scroll
            scroll.t -= origin
            scroll.end = min(scroll.end - origin, duration)
            return scroll
        }.filter { inRange($0.t) }
        out.keys = keys.map { KeyEvent(t: $0.t - origin, key: $0.key, modifiers: $0.modifiers, special: $0.special) }.filter { inRange($0.t) }
        return out
    }

    // MARK: - イベント処理

    private func normalized(_ p: CGPoint) -> CGPoint? {
        guard contentRect.width > 0, contentRect.height > 0 else { return nil }
        return CGPoint(x: (p.x - contentRect.minX) / contentRect.width, y: (p.y - contentRect.minY) / contentRect.height)
    }

    private func recordMove(at p: CGPoint, time: Double) {
        guard time - lastMoveTime >= 1.0 / 90.0, let n = normalized(p) else { return }
        lastMoveTime = time
        mouse.append(MouseSample(t: time, x: n.x, y: n.y))
    }

    private func recordClick(at p: CGPoint, time: Double, button: Int, count: Int, modifiers: [String]) {
        guard let n = normalized(p) else { return }
        mouse.append(MouseSample(t: time, x: n.x, y: n.y))
        lastMoveTime = time
        guard n.x >= 0, n.x <= 1, n.y >= 0, n.y <= 1 else { return }
        clicks.append(ClickEvent(t: time, x: n.x, y: n.y, button: button, count: max(1, count), modifiers: modifiers))
    }

    /// スクロール・ピンチ。続けて動かしているあいだは 1 つにまとめる。向きや修飾キーが変わったら、別のものにする
    private func recordScroll(at p: CGPoint, time: Double, dx: Double, dy: Double, modifiers: [String], kind: ScrollEvent.Kind) {
        guard dx != 0 || dy != 0, let n = normalized(p), n.x >= 0, n.x <= 1, n.y >= 0, n.y <= 1 else { return }
        if var last = scrolls.last, last.kind == kind, time - last.end < 0.4, last.modifiers == modifiers,
           ScrollEvent.direction(dx: last.dx, dy: last.dy) == ScrollEvent.direction(dx: dx, dy: dy) {
            last.end = time
            last.dx += dx
            last.dy += dy
            scrolls[scrolls.count - 1] = last
        } else {
            scrolls.append(ScrollEvent(t: time, end: time, x: n.x, y: n.y, dx: dx, dy: dy, modifiers: modifiers, kind: kind))
        }
    }

    private static func modifiers(_ flags: CGEventFlags) -> [String] {
        var modifiers: [String] = []
        if flags.contains(.maskControl) { modifiers.append("⌃") }
        if flags.contains(.maskAlternate) { modifiers.append("⌥") }
        if flags.contains(.maskShift) { modifiers.append("⇧") }
        if flags.contains(.maskCommand) { modifiers.append("⌘") }
        return modifiers
    }

    private static func modifiers(_ flags: NSEvent.ModifierFlags) -> [String] {
        var modifiers: [String] = []
        if flags.contains(.control) { modifiers.append("⌃") }
        if flags.contains(.option) { modifiers.append("⌥") }
        if flags.contains(.shift) { modifiers.append("⇧") }
        if flags.contains(.command) { modifiers.append("⌘") }
        return modifiers
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let time = Double(event.timestamp) / 1_000_000_000
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            recordMove(at: event.location, time: time)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let button = type == .leftMouseDown ? 0 : (type == .rightMouseDown ? 1 : max(2, Int(event.getIntegerValueField(.mouseEventButtonNumber))))
            let count = Int(event.getIntegerValueField(.mouseEventClickState))
            recordClick(at: event.location, time: time, button: button, count: count, modifiers: Self.modifiers(event.flags))
        case .scrollWheel:
            // トラックパッドや高精度のホイールはポイント単位、ふつうのホイールは行単位で届く
            var dy = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
            var dx = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
            if dx == 0, dy == 0 {
                dy = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)) * 10
                dx = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) * 10
            }
            recordScroll(at: event.location, time: time, dx: dx, dy: dy, modifiers: Self.modifiers(event.flags), kind: .scroll)
        case .keyDown:
            recordKey(event, time: time)
        default:
            break
        }
    }

    private func handleFallback(_ event: NSEvent) {
        // NSEvent.mouseLocation は左下原点。主ディスプレイの高さで上下を反転する
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let loc = NSEvent.mouseLocation
        let p = CGPoint(x: loc.x, y: primaryHeight - loc.y)
        let time = event.timestamp
        let modifiers = Self.modifiers(event.modifierFlags)
        switch event.type {
        case .leftMouseDown: recordClick(at: p, time: time, button: 0, count: event.clickCount, modifiers: modifiers)
        case .rightMouseDown: recordClick(at: p, time: time, button: 1, count: event.clickCount, modifiers: modifiers)
        case .otherMouseDown: recordClick(at: p, time: time, button: max(2, event.buttonNumber), count: event.clickCount, modifiers: modifiers)
        case .scrollWheel: recordScroll(at: p, time: time, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, modifiers: modifiers, kind: .scroll)
        case .magnify: recordScroll(at: p, time: time, dx: 0, dy: event.magnification, modifiers: modifiers, kind: .pinch)
        default: recordMove(at: p, time: time)
        }
    }

    private func recordKey(_ event: CGEvent, time: Double) {
        guard keyMode != .none else { return }
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return }
        guard let (label, special) = Self.keyLabel(for: event) else { return }
        let modifiers = Self.modifiers(event.flags)
        let key = KeyEvent(t: time, key: label, modifiers: modifiers, special: special)
        if keyMode == .shortcuts, !key.isShortcut { return }
        keys.append(key)
    }

    private static let specialKeys: [Int64: String] = [
        36: "↩", 76: "↩", 48: "⇥", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 117: "⌦",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// 表示用のキー名と、特殊キーかどうか
    static func keyLabel(for event: CGEvent) -> (String, Bool)? {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if let s = specialKeys[code] { return (s, true) }
        if code == 49 { return ("␣", false) }
        if code == 51 { return ("⌫", false) }
        // 修飾キーの影響（⌥A → å など）を外した素の文字を得る
        guard let plain = event.copy() else { return nil }
        plain.flags = []
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        plain.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
        guard length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length).uppercased()
        guard let scalar = s.unicodeScalars.first, scalar.value >= 0x20, scalar.value != 0x7F else { return nil }
        return (s, false)
    }
}

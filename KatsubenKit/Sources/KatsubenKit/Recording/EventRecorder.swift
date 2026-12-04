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

    private var mouse: [MouseSample] = []
    private var clicks: [ClickEvent] = []
    private var keys: [KeyEvent] = []
    private var lastMoveTime: Double = 0

    /// 入力監視の権限があり、キーも取れる状態か
    private(set) var hasFullAccess = false

    func start() {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown,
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
                .leftMouseDown, .rightMouseDown, .otherMouseDown,
            ]) { [weak self] event in
                self?.handleFallback(event)
            }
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
        out.clicks = clicks.map { ClickEvent(t: $0.t - origin, x: $0.x, y: $0.y, button: $0.button) }.filter { inRange($0.t) }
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

    private func recordClick(at p: CGPoint, time: Double, button: Int) {
        guard let n = normalized(p) else { return }
        mouse.append(MouseSample(t: time, x: n.x, y: n.y))
        lastMoveTime = time
        guard n.x >= 0, n.x <= 1, n.y >= 0, n.y <= 1 else { return }
        clicks.append(ClickEvent(t: time, x: n.x, y: n.y, button: button))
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
        case .leftMouseDown:
            recordClick(at: event.location, time: time, button: 0)
        case .rightMouseDown:
            recordClick(at: event.location, time: time, button: 1)
        case .otherMouseDown:
            recordClick(at: event.location, time: time, button: 2)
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
        switch event.type {
        case .leftMouseDown: recordClick(at: p, time: time, button: 0)
        case .rightMouseDown: recordClick(at: p, time: time, button: 1)
        case .otherMouseDown: recordClick(at: p, time: time, button: 2)
        default: recordMove(at: p, time: time)
        }
    }

    private func recordKey(_ event: CGEvent, time: Double) {
        guard keyMode != .none else { return }
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return }
        guard let (label, special) = Self.keyLabel(for: event) else { return }
        var modifiers: [String] = []
        let flags = event.flags
        if flags.contains(.maskControl) { modifiers.append("⌃") }
        if flags.contains(.maskAlternate) { modifiers.append("⌥") }
        if flags.contains(.maskShift) { modifiers.append("⇧") }
        if flags.contains(.maskCommand) { modifiers.append("⌘") }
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

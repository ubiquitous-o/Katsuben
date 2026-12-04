import AppKit
import AVFoundation
import CoreGraphics
import ScreenCaptureKit

/// 録画対象（ディスプレイ全体 or 1 つのウィンドウ）
public enum CaptureSource: Identifiable, Hashable {
    case display(SCDisplay)
    case window(SCWindow)

    public var id: String {
        switch self {
        case .display(let d): "display-\(d.displayID)"
        case .window(let w): "window-\(w.windowID)"
        }
    }

    public var title: String {
        switch self {
        case .display(let d):
            let name = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == d.displayID }?.localizedName
            return name ?? L("ディスプレイ \(d.displayID)", "Display \(d.displayID)")
        case .window(let w):
            let app = w.owningApplication?.applicationName ?? ""
            let title = w.title ?? ""
            if title.isEmpty { return app }
            return app.isEmpty ? title : "\(app) — \(title)"
        }
    }

    public var isDisplay: Bool {
        if case .display = self { return true }
        return false
    }

    /// 画面上の位置（グローバル座標・左上原点・ポイント）
    public var currentRect: CGRect {
        switch self {
        case .display(let d):
            return CGDisplayBounds(d.displayID)
        case .window(let w):
            let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], w.windowID) as? [[String: Any]]
            if let bounds = info?.first?[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: bounds) {
                return rect
            }
            return w.frame
        }
    }
}

public struct CaptureDevice: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
}

public struct CaptureSourceList {
    public var displays: [CaptureSource] = []
    public var windows: [CaptureSource] = []
    fileprivate var content: SCShareableContent?

    public init() {}

    /// 権限が無いとここで例外になる
    public static func load() async throws -> CaptureSourceList {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        var list = CaptureSourceList()
        list.content = content
        list.displays = content.displays.map { .display($0) }
        let ownBundle = Bundle.main.bundleIdentifier
        list.windows = content.windows.filter { w in
            guard w.windowLayer == 0, w.frame.width >= 160, w.frame.height >= 120 else { return false }
            guard let app = w.owningApplication, !app.applicationName.isEmpty else { return false }
            if let ownBundle, app.bundleIdentifier == ownBundle { return false }
            return true
        }.map { .window($0) }
        return list
    }

    /// 録画用のフィルタ。ディスプレイ録画では自分のアプリのウィンドウを映さない
    public func filter(for source: CaptureSource) -> SCContentFilter {
        switch source {
        case .display(let d):
            let own = content?.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier } ?? []
            return SCContentFilter(display: d, excludingApplications: own, exceptingWindows: [])
        case .window(let w):
            return SCContentFilter(desktopIndependentWindow: w)
        }
    }

    public func thumbnail(for source: CaptureSource, maxWidth: CGFloat = 480) async -> CGImage? {
        let filter = filter(for: source)
        let rect = filter.contentRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let config = SCStreamConfiguration()
        let scale = min(1, maxWidth / rect.width) * CGFloat(max(1, filter.pointPixelScale))
        config.width = max(2, Int(rect.width * scale))
        config.height = max(2, Int(rect.height * scale))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

public enum CaptureDevices {
    public static func microphones() -> [CaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    public static func cameras() -> [CaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified)
            .devices.map { CaptureDevice(id: $0.uniqueID, name: $0.localizedName) }
    }
}

public enum Permissions {
    public static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }
    @discardableResult public static func requestScreenRecording() -> Bool { CGRequestScreenCaptureAccess() }

    public static var inputMonitoring: Bool { CGPreflightListenEventAccess() }
    @discardableResult public static func requestInputMonitoring() -> Bool { CGRequestListenEventAccess() }

    public static func mediaGranted(_ type: AVMediaType) -> Bool {
        AVCaptureDevice.authorizationStatus(for: type) == .authorized
    }

    public static func requestMedia(_ type: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
        default: return false
        }
    }

    public enum Pane: String {
        case screen = "Privacy_ScreenCapture"
        case input = "Privacy_ListenEvent"
        case camera = "Privacy_Camera"
        case microphone = "Privacy_Microphone"
    }

    public static func openSettings(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}

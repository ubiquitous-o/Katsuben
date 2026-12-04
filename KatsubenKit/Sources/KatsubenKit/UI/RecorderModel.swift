import AppKit
import AVFoundation
import SwiftUI

/// 録画前の設定と、録画の開始・停止
@MainActor
final class RecorderModel: ObservableObject {
    enum SourceTab: CaseIterable {
        case display, window

        var label: String { self == .display ? L("ディスプレイ", "Display") : L("ウィンドウ", "Window") }
    }

    @Published var tab: SourceTab = .display {
        didSet { if tab != oldValue { selectDefaultIfNeeded() } }
    }
    @Published var list = CaptureSourceList()
    @Published var thumbnails: [String: CGImage] = [:]
    @Published var selectedID: String?
    @Published var microphones: [CaptureDevice] = []
    @Published var cameras: [CaptureDevice] = []
    /// 空文字 = 使わない
    @Published var micID: String = UserDefaults.standard.string(forKey: "micID") ?? "" {
        didSet { UserDefaults.standard.set(micID, forKey: "micID") }
    }
    @Published var cameraID: String = UserDefaults.standard.string(forKey: "cameraID") ?? "" {
        didSet {
            UserDefaults.standard.set(cameraID, forKey: "cameraID")
            if cameraID != oldValue { applyCamera() }
        }
    }
    @Published var systemAudio = true
    @Published var showsCursor = true
    /// 既定は「すべてのキー」。選んだものは次の起動でも使う
    @Published var keyMode: KeyRecordMode = UserDefaults.standard.string(forKey: "keyMode").flatMap(KeyRecordMode.init(rawValue:)) ?? .all {
        didSet { UserDefaults.standard.set(keyMode.rawValue, forKey: "keyMode") }
    }
    @Published var fps = 60
    @Published var screenGranted = Permissions.screenRecording
    @Published var inputGranted = Permissions.inputMonitoring
    @Published var loadError: String?
    @Published var isLoading = false
    @Published var countdown: Int?
    @Published var isBusy = false
    @Published var errorMessage: String?

    let camera = CameraRecorder()
    let session: RecordingSession
    var onFinished: ((URL) -> Void)?

    private var hud: RecordingHUD?
    private var hiddenWindows: [NSWindow] = []
    private var thumbnailTask: Task<Void, Never>?

    init() {
        session = RecordingSession(camera: camera)
    }

    var sources: [CaptureSource] { tab == .display ? list.displays : list.windows }
    var selected: CaptureSource? { (list.displays + list.windows).first { $0.id == selectedID } }

    private func selectDefaultIfNeeded() {
        if !sources.contains(where: { $0.id == selectedID }) {
            selectedID = sources.first?.id
        }
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        inputGranted = Permissions.inputMonitoring
        microphones = CaptureDevices.microphones()
        cameras = CaptureDevices.cameras()
        if !micID.isEmpty, !microphones.contains(where: { $0.id == micID }) { micID = "" }
        if !cameraID.isEmpty, !cameras.contains(where: { $0.id == cameraID }) { cameraID = "" }
        // 許可が無いまま ScreenCaptureKit を呼ぶと、そのたびに macOS が許可のポップアップを出す。
        // アプリが前面に戻るたびにここへ来るので、先に確かめて呼ばないようにする
        if Permissions.screenRecording {
            do {
                list = try await CaptureSourceList.load()
                screenGranted = true
                loadError = nil
            } catch {
                screenGranted = false
                loadError = error.localizedDescription
                list = CaptureSourceList()
            }
        } else {
            screenGranted = false
            loadError = nil
            list = CaptureSourceList()
        }
        selectDefaultIfNeeded()
        applyCamera()

        thumbnailTask?.cancel()
        let list = self.list
        thumbnailTask = Task { [weak self] in
            for source in list.displays + list.windows {
                if Task.isCancelled { return }
                if let image = await list.thumbnail(for: source) {
                    self?.thumbnails[source.id] = image
                }
            }
        }
    }

    private func applyCamera() {
        let id = cameraID
        guard !id.isEmpty else {
            camera.select(deviceID: nil)
            return
        }
        Task {
            if await Permissions.requestMedia(.video) {
                camera.select(deviceID: id)
            } else {
                errorMessage = L("カメラの使用が許可されていません。システム設定 > プライバシーとセキュリティ > カメラ で許可してください。", "Camera access is not allowed. Allow it in System Settings > Privacy & Security > Camera.")
                cameraID = ""
            }
        }
    }

    /// プレビュー用のカメラを止める（編集画面へ移るとき）
    func suspendCamera() {
        camera.shutdown()
    }

    // MARK: - 録画

    func start() async {
        guard !isBusy, !session.isRecording, let source = selected else { return }
        isBusy = true
        defer { isBusy = false }

        var options = RecordingOptions()
        options.fps = fps
        options.showsCursor = showsCursor
        options.systemAudio = systemAudio
        options.keyMode = keyMode
        if !micID.isEmpty {
            guard await Permissions.requestMedia(.audio) else {
                errorMessage = L("マイクの使用が許可されていません。システム設定 > プライバシーとセキュリティ > マイク で許可してください。", "Microphone access is not allowed. Allow it in System Settings > Privacy & Security > Microphone.")
                return
            }
            options.microphoneID = micID
        }
        if !cameraID.isEmpty { options.cameraID = cameraID }

        // orderOut で隠すと「最後のウィンドウが閉じた」扱いになってアプリが終了する。
        // 透明にしてクリックを通すだけにして、ウィンドウ自体は残す
        hiddenWindows = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) }
        hiddenWindows.forEach {
            $0.alphaValue = 0
            $0.ignoresMouseEvents = true
        }
        let hud = RecordingHUD(model: self)
        self.hud = hud
        hud.show()
        // 録りたいアプリを前面に戻す
        NSApp.deactivate()

        for n in stride(from: 3, through: 1, by: -1) {
            countdown = n
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if self.hud == nil { return }
        }
        countdown = nil

        do {
            try await session.start(source: source, list: list, options: options)
        } catch {
            closeHUD()
            errorMessage = L("録画を開始できませんでした: \(error.localizedDescription)", "Could not start recording: \(error.localizedDescription)")
        }
    }

    /// カウントダウン中の取り消し
    func cancelCountdown() {
        guard countdown != nil else { return }
        countdown = nil
        closeHUD()
    }

    func stop() async {
        guard session.isRecording, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try await session.stop()
            closeHUD()
            onFinished?(url)
        } catch {
            closeHUD()
            errorMessage = L("録画を保存できませんでした: \(error.localizedDescription)", "Could not save the recording: \(error.localizedDescription)")
        }
    }

    private func closeHUD() {
        hud?.close()
        hud = nil
        hiddenWindows.forEach {
            $0.alphaValue = 1
            $0.ignoresMouseEvents = false
            $0.makeKeyAndOrderFront(nil)
        }
        hiddenWindows = []
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// 録画中に出す小さな操作パネル（常に手前・録画には映らない）
@MainActor
final class RecordingHUD {
    private let panel: NSPanel

    init(model: RecorderModel) {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 250, height: 52),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered, defer: false
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.sharingType = .none
        panel.contentView = FirstMouseHostingView(rootView: RecordingHUDView(model: model, session: model.session))
    }

    /// 別のアプリが前面にあっても、1 回目のクリックでボタンが押せるようにする
    private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func show() {
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 12))
        }
        panel.orderFrontRegardless()
    }

    func close() {
        panel.orderOut(nil)
    }
}

private struct RecordingHUDView: View {
    @ObservedObject var model: RecorderModel
    @ObservedObject var session: RecordingSession

    var body: some View {
        HStack(spacing: 12) {
            if let n = model.countdown {
                Text("\(n)")
                    .font(.title2.bold().monospacedDigit())
                    .frame(width: 28)
                Text(L("まもなく録画を開始します", "Recording starts soon"))
                    .font(.callout)
                Spacer()
                Button(L("キャンセル", "Cancel")) { model.cancelCountdown() }
            } else if session.isRecording {
                Circle().fill(.red).frame(width: 10, height: 10)
                Text(timecode(session.elapsed, tenths: false))
                    .font(.title3.monospacedDigit())
                if session.interruption != nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        .help(session.interruption ?? "")
                }
                Spacer()
                Button {
                    Task { await model.stop() }
                } label: {
                    Label(L("停止", "Stop"), systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(model.isBusy)
            } else {
                ProgressView().controlSize(.small)
                Text(L("準備中…", "Preparing…")).font(.callout)
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 250, height: 52)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

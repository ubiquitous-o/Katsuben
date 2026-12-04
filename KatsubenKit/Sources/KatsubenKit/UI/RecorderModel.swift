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
    /// カウントダウンの丸が、操作パネルへ変わっていく途中
    @Published var countdownLanding = false
    @Published var isBusy = false
    @Published var errorMessage: String?

    let camera = CameraRecorder()
    let session: RecordingSession
    var onFinished: ((URL) -> Void)?

    private var hud: RecordingHUD?
    private var countdownOverlay: CountdownOverlay?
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
        // 操作パネルは、カウントダウンのあいだは出さない。カウントダウンの丸が変わって、操作パネルになる
        let hud = RecordingHUD(model: self)
        self.hud = hud
        // 録りたいアプリを前面に戻す
        NSApp.deactivate()

        // カウントダウンは、録画対象の中央に大きく出す
        let placement = CountdownPlacement(source: source)
        let overlay = CountdownOverlay(model: self, placement: placement)
        countdownOverlay = overlay
        overlay.show()
        for n in stride(from: 3, through: 1, by: -1) {
            countdown = n
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if self.hud == nil { return }
        }
        countdown = nil

        // 丸が小さく四角くなりながら上へ動いて、操作パネルになる。録画の準備は、その動きと並行して進める
        overlay.hideCancel()
        countdownLanding = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(CountdownLanding.duration * 1_000_000_000) + 50_000_000)
            guard let self else { return }
            // 取り消しや失敗で閉じられていたら、出さない
            if self.hud === hud { hud.show(at: placement.hudFrame) }
            if self.countdownOverlay === overlay {
                self.countdownLanding = false
                self.closeCountdownOverlay()
            }
        }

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

    private func closeCountdownOverlay() {
        countdownOverlay?.close()
        countdownOverlay = nil
        countdownLanding = false
    }

    private func closeHUD() {
        closeCountdownOverlay()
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
    static let size = CGSize(width: 250, height: 52)
    static let cornerRadius: CGFloat = 14

    private let panel: NSPanel

    init(model: RecorderModel) {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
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

    /// frame は画面上の場所（左下原点）
    func show(at frame: CGRect) {
        panel.setFrameOrigin(frame.origin)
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
            if session.isRecording {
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
        .frame(width: RecordingHUD.size.width, height: RecordingHUD.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: RecordingHUD.cornerRadius))
    }
}

/// カウントダウンと操作パネルを置く場所。座標は画面上の位置（左下原点）
struct CountdownPlacement {
    /// 録画対象がある画面
    var screenFrame: CGRect
    /// 丸の中心。録画対象の中央
    var center: CGPoint
    /// 操作パネルの場所。録画対象がある画面の上端の中央
    var hudFrame: CGRect

    @MainActor
    init(source: CaptureSource) {
        // 録画対象の位置は左上原点で来る。左下原点に直す
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let rect = source.currentRect
        let target = CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: target.midX, y: target.midY)) } ?? NSScreen.main ?? NSScreen.screens.first
        self.init(target: target, screenFrame: screen?.frame ?? target, visibleFrame: screen?.visibleFrame ?? target)
    }

    init(target: CGRect, screenFrame: CGRect, visibleFrame visible: CGRect) {
        self.screenFrame = screenFrame
        // 対象が画面の端にかかっていても、丸は画面の中に出す
        let half = CountdownBadge.canvas / 2
        center = CGPoint(
            x: min(max(target.midX, visible.minX + half), max(visible.minX + half, visible.maxX - half)),
            y: min(max(target.midY, visible.minY + half), max(visible.minY + half, visible.maxY - half))
        )
        let size = RecordingHUD.size
        hudFrame = CGRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 12, width: size.width, height: size.height)
    }

    /// 画面を覆うパネルの中の位置（左上原点）に直す
    func local(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - screenFrame.minX, y: screenFrame.maxY - p.y)
    }

    func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - screenFrame.minX, y: screenFrame.maxY - r.maxY, width: r.width, height: r.height)
    }
}

/// カウントダウンを出すパネル（常に手前・録画には映らない）。
/// 丸は、録画対象がある画面を覆う透明なパネルに描く。このパネルはクリックを通す。
/// 取り消しのボタンだけは、押せるように別の小さなパネルにして丸の下に置く
@MainActor
final class CountdownOverlay {
    private let panel: NSPanel
    private let cancelPanel: NSPanel

    private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    init(model: RecorderModel, placement: CountdownPlacement) {
        func make(_ rect: CGRect) -> NSPanel {
            let panel = NSPanel(contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.level = .statusBar
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.sharingType = .none
            return panel
        }
        panel = make(placement.screenFrame)
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: CountdownOverlayView(
            model: model, center: placement.local(placement.center), hudRect: placement.local(placement.hudFrame)
        ))
        panel.setFrame(placement.screenFrame, display: false)

        let size = CountdownCancelView.size
        let y = max(placement.screenFrame.minY + 8, placement.center.y - CountdownBadge.disc / 2 - 18 - size.height)
        cancelPanel = make(CGRect(x: placement.center.x - size.width / 2, y: y, width: size.width, height: size.height))
        cancelPanel.contentView = FirstMouseHostingView(rootView: CountdownCancelView(model: model))
    }

    func show() {
        panel.orderFrontRegardless()
        cancelPanel.orderFrontRegardless()
    }

    /// カウントダウンが終わったら、取り消しのボタンは消す
    func hideCancel() {
        cancelPanel.orderOut(nil)
    }

    func close() {
        cancelPanel.orderOut(nil)
        panel.orderOut(nil)
    }
}

/// 丸の下に出す、案内と取り消しのボタン
private struct CountdownCancelView: View {
    @ObservedObject var model: RecorderModel

    static let size = CGSize(width: 300, height: 44)

    var body: some View {
        HStack(spacing: 10) {
            Text(L("まもなく録画を開始します", "Recording starts soon"))
                .font(.callout)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button(L("キャンセル", "Cancel")) { model.cancelCountdown() }
        }
        .padding(.horizontal, 14)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: RecordingHUD.cornerRadius))
    }
}

private struct CountdownOverlayView: View {
    @ObservedObject var model: RecorderModel
    /// 丸の中心と、操作パネルの場所（このパネルの左上が原点）
    let center: CGPoint
    let hudRect: CGRect

    var body: some View {
        ZStack {
            Color.clear
            if let n = model.countdown {
                // 数字が変わるたびに作り直して、出る動きをやり直す
                CountdownBadge(number: n).id(n).position(center)
            } else if model.countdownLanding {
                CountdownLanding(from: center, to: hudRect)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

/// カウントダウンの丸が、小さく四角くなりながら上へ動いて、操作パネルの形になる動き
struct CountdownLanding: View {
    let from: CGPoint
    let to: CGRect

    static let duration = 0.75

    /// 動きの緩急（イーズイン・アウト）。ゆっくり動き出して、中ほどで速くなり、ゆっくり止まる。
    /// 入れるのは時間の進み（0...1）、返すのは動きの進み（0...1）
    static func ease(_ x: CGFloat) -> CGFloat {
        let x = min(max(x, 0), 1)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(2 - 2 * x, 3) / 2
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    var body: some View {
        CountdownLandingShape(progress: progress, from: from, to: to)
            .onAppear {
                // 「視差効果を減らす」では、動かさずに操作パネルの場所へ切り替える。
                // 時間は等間隔で進め、緩急は形を決めるところ（CountdownLandingShape）でかける
                withAnimation(.linear(duration: reduceMotion ? 0.01 : Self.duration)) { progress = 1 }
            }
    }
}

/// 動きの途中の形。progress は時間の進みで、0 なら丸、1 なら操作パネルと同じ形と場所。
/// 場所、大きさ、角の丸みには、同じ緩急をかける
struct CountdownLandingShape: View, Animatable {
    var progress: CGFloat
    let from: CGPoint
    let to: CGRect

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let t = CountdownLanding.ease(progress)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        let width = mix(CountdownBadge.disc, to.width)
        let height = mix(CountdownBadge.disc, to.height)
        let radius = mix(CountdownBadge.disc / 2, RecordingHUD.cornerRadius)
        // 色は、後半で操作パネルの地の色へ変わる
        let fade = min(1, max(0, (t - 0.45) / 0.55))
        return ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.regularMaterial)
                .opacity(Double(fade))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(CountdownBadge.color(for: 1))
                .opacity(Double(1 - fade))
        }
        .frame(width: width, height: height)
        .shadow(color: .black.opacity(0.3), radius: mix(18, 8), y: mix(6, 3))
        .position(x: mix(from.x, to.midX), y: mix(from.y, to.midY))
    }
}

/// カウントダウンの数字 1 つ。数字ごとに色を変え、弾むように出して、波紋を広げる。
/// まわりの輪は 1 秒かけて減る
struct CountdownBadge: View {
    let number: Int
    /// true なら、動きの終わった状態で出す（画像に描いて確かめるとき）
    var settled = false

    /// 波紋が広がる分を含めた、全体の大きさ
    static let canvas: CGFloat = 360
    static let disc: CGFloat = 220

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var rippled = false
    @State private var remaining: CGFloat = 1

    /// 3 は青、2 はオレンジ、1 は赤。録画が近づくほど強い色にする
    static func color(for number: Int) -> Color {
        switch number {
        case 3...: Color(red: 0.10, green: 0.52, blue: 1.0)
        case 2: Color(red: 1.0, green: 0.58, blue: 0.0)
        default: Color(red: 1.0, green: 0.23, blue: 0.19)
        }
    }

    var body: some View {
        let color = Self.color(for: number)
        let shown = appeared || settled
        ZStack {
            // 波紋：出た瞬間に外へ広がって消える
            Circle()
                .stroke(color, lineWidth: 10)
                .frame(width: Self.disc, height: Self.disc)
                .scaleEffect(rippled ? 1.55 : 1)
                .opacity(rippled || settled ? 0 : 0.9)
            Group {
                Circle()
                    .fill(color)
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
                Circle()
                    .stroke(.white.opacity(0.3), lineWidth: 10)
                    .padding(14)
                Circle()
                    .trim(from: 0, to: settled ? 0.6 : remaining)
                    .stroke(.white, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(14)
                Text("\(number)")
                    .font(.system(size: 124, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .frame(width: Self.disc, height: Self.disc)
            .scaleEffect(shown ? 1 : 0.55)
            .opacity(shown ? 1 : 0)
        }
        .frame(width: Self.canvas, height: Self.canvas)
        .onAppear {
            guard !settled else { return }
            if reduceMotion {
                // 「視差効果を減らす」では、弾みと波紋をやめて、ふわっと出すだけにする
                withAnimation(.easeOut(duration: 0.15)) { appeared = true }
                rippled = true
            } else {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.5)) { appeared = true }
                withAnimation(.easeOut(duration: 0.7)) { rippled = true }
            }
            withAnimation(.linear(duration: 1)) { remaining = 0 }
        }
    }
}

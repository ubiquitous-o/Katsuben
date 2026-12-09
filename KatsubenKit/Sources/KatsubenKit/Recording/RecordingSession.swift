import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

public struct RecordingOptions {
    public var fps: Int = 60
    public var showsCursor = true
    public var systemAudio = true
    public var microphoneID: String?
    public var cameraID: String?
    public var keyMode: KeyRecordMode = .all

    public init() {}
}

/// 1 回の録画。画面・音声・カメラ・入力イベントを同時に記録し、止めるとプロジェクトになる。
@MainActor
public final class RecordingSession: ObservableObject {
    @Published public private(set) var elapsed: Double = 0
    @Published public private(set) var isRecording = false
    /// キャプチャが途中で止まったときの理由
    @Published public private(set) var interruption: String?
    /// 入力監視の権限が無く、キーを記録できていない
    @Published public private(set) var keysUnavailable = false

    private var screen: ScreenRecorder?
    private let events = EventRecorder()
    private let gamepad = GamepadRecorder()
    private let camera: CameraRecorder
    private var source: CaptureSource?
    private var options = RecordingOptions()
    private var projectURL: URL?
    private var name = ""
    private var startedAt = Date()
    private var timer: Timer?
    private var usesCamera = false

    public init(camera: CameraRecorder) {
        self.camera = camera
    }

    public func start(source: CaptureSource, list: CaptureSourceList, options: RecordingOptions) async throws {
        guard !isRecording else { return }
        self.source = source
        self.options = options
        interruption = nil
        name = ProjectStore.defaultName()
        let url = try ProjectStore.createProjectDirectory(name: name)
        projectURL = url

        let config = ScreenRecorder.Config(
            filter: list.filter(for: source),
            fps: options.fps,
            showsCursor: options.showsCursor,
            systemAudio: options.systemAudio,
            microphoneID: options.microphoneID,
            screenURL: url.appendingPathComponent("screen.mov"),
            micURL: url.appendingPathComponent("mic.m4a")
        )
        let recorder = ScreenRecorder(config: config)
        recorder.onStreamError = { [weak self] error in
            Task { @MainActor in self?.interruption = error.localizedDescription }
        }

        usesCamera = options.cameraID != nil
        if usesCamera {
            camera.select(deviceID: options.cameraID)
            camera.beginRecording(to: url.appendingPathComponent("camera.mov"))
        }

        events.keyMode = options.keyMode
        events.contentRect = source.currentRect
        events.start()
        keysUnavailable = options.keyMode != .none && !events.hasFullAccess
        gamepad.start()

        do {
            try await recorder.start()
        } catch {
            events.stop()
            gamepad.stop()
            if usesCamera { _ = await camera.endRecording() }
            try? FileManager.default.removeItem(at: url)
            projectURL = nil
            throw error
        }
        screen = recorder
        startedAt = Date()
        elapsed = 0
        isRecording = true

        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRecording else { return }
                self.elapsed = Date().timeIntervalSince(self.startedAt)
                // ウィンドウ録画では、動かされた位置に追従する
                if let source = self.source, !source.isDisplay {
                    self.events.contentRect = source.currentRect
                }
            }
        }
    }

    /// 録画を止めてプロジェクトを書き出す
    public func stop() async throws -> URL {
        guard isRecording, let screen, let url = projectURL else {
            throw NSError(domain: "Katsuben", code: 3, userInfo: [NSLocalizedDescriptionKey: L("録画中ではありません。", "No recording is in progress.")])
        }
        isRecording = false
        timer?.invalidate()
        timer = nil
        events.stop()
        gamepad.stop()

        let cameraFirst = usesCamera ? await camera.endRecording() : nil
        let result: ScreenRecorder.Result
        do {
            result = try await screen.stop()
        } catch {
            self.screen = nil
            throw error
        }
        self.screen = nil

        let origin = result.firstPTS.seconds
        let duration = max(0, result.endPTS.seconds - origin)
        var recorded = events.finalize(origin: origin, duration: duration)
        recorded.gamepad = gamepad.finalize(origin: origin, duration: duration)

        var manifest = ProjectManifest()
        manifest.name = name
        manifest.createdAt = startedAt
        manifest.media.width = result.width
        manifest.media.height = result.height
        manifest.media.duration = duration
        manifest.media.fps = options.fps
        manifest.media.hasSystemAudio = result.hasSystemAudio
        manifest.media.sourceTitle = source?.title ?? ""
        if let micFirst = result.micFirstPTS {
            manifest.media.micFile = "mic.m4a"
            manifest.media.micOffset = micFirst.seconds - origin
        }
        if let cameraFirst {
            manifest.media.cameraFile = "camera.mov"
            manifest.media.cameraOffset = cameraFirst.seconds - origin
        }
        manifest.camera.enabled = cameraFirst != nil
        // コントローラーを操作した録画では、操作の図を、はじめからコントローラーにしておく
        if recorded.hasGamepadInput { manifest.mouse.device = .gamepad }
        manifest.export.fps = options.fps
        manifest.zoom.segments = AutoZoom.generate(events: recorded, duration: duration, params: manifest.zoom.auto, transition: manifest.zoom.transition)

        try ProjectStore.saveEvents(recorded, to: url)
        try ProjectStore.saveManifest(manifest, to: url)
        ProjectStore.noteRecent(url)
        projectURL = nil
        return url
    }
}

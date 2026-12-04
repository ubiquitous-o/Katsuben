import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// ScreenCaptureKit で画面（＋システム音声）を screen.mov へ、マイクを mic.m4a へ書く。
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    struct Config {
        var filter: SCContentFilter
        var fps: Int = 60
        var showsCursor = true
        var systemAudio = true
        /// nil = マイクなし
        var microphoneID: String?
        var screenURL: URL
        var micURL: URL
    }

    struct Result {
        var firstPTS: CMTime
        var endPTS: CMTime
        var width: Int
        var height: Int
        var hasSystemAudio: Bool
        /// マイクの先頭サンプルの時刻。録れていなければ nil
        var micFirstPTS: CMTime?
    }

    private let config: Config
    private let queue = DispatchQueue(label: "katsuben.screen-recorder")
    private var stream: SCStream?
    private var screenWriter: MovieWriter?
    private var micWriter: MovieWriter?
    private var micFailed = false
    private(set) var width = 0
    private(set) var height = 0

    /// キャプチャが外から止められたとき（メインスレッド以外から呼ばれる）
    var onStreamError: ((Error) -> Void)?

    init(config: Config) {
        self.config = config
    }

    func start() async throws {
        let filter = config.filter
        let scale = CGFloat(max(1, filter.pointPixelScale))
        width = Self.even(filter.contentRect.width * scale)
        height = Self.even(filter.contentRect.height * scale)

        let c = SCStreamConfiguration()
        c.width = width
        c.height = height
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.colorSpaceName = CGColorSpace.sRGB
        c.showsCursor = config.showsCursor
        c.queueDepth = 6
        c.captureResolution = .best
        c.ignoreShadowsSingleWindow = true
        if config.systemAudio {
            c.capturesAudio = true
            c.sampleRate = 48_000
            c.channelCount = 2
            c.excludesCurrentProcessAudio = true
        }
        if let mic = config.microphoneID {
            c.captureMicrophone = true
            c.microphoneCaptureDeviceID = mic
        }

        let writer = try MovieWriter(url: config.screenURL, fileType: .mov, anchor: .video)
        let bitrate = max(8_000_000, min(60_000_000, width * height * 4))
        writer.addVideo(width: width, height: height, codec: .hevc, bitrate: bitrate, fps: config.fps)
        if config.systemAudio { writer.addAudio(channels: 2, sampleRate: 48_000) }
        try writer.start()
        screenWriter = writer

        let stream = SCStream(filter: filter, configuration: c, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if config.systemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        if config.microphoneID != nil {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        }
        self.stream = stream
        try await stream.startCapture()
    }

    func stop() async throws -> Result {
        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        // サンプルが届くのと同じキューで閉じて、遅れて届いたものと競合しないようにする
        let (screen, mic) = queue.sync { () -> (MovieWriter?, MovieWriter?) in
            screenWriter?.close(endTime: end)
            micWriter?.close(endTime: nil)
            return (screenWriter, micWriter)
        }
        await screen?.finishWriting()
        await mic?.finishWriting()
        guard let screen, let first = screen.firstPTS else {
            throw NSError(domain: "Katsuben", code: 2, userInfo: [NSLocalizedDescriptionKey: L("映像フレームを受信できませんでした。", "No video frames were received.")])
        }
        if let error = screen.error { throw error }
        return Result(
            firstPTS: first, endPTS: end, width: width, height: height,
            hasSystemAudio: screen.audioSampleCount > 0,
            micFirstPTS: (mic?.audioSampleCount ?? 0) > 0 ? mic?.firstPTS : nil
        )
    }

    private static func even(_ v: CGFloat) -> Int {
        max(2, Int((v / 2).rounded()) * 2)
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = attachments.first?[.status] as? Int,
                  SCFrameStatus(rawValue: raw) == .complete else { return }
            screenWriter?.appendVideo(sampleBuffer)
        case .audio:
            screenWriter?.appendAudio(sampleBuffer)
        case .microphone:
            appendMicrophone(sampleBuffer)
        @unknown default:
            break
        }
    }

    /// マイクの形式は機器ごとに違うので、最初のサンプルを見てからファイルを作る
    private func appendMicrophone(_ sampleBuffer: CMSampleBuffer) {
        // 画面の先頭フレームより前の音は捨てる（ずれ計算を単純にするため）
        guard screenWriter?.firstPTS != nil, !micFailed else { return }
        if micWriter == nil {
            guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return }
            do {
                let writer = try MovieWriter(url: config.micURL, fileType: .m4a, anchor: .audio)
                writer.addAudio(channels: Int(asbd.mChannelsPerFrame), sampleRate: asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000)
                try writer.start()
                micWriter = writer
            } catch {
                micFailed = true
                return
            }
        }
        micWriter?.appendAudio(sampleBuffer)
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamError?(error)
    }
}

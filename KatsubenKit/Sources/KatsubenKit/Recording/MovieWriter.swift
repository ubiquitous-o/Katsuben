import AVFoundation
import CoreMedia

/// リアルタイムに届くサンプルを 1 つのファイルへ書き込む。
/// 呼び出し側が 1 本の直列キューから使う前提（内部ロックなし）。
final class MovieWriter {
    enum Anchor { case video, audio }

    let url: URL
    private let writer: AVAssetWriter
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private let anchor: Anchor
    private var sessionStarted = false
    private var closed = false

    private(set) var firstPTS: CMTime?
    private(set) var lastPTS: CMTime?
    private(set) var audioSampleCount = 0

    init(url: URL, fileType: AVFileType, anchor: Anchor) throws {
        self.url = url
        self.anchor = anchor
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: fileType)
    }

    func addVideo(width: Int, height: Int, codec: AVVideoCodecType, bitrate: Int, fps: Int) {
        let settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        if writer.canAdd(input) {
            writer.add(input)
            videoInput = input
        }
    }

    func addAudio(channels: Int, sampleRate: Double) {
        let ch = max(1, min(2, channels))
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: ch,
            AVSampleRateKey: sampleRate,
            AVEncoderBitRateKey: ch == 1 ? 96_000 : 160_000,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        if writer.canAdd(input) {
            writer.add(input)
            audioInput = input
        }
    }

    func start() throws {
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "Katsuben", code: 1, userInfo: [NSLocalizedDescriptionKey: L("書き込みを開始できませんでした。", "Could not start writing.")])
        }
    }

    private func startSessionIfNeeded(_ pts: CMTime, from source: Anchor) -> Bool {
        if sessionStarted { return true }
        guard source == anchor else { return false }
        writer.startSession(atSourceTime: pts)
        sessionStarted = true
        firstPTS = pts
        return true
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard !closed, writer.status == .writing, let input = videoInput else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, startSessionIfNeeded(pts, from: .video) else { return }
        if let last = lastPTS, anchor == .video, pts <= last { return }
        guard input.isReadyForMoreMediaData else { return }
        if input.append(sampleBuffer), anchor == .video { lastPTS = pts }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard !closed, writer.status == .writing, let input = audioInput else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, startSessionIfNeeded(pts, from: .audio) else { return }
        if let first = firstPTS, pts < first { return }
        guard input.isReadyForMoreMediaData else { return }
        if input.append(sampleBuffer) {
            audioSampleCount += 1
            if anchor == .audio {
                lastPTS = CMTimeAdd(pts, CMSampleBufferGetDuration(sampleBuffer))
            }
        }
    }

    /// これ以上サンプルを受け付けないようにする。サンプルを追加しているのと同じキューで呼ぶこと。
    /// endTime を渡すと最後のフレームをその時刻まで延ばす
    func close(endTime: CMTime?) {
        guard !closed else { return }
        closed = true
        guard writer.status == .writing else { return }
        if sessionStarted, let endTime, let last = lastPTS, endTime > last {
            writer.endSession(atSourceTime: endTime)
        }
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()
    }

    /// close のあとで呼ぶ。ファイルを書き終えるまで待つ
    func finishWriting() async {
        guard closed, writer.status == .writing else { return }
        await writer.finishWriting()
    }

    var error: Error? { writer.error }
}

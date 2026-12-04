@preconcurrency import AVFoundation
import CoreMedia

/// プロジェクトを MP4 に書き出す
public final class Exporter: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    /// progress は 0...1。メインスレッド以外から呼ばれる
    /// model は 3D モデルのアバターを描くもの。渡さなければ、プロジェクトの 3D モデルをここで読み込む
    /// （編集画面のものとは別に持つ。髪や服のゆれが、プレビューの再生位置に引きずられない）
    /// character はキャラ素材の目録。渡さなければ、この Mac の素材置き場から探す。
    /// motions は体のアニメーション。渡さなければ、アプリに入っているものと、この Mac のアニメーション置き場のものを使う
    public func export(project: Project, to url: URL, model: (any AvatarModelSource)? = nil, character: AvatarCharacter? = nil, motions: [AvatarMotionClip]? = nil, progress: @escaping @Sendable (Double) -> Void) async throws {
        let manifest = project.manifest
        let settings = manifest.export
        let canvas = manifest.canvasSize()
        // アバターの口は、声の大きさで動かす。先に調べておく
        let voice = manifest.avatar.enabled ? await VoiceLevels.load(project: project) : nil
        var model = model
        if model == nil, let modelURL = manifest.avatarModelURL(in: project.url) {
            model = try await AvatarModel.load(url: modelURL)
        }
        var character = character
        if character == nil, manifest.avatar.enabled, manifest.avatar.kind == .character {
            character = AvatarCharacterLibrary.character(named: manifest.avatar.character)
        }
        // カメラ映像の動きを写すなら、先に調べておく（編集画面で調べた記録があれば、それを使う）
        var body: AvatarBodyTrack?
        if manifest.avatar.enabled, manifest.avatar.motionMode == .camera {
            body = await AvatarBodyTrack.load(project: project)
            if isCancelled { throw CancellationError() }
        }
        var motions = motions
        if motions == nil, manifest.avatar.enabled, manifest.avatar.kind == .vrm, manifest.avatar.motionMode == .auto, model != nil {
            motions = AvatarMotionLibrary.clips(flipped: manifest.avatar.pointsWithRightHand)
            if isCancelled { throw CancellationError() }
        }
        let box = RenderStateBox(RenderState(manifest: manifest, events: project.events, directory: project.url, voice: voice, model: model, character: character, body: body, motions: motions ?? []))
        // トリム・カット・早送りは、合成の時間軸に反映済み。先頭から最後まで読む
        let built = try await CompositionBuilder.build(project: project, box: box, canvas: canvas, fps: settings.fps)

        let start = CMTime.zero
        let range = CMTimeRange(start: start, duration: built.duration)
        guard range.duration > .zero else {
            throw NSError(domain: "Katsuben", code: 30, userInfo: [NSLocalizedDescriptionKey: L("書き出し範囲が空です。", "The export range is empty.")])
        }

        let reader = try AVAssetReader(asset: built.asset)
        reader.timeRange = range

        let videoTracks = try await built.asset.loadTracks(withMediaType: .video)
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        videoOutput.videoComposition = built.videoComposition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw NSError(domain: "Katsuben", code: 31, userInfo: [NSLocalizedDescriptionKey: L("映像を読み込めませんでした。", "Could not read the video.")])
        }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderAudioMixOutput?
        let audioTracks = try await built.asset.loadTracks(withMediaType: .audio)
        if !audioTracks.isEmpty {
            let out = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            out.audioMix = built.audioMix
            // 早送りの区間は音を消しているので、速さを変える方式は軽いものでよい
            out.audioTimePitchAlgorithm = .varispeed
            out.alwaysCopiesSampleData = false
            if reader.canAdd(out) {
                reader.add(out)
                audioOutput = out
            }
        }

        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: settings.bitrate(for: canvas),
            AVVideoExpectedSourceFrameRateKey: settings.fps,
            AVVideoMaxKeyFrameIntervalKey: settings.fps * 2,
        ]
        if settings.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: settings.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(canvas.width),
            AVVideoHeightKey: Int(canvas.height),
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else {
            throw NSError(domain: "Katsuben", code: 32, userInfo: [NSLocalizedDescriptionKey: L("この設定では書き出せません。", "Cannot export with these settings.")])
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "Katsuben", code: 33, userInfo: [NSLocalizedDescriptionKey: L("読み込みを開始できませんでした。", "Could not start reading.")])
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw writer.error ?? NSError(domain: "Katsuben", code: 34, userInfo: [NSLocalizedDescriptionKey: L("書き込みを開始できませんでした。", "Could not start writing.")])
        }
        writer.startSession(atSourceTime: start)

        let total = range.duration.seconds
        let startSeconds = start.seconds
        async let videoDone: Void = pump(from: videoOutput, to: videoInput, label: "katsuben.export.video") { sample in
            let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds - startSeconds
            progress(min(1, max(0, t / total)))
        }
        let audioPair = audioOutput.flatMap { out in audioInput.map { (out, $0) } }
        async let audioDone: Void = {
            if let (out, input) = audioPair {
                await pump(from: out, to: input, label: "katsuben.export.audio", onSample: nil)
            }
        }()
        _ = await (videoDone, audioDone)

        if isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw CancellationError()
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw reader.error ?? NSError(domain: "Katsuben", code: 35, userInfo: [NSLocalizedDescriptionKey: L("読み込み中にエラーが発生しました。", "An error occurred while reading.")])
        }
        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "Katsuben", code: 36, userInfo: [NSLocalizedDescriptionKey: L("書き込み中にエラーが発生しました。", "An error occurred while writing.")])
        }
        progress(1)
    }

    private func pump(
        from output: AVAssetReaderOutput, to input: AVAssetWriterInput, label: String,
        onSample: (@Sendable (CMSampleBuffer) -> Void)?
    ) async {
        let queue = DispatchQueue(label: label)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var finished = false
            input.requestMediaDataWhenReady(on: queue) { [self] in
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    if !isCancelled, let sample = output.copyNextSampleBuffer(), input.append(sample) {
                        onSample?(sample)
                    } else {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }
}

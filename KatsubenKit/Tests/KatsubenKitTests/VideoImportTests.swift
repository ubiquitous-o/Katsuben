import AppKit
import AVFoundation
import XCTest
@testable import KatsubenKit

/// すでにある動画ファイルを読み込んで、プロジェクトにする
final class VideoImportTests: XCTestCase {
    private enum Sound {
        case none, aac, pcm
    }

    /// 進行の値をためる（別のスレッドから呼ばれる）
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Double] = []
        var onFirst: (@Sendable () -> Void)?

        func add(_ value: Double) {
            lock.lock()
            let first = stored.isEmpty
            stored.append(value)
            lock.unlock()
            if first { onFirst?() }
        }

        var values: [Double] {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }

    /// テスト用の置き場。終わったら消す
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    /// 水色の地に、左上に赤い目印のある動画を作る。transform は、再生するときの向きの指定
    private func makeVideo(
        url: URL, type: AVFileType, width: Int, height: Int, seconds: Double, fps: Int,
        sound: Sound, transform: CGAffineTransform = .identity
    ) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)

        var audioInput: AVAssetWriterInput?
        if sound != .none {
            let settings: [String: Any] = sound == .aac
                ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
                : [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
                ]
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            a.expectsMediaDataInRealTime = true
            writer.add(a)
            audioInput = a
        }
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)

        let frames = Int(seconds * Double(fps))
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pb = buffer!
            CVPixelBufferLockBaseAddress(pb, [])
            let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )!
            ctx.setFillColor(NSColor(srgbRed: 0.75, green: 0.9, blue: 0.95, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            // 左上に赤い目印（CGContext は左下が原点）
            ctx.setFillColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 20, y: height - 100, width: 80, height: 80))
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()

        if let audioInput {
            // 440Hz のサイン波
            let rate = 48_000.0
            let total = Int(seconds * rate)
            var format = AudioStreamBasicDescription(
                mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0
            )
            var desc: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &desc)
            var samples = [Int16](repeating: 0, count: total * 2)
            for n in 0..<total {
                let v = Int16(sin(Double(n) / rate * 440 * 2 * .pi) * 6000)
                samples[n * 2] = v
                samples[n * 2 + 1] = v
            }
            var block: CMBlockBuffer?
            let bytes = samples.count * 2
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
            samples.withUnsafeBytes { raw in
                _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes)
            }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: desc!, sampleCount: total, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
            while !audioInput.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(audioInput.append(sample!))
            audioInput.markAsFinished()
        }
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    /// 動画の 1 コマ。applyingTransform が true なら、再生するときの向きに直したもの
    private func frame(_ url: URL, at seconds: Double, applyingTransform: Bool) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = applyingTransform
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// 赤い目印の中心（左上原点・0...1）。目印が無ければ nil
    private func marker(in image: CGImage) -> CGPoint? {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var sumX = 0.0, sumY = 0.0, count = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                if data[i] > 180, data[i + 1] < 90, data[i + 2] < 90 {
                    sumX += Double(x)
                    sumY += Double(y)
                    count += 1
                }
            }
        }
        guard count > 50 else { return nil }
        return CGPoint(x: sumX / count / Double(w), y: sumY / count / Double(h))
    }

    private func projects(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    // MARK: - 読み込み → 読み直し → 書き出し

    func testImportEditAndExport() async throws {
        let root = try makeRoot()
        let source = root.appendingPathComponent("My Clip.mp4")
        try await makeVideo(url: source, type: .mp4, width: 640, height: 360, seconds: 2, fps: 30, sound: .aac)
        let before = try Data(contentsOf: source)
        let parent = root.appendingPathComponent("projects", isDirectory: true)

        let recorder = Recorder()
        let url = try await VideoImporter.importVideo(from: source, into: parent) { recorder.add($0) }

        // 元のファイルは、そのまま残っている
        XCTAssertEqual(try Data(contentsOf: source), before)
        // 動画の名前のプロジェクトができている。中身は、映像・音声・設定。入力の記録は無い
        XCTAssertEqual(url.lastPathComponent, "My Clip.katsuben")
        XCTAssertEqual(projects(in: parent), ["My Clip.katsuben"])
        XCTAssertEqual(projects(in: url), ["mic.m4a", "project.json", "screen.mov"])
        // 進行は 0...1 で、最後は 1
        let values = recorder.values
        XCTAssertEqual(values.last, 1)
        XCTAssertTrue(values.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertEqual(values, values.sorted())

        // 読み直す
        var project = try ProjectStore.load(url)
        let media = project.manifest.media
        XCTAssertEqual(project.manifest.name, "My Clip")
        XCTAssertEqual(media.screenFile, "screen.mov")
        XCTAssertEqual(media.micFile, "mic.m4a")
        XCTAssertEqual(media.micOffset, 0, accuracy: 0.05)
        XCTAssertEqual(media.width, 640)
        XCTAssertEqual(media.height, 360)
        XCTAssertEqual(media.duration, 2, accuracy: 0.1)
        XCTAssertEqual(media.fps, 30)
        XCTAssertEqual(media.sourceTitle, "My Clip.mp4")
        XCTAssertTrue(media.isImported)
        XCTAssertFalse(media.hasSystemAudio)
        XCTAssertNil(media.cameraFile)
        XCTAssertEqual(project.manifest.export.fps, 30)
        XCTAssertTrue(project.events.isEmpty)
        XCTAssertTrue(project.manifest.zoom.segments.isEmpty)
        // 自動ズームは、記録が無いので何も作らない
        XCTAssertTrue(AutoZoom.generate(events: project.events, duration: media.duration, params: project.manifest.zoom.auto, transition: project.manifest.zoom.transition).isEmpty)

        // 写した映像には音声を入れない（音声は mic.m4a だけ。二重に鳴らさない）
        let screen = AVURLAsset(url: project.screenURL)
        let screenAudio = try await screen.loadTracks(withMediaType: .audio)
        XCTAssertTrue(screenAudio.isEmpty)
        let micURL = try XCTUnwrap(project.micURL)
        let micLevel = rms(try await AudioLoader.loadMono(url: micURL, sampleRate: 16_000))
        XCTAssertGreaterThan(micLevel, 0.05)
        // 声の大きさ（アバターの口）と文字起こしは、この音声を使う
        XCTAssertNotNil(VoiceLevels.key(for: project.manifest))

        // 手動のズームと字幕を足して、保存して読み直す
        project.manifest.zoom.segments = [ZoomSegment(start: 0.2, end: 0.6, scale: 2, centerX: 0.5, centerY: 0.5, auto: false, follow: true)]
        project.manifest.captions.segments = [CaptionSegment(start: 0.5, end: 1.5, text: "読み込んだ動画の字幕")]
        project.manifest.export.resolution = .p720
        try ProjectStore.saveManifest(project.manifest, to: url)
        let reloaded = try ProjectStore.load(url)
        XCTAssertEqual(reloaded.manifest, project.manifest)

        // カーソルの記録が無いので、追従するズームも中心に固定される
        let state = RenderState(manifest: reloaded.manifest, events: reloaded.events, directory: url)
        XCTAssertEqual(state.zoom.state(at: 0.4).center, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(state.zoom.state(at: 0.4).scale, 2, accuracy: 0.001)

        // 時間軸に、映像と音声が 1 本ずつ載る
        let built = try await CompositionBuilder.build(project: reloaded, box: RenderStateBox(state), canvas: reloaded.manifest.canvasSize(), fps: 30)
        XCTAssertTrue(built.hasAudio)
        XCTAssertEqual(built.duration.seconds, 2, accuracy: 0.1)
        let builtVideo = try await built.asset.loadTracks(withMediaType: .video)
        let builtAudio = try await built.asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(builtVideo.count, 1)
        XCTAssertEqual(builtAudio.count, 1)

        // MP4 に書き出す
        let out = root.appendingPathComponent("export.mp4")
        try await Exporter().export(project: reloaded, to: out) { _ in }
        let exported = AVURLAsset(url: out)
        let duration = try await exported.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.15)
        let exportedVideo = try await exported.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(exportedVideo.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 1280, height: 720))
        let exportedAudio = try await exported.loadTracks(withMediaType: .audio)
        XCTAssertEqual(exportedAudio.count, 1)
        // 音が鳴っている
        let exportedLevel = rms(try await AudioLoader.loadMono(url: out, sampleRate: 16_000))
        XCTAssertGreaterThan(exportedLevel, 0.05)
        // 映像が、元の向きのまま映っている（ズームしていない時刻で、目印が左上）
        let exportedFrame = try await frame(out, at: 1.8, applyingTransform: true)
        let spot = try XCTUnwrap(marker(in: exportedFrame))
        XCTAssertEqual(spot.x, 60.0 / 640, accuracy: 0.02)
        XCTAssertEqual(spot.y, 60.0 / 360, accuracy: 0.02)

        // 同じ動画をもう一度読み込むと、別の名前のプロジェクトになる
        let second = try await VideoImporter.importVideo(from: source, into: parent)
        XCTAssertEqual(second.lastPathComponent, "My Clip 2.katsuben")
        XCTAssertEqual(try ProjectStore.load(second).manifest.name, "My Clip")
    }

    private func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        return sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count))
    }

    // MARK: - 実物の動画

    /// 実際の動画ファイルを読み込んで、書き出す。KATSUBEN_TEST_VIDEO に動画のパスを入れたときだけ動く。
    /// KATSUBEN_TEST_OUT（出力先）があれば、プロジェクト・書き出した動画・コマの画像をそこに残す
    func testImportRealVideo() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["KATSUBEN_TEST_VIDEO"] else {
            throw XCTSkip("KATSUBEN_TEST_VIDEO が無い")
        }
        let source = URL(fileURLWithPath: path)
        let root: URL
        if let out = env["KATSUBEN_TEST_OUT"] {
            root = URL(fileURLWithPath: out).appendingPathComponent("katsuben-import-real", isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } else {
            root = try makeRoot()
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        let sourceAsset = AVURLAsset(url: source)
        let sourceVideoTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        let sourceVideo = try XCTUnwrap(sourceVideoTracks.first)
        let (sourceSize, sourceTransform, sourceRange, sourceRate) = try await sourceVideo.load(.naturalSize, .preferredTransform, .timeRange, .nominalFrameRate)
        let sourceAudioTracks = try await sourceAsset.loadTracks(withMediaType: .audio)
        print(String(
            format: "IMPORT 元 %.0f×%.0f、%.2f 秒、%.2f fps、向きの指定 %@、音声トラック %d",
            sourceSize.width, sourceSize.height, sourceRange.duration.seconds, sourceRate, sourceTransform.isIdentity ? "なし" : "あり", sourceAudioTracks.count
        ))

        let recorder = Recorder()
        let started = Date()
        let url = try await VideoImporter.importVideo(from: source, into: root.appendingPathComponent("projects")) { recorder.add($0) }
        print(String(format: "IMPORT 読み込み %.2f 秒、進行の通知 %d 回", Date().timeIntervalSince(started), recorder.values.count))
        XCTAssertEqual(recorder.values.last, 1)
        XCTAssertEqual(recorder.values, recorder.values.sorted())

        // 元のファイルは、そのまま（大きさと、変更した日時）
        let after = try FileManager.default.attributesOfItem(atPath: source.path)
        XCTAssertEqual(after[.size] as? NSNumber, attributes[.size] as? NSNumber)
        XCTAssertEqual(after[.modificationDate] as? Date, attributes[.modificationDate] as? Date)

        let project = try ProjectStore.load(url)
        let media = project.manifest.media
        print("IMPORT プロジェクト \(url.lastPathComponent)：\(projects(in: url).joined(separator: ", "))")
        print(String(format: "IMPORT 映像 %d×%d、%.2f 秒、%d fps、音声 %@、ずれ %.3f 秒", media.width, media.height, media.duration, media.fps, media.micFile ?? "なし", media.micOffset))
        let upright = CGRect(origin: .zero, size: sourceSize).applying(sourceTransform)
        XCTAssertEqual(Double(media.width), abs(upright.width), accuracy: 2)
        XCTAssertEqual(Double(media.height), abs(upright.height), accuracy: 2)
        XCTAssertEqual(media.duration, sourceRange.duration.seconds, accuracy: 0.1)
        XCTAssertTrue(media.isImported)
        XCTAssertEqual(media.micFile != nil, !sourceAudioTracks.isEmpty)
        if let micURL = project.micURL {
            let samples = try await AudioLoader.loadMono(url: micURL, sampleRate: 16_000)
            print(String(format: "IMPORT 音声 %.2f 秒、大きさ（実効値）%.4f", Double(samples.count) / 16_000, rms(samples)))
            XCTAssertEqual(Double(samples.count) / 16_000, media.duration, accuracy: 0.5)
        }

        // 手動のズームと字幕を足して、書き出す
        var manifest = project.manifest
        let middle = media.duration / 2
        manifest.zoom.segments = [ZoomSegment(start: max(0, middle - 1), end: min(media.duration, middle + 1), scale: 2, centerX: 0.3, centerY: 0.3, auto: false, follow: false)]
        manifest.captions.segments = [CaptionSegment(start: 0, end: media.duration, text: "読み込んだ動画の字幕")]
        manifest.canvas.padding = 0.06
        manifest.canvas.cornerRadius = 0.02
        manifest.export.resolution = .p720
        try ProjectStore.saveManifest(manifest, to: url)
        let edited = try ProjectStore.load(url)
        XCTAssertEqual(edited.manifest, manifest)

        let out = root.appendingPathComponent("export.mp4")
        let exportStarted = Date()
        try await Exporter().export(project: edited, to: out) { _ in }
        let exported = AVURLAsset(url: out)
        let duration = try await exported.load(.duration).seconds
        let exportedAudio = try await exported.loadTracks(withMediaType: .audio)
        print(String(format: "IMPORT 書き出し %.2f 秒かかった。長さ %.2f 秒、音声トラック %d", Date().timeIntervalSince(exportStarted), duration, exportedAudio.count))
        XCTAssertEqual(duration, media.duration, accuracy: 0.2)
        XCTAssertEqual(exportedAudio.count, sourceAudioTracks.isEmpty ? 0 : 1)

        // 目で確かめるためのコマ（元の動画、写した映像、書き出した動画の、同じ時刻。ズームの外と中）
        if env["KATSUBEN_TEST_OUT"] != nil {
            for (label, t) in [("a", min(1, media.duration / 4)), ("b", middle)] {
                for (name, file, upright) in [("source", source, true), ("screen", project.screenURL, false), ("export", out, true)] {
                    let image = try await frame(file, at: t, applyingTransform: upright)
                    let rep = NSBitmapImageRep(cgImage: image)
                    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent("frame-\(label)-\(name).png"))
                }
            }
            print("IMPORT 出力先 \(root.path)")
        }
    }

    // MARK: - 回転の指定がある動画、AAC でない音声、音声の無い動画

    func testImportRotatedVideoWithPCMAudio() async throws {
        let root = try makeRoot()
        let source = root.appendingPathComponent("phone.mov")
        // 記録は横長（640×360）。再生するときに 90 度回して、縦長で見せる動画
        try await makeVideo(url: source, type: .mov, width: 640, height: 360, seconds: 1.5, fps: 30, sound: .pcm, transform: CGAffineTransform(rotationAngle: .pi / 2))
        let url = try await VideoImporter.importVideo(from: source, into: root.appendingPathComponent("projects"))
        let project = try ProjectStore.load(url)

        // 縦長の映像として読み込まれている
        XCTAssertEqual(project.manifest.media.width, 360)
        XCTAssertEqual(project.manifest.media.height, 640)
        XCTAssertEqual(project.manifest.media.duration, 1.5, accuracy: 0.1)
        let screen = AVURLAsset(url: project.screenURL)
        let screenTracks = try await screen.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(screenTracks.first)
        let (transform, size) = try await track.load(.preferredTransform, .naturalSize)
        XCTAssertTrue(transform.isIdentity)
        XCTAssertEqual(size, CGSize(width: 360, height: 640))
        // 向きを直した映像になっている：記録されたままのコマが、元の動画を再生したときのコマと同じ向き
        let played = try await frame(source, at: 0.5, applyingTransform: true)
        let stored = try await frame(project.screenURL, at: 0.5, applyingTransform: false)
        let expected = try XCTUnwrap(marker(in: played))
        let actual = try XCTUnwrap(marker(in: stored))
        XCTAssertEqual(actual.x, expected.x, accuracy: 0.03)
        XCTAssertEqual(actual.y, expected.y, accuracy: 0.03)

        // PCM の音声は AAC に変換して入る
        let micURL = try XCTUnwrap(project.micURL)
        let micTracks = try await AVURLAsset(url: micURL).loadTracks(withMediaType: .audio)
        let formats = try await XCTUnwrap(micTracks.first).load(.formatDescriptions)
        XCTAssertEqual(formats.map { CMFormatDescriptionGetMediaSubType($0) }, [kAudioFormatMPEG4AAC])
        let micLevel = rms(try await AudioLoader.loadMono(url: micURL, sampleRate: 16_000))
        XCTAssertGreaterThan(micLevel, 0.05)

        // 書き出せる
        var manifest = project.manifest
        manifest.export.resolution = .p720
        let out = root.appendingPathComponent("export.mp4")
        try await Exporter().export(project: Project(url: url, manifest: manifest, events: project.events), to: out) { _ in }
        let exportedTracks = try await AVURLAsset(url: out).loadTracks(withMediaType: .video)
        let exportedSize = try await XCTUnwrap(exportedTracks.first).load(.naturalSize)
        XCTAssertEqual(exportedSize, CGSize(width: 720, height: 1280))
    }

    func testImportVideoWithoutAudio() async throws {
        let root = try makeRoot()
        let source = root.appendingPathComponent("silent.mov")
        try await makeVideo(url: source, type: .mov, width: 320, height: 240, seconds: 1, fps: 60, sound: .none)
        let url = try await VideoImporter.importVideo(from: source, into: root.appendingPathComponent("projects"))
        let project = try ProjectStore.load(url)
        XCTAssertEqual(projects(in: url), ["project.json", "screen.mov"])
        XCTAssertNil(project.manifest.media.micFile)
        XCTAssertEqual(project.manifest.media.fps, 60)
        XCTAssertEqual(project.manifest.export.fps, 60)
        XCTAssertNil(VoiceLevels.key(for: project.manifest))

        let out = root.appendingPathComponent("export.mp4")
        try await Exporter().export(project: project, to: out) { _ in }
        let exported = AVURLAsset(url: out)
        let duration = try await exported.load(.duration).seconds
        XCTAssertEqual(duration, 1, accuracy: 0.15)
        let audio = try await exported.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
    }

    // MARK: - 読めないファイル

    func testImportRejectsUnreadableFiles() async throws {
        let root = try makeRoot()
        let parent = root.appendingPathComponent("projects", isDirectory: true)

        /// 読み込みが VideoImportError で失敗し、作りかけのプロジェクトが残らないことを確かめる
        func expectFailure(_ source: URL, file: StaticString = #filePath, line: UInt = #line) async -> VideoImportError? {
            var failure: VideoImportError?
            do {
                let url = try await VideoImporter.importVideo(from: source, into: parent)
                XCTFail("読み込めてしまった: \(url.path)", file: file, line: line)
            } catch let error as VideoImportError {
                failure = error
                XCTAssertFalse((error.errorDescription ?? "").isEmpty, file: file, line: line)
                XCTAssertTrue((error.errorDescription ?? "").contains(source.lastPathComponent), file: file, line: line)
            } catch {
                XCTFail("想定していないエラー: \(error)", file: file, line: line)
            }
            XCTAssertEqual(projects(in: parent), [], file: file, line: line)
            return failure
        }

        // 中身が動画でないファイル
        let broken = root.appendingPathComponent("broken.mp4")
        try Data("これは動画ではない".utf8).write(to: broken)
        let brokenFailure = await expectFailure(broken)
        if case .unreadable = brokenFailure {} else { XCTFail("\(String(describing: brokenFailure))") }

        // 途中で切れた動画（先頭の 2000 バイトだけ）
        let whole = root.appendingPathComponent("whole.mp4")
        try await makeVideo(url: whole, type: .mp4, width: 320, height: 240, seconds: 1, fps: 30, sound: .aac)
        let cut = root.appendingPathComponent("cut.mp4")
        try Data(try Data(contentsOf: whole).prefix(2000)).write(to: cut)
        _ = await expectFailure(cut)

        // 無いファイル
        _ = await expectFailure(root.appendingPathComponent("missing.mov"))

        // 映像トラックの無いファイル（音声だけ）
        try await makeVideo(url: whole, type: .mp4, width: 320, height: 240, seconds: 1, fps: 30, sound: .aac)
        let audioOnly = root.appendingPathComponent("audio-only.mov")
        let composition = AVMutableComposition()
        let wholeAsset = AVURLAsset(url: whole)
        let wholeAudio = try await wholeAsset.loadTracks(withMediaType: .audio)
        let sourceTrack = try XCTUnwrap(wholeAudio.first)
        let range = try await sourceTrack.load(.timeRange)
        try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
            .insertTimeRange(range, of: sourceTrack, at: .zero)
        let session = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await session.export(to: audioOnly, as: .mov)
        let audioOnlyFailure = await expectFailure(audioOnly)
        XCTAssertEqual(audioOnlyFailure, .noVideo("audio-only.mov"))

        // エラーの文言は、日本語と英語の両方がある
        let previous = LanguageSettings.current
        defer { LanguageSettings.shared.override(previous) }
        for error in [VideoImportError.unreadable("a.mov", "x"), .noVideo("a.mov"), .protected("a.mov"), .undecodable("a.mov"), .empty("a.mov"), .audioFailed("a.mov", "x")] {
            LanguageSettings.shared.override(.ja)
            let ja = try XCTUnwrap(error.errorDescription)
            LanguageSettings.shared.override(.en)
            let en = try XCTUnwrap(error.errorDescription)
            XCTAssertNotEqual(ja, en)
            XCTAssertTrue(en.allSatisfy { $0.isASCII }, en)
        }
    }

    // MARK: - 途中でやめる

    func testImportCancel() async throws {
        let root = try makeRoot()
        let parent = root.appendingPathComponent("projects", isDirectory: true)
        let source = root.appendingPathComponent("long.mov")
        // 向きを直す（映像を作り直す）ので、読み込みに時間がかかる動画
        try await makeVideo(url: source, type: .mov, width: 640, height: 360, seconds: 8, fps: 30, sound: .aac, transform: CGAffineTransform(rotationAngle: .pi / 2))
        let before = try Data(contentsOf: source)

        // 始める前にやめた：何も作らない
        let early = Task { try await VideoImporter.importVideo(from: source, into: parent) }
        early.cancel()
        do {
            _ = try await early.value
            XCTFail("やめたのに読み込めた")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(projects(in: parent), [])

        // 写している途中でやめた：作りかけのフォルダを残さない。
        // （やめる前に写し終えることもある。そのときは、開けるプロジェクトができている）
        final class Holder: @unchecked Sendable {
            var task: Task<URL, Error>?
        }
        let holder = Holder()
        let recorder = Recorder()
        recorder.onFirst = { holder.task?.cancel() }
        let task = Task { try await VideoImporter.importVideo(from: source, into: parent) { recorder.add($0) } }
        holder.task = task
        do {
            let url = try await task.value
            XCTAssertNoThrow(try ProjectStore.load(url))
            XCTAssertEqual(projects(in: parent), [url.lastPathComponent])
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
            XCTAssertEqual(projects(in: parent), [])
        }
        XCTAssertEqual(try Data(contentsOf: source), before)
    }

    // MARK: - 名前・フレームレート・保存形式

    func testImportNamingAndFrameRate() throws {
        XCTAssertEqual(VideoImporter.projectName(for: URL(fileURLWithPath: "/tmp/画面収録 2026-12-05.mov")), "画面収録 2026-12-05")
        XCTAssertEqual(VideoImporter.projectName(for: URL(fileURLWithPath: "/tmp/a.b.mp4")), "a.b")
        // 見えないフォルダになる名前、空の名前は、日時の名前にする
        XCTAssertEqual(VideoImporter.projectName(for: URL(fileURLWithPath: "/tmp/.mov")), ProjectStore.defaultName())
        XCTAssertFalse(VideoImporter.projectName(for: URL(fileURLWithPath: "/tmp/.hidden.mov")).hasPrefix("."))
        // 長い名前は切る
        XCTAssertEqual(VideoImporter.projectName(for: URL(fileURLWithPath: "/tmp/" + String(repeating: "あ", count: 200) + ".mov")).count, 80)

        XCTAssertEqual(VideoImporter.frameRate(for: 60), 60)
        XCTAssertEqual(VideoImporter.frameRate(for: 59.94), 60)
        XCTAssertEqual(VideoImporter.frameRate(for: 50), 60)
        XCTAssertEqual(VideoImporter.frameRate(for: 30), 30)
        XCTAssertEqual(VideoImporter.frameRate(for: 29.97), 30)
        XCTAssertEqual(VideoImporter.frameRate(for: 25), 30)
        XCTAssertEqual(VideoImporter.frameRate(for: 24), 24)
        XCTAssertEqual(VideoImporter.frameRate(for: 23.976), 24)
        // 動きの無いあいだコマを省いた録画（平均のコマ数が小さい）、読めない値
        XCTAssertEqual(VideoImporter.frameRate(for: 7.3), 30)
        XCTAssertEqual(VideoImporter.frameRate(for: 0), 30)
        XCTAssertEqual(VideoImporter.frameRate(for: .nan), 30)
        XCTAssertEqual(VideoImporter.frameRate(for: .infinity), 30)

        // 以前のプロジェクト（読み込みの印が無い）は、録画したものとして読む。印は、無ければ書かない
        let old = #"{"screenFile":"screen.mov","eventsFile":"events.json","width":100,"height":100,"duration":1,"fps":60,"micOffset":0,"cameraOffset":0,"hasSystemAudio":false,"sourceTitle":""}"#
        let decoded = try JSONDecoder().decode(MediaInfo.self, from: Data(old.utf8))
        XCTAssertNil(decoded.imported)
        XCTAssertFalse(decoded.isImported)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self).contains("imported"))
        var media = MediaInfo()
        media.imported = true
        let again = try JSONDecoder().decode(MediaInfo.self, from: try JSONEncoder().encode(media))
        XCTAssertTrue(again.isImported)
        XCTAssertEqual(again, media)

        XCTAssertTrue(RecordedEvents().isEmpty)
        XCTAssertFalse(RecordedEvents(keys: [KeyEvent(t: 0, key: "A", modifiers: [], special: false)]).isEmpty)
    }
}

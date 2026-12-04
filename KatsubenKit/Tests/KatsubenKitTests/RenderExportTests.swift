import AppKit
import AVFoundation
import CoreImage
import XCTest
@testable import KatsubenKit

final class RenderExportTests: XCTestCase {
    /// 単色＋動く四角の映像ファイルを作る
    private func makeMovie(url: URL, width: Int, height: Int, seconds: Double, fps: Int, hue: CGFloat, withAudio: Bool) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        // リアルタイム扱いにして、映像と音声が互いの到着を待ち合わないようにする
        input.expectsMediaDataInRealTime = true
        writer.add(input)

        var audioInput: AVAssetWriterInput?
        if withAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
            ])
            a.expectsMediaDataInRealTime = true
            writer.add(a)
            audioInput = a
        }
        XCTAssertTrue(writer.startWriting())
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
            ctx.setFillColor(NSColor(hue: hue, saturation: 0.25, brightness: 0.95, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            // 格子（ズームの効き具合が見えるように）
            ctx.setStrokeColor(NSColor(white: 0, alpha: 0.25).cgColor)
            ctx.setLineWidth(2)
            for gx in stride(from: 0, through: width, by: width / 8) {
                ctx.move(to: CGPoint(x: gx, y: 0)); ctx.addLine(to: CGPoint(x: gx, y: height))
            }
            for gy in stride(from: 0, through: height, by: height / 8) {
                ctx.move(to: CGPoint(x: 0, y: gy)); ctx.addLine(to: CGPoint(x: width, y: gy))
            }
            ctx.strokePath()
            // 左上に目印（上下が正しいか確かめる）
            ctx.setFillColor(NSColor.red.cgColor)
            ctx.fill(CGRect(x: 20, y: height - 80, width: 60, height: 60))
            let p = CGFloat(i) / CGFloat(max(1, frames - 1))
            ctx.setFillColor(NSColor.blue.cgColor)
            ctx.fill(CGRect(x: 40 + p * CGFloat(width - 160), y: CGFloat(height) / 2 - 40, width: 80, height: 80))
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

    func testExportSyntheticProject() async throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] ?? NSTemporaryDirectory())
            .appendingPathComponent("katsuben-test", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        let dir = root.appendingPathComponent("sample.katsuben", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        try await makeMovie(url: dir.appendingPathComponent("screen.mov"), width: 1600, height: 1000, seconds: 4, fps: 30, hue: 0.55, withAudio: true)
        try await makeMovie(url: dir.appendingPathComponent("camera.mov"), width: 640, height: 480, seconds: 3.5, fps: 30, hue: 0.08, withAudio: false)

        var events = RecordedEvents()
        // 0〜1 秒は右へ移動、1〜3 秒は (0.75, 0.3) 付近にとどまる、最後に左下へ
        for i in 0...30 { events.mouse.append(MouseSample(t: Double(i) / 30, x: 0.2 + 0.55 * Double(i) / 30, y: 0.3)) }
        events.mouse.append(MouseSample(t: 3.0, x: 0.3, y: 0.8))
        events.mouse.append(MouseSample(t: 3.2, x: 0.1, y: 0.9))
        events.clicks = [ClickEvent(t: 1.9, x: 0.75, y: 0.3, button: 0)]
        events.keys = [
            KeyEvent(t: 1.6, key: "S", modifiers: ["⌘"], special: false),
            KeyEvent(t: 1.8, key: "P", modifiers: ["⇧", "⌘"], special: false),
        ]

        var manifest = ProjectManifest()
        manifest.name = "sample"
        // 保存形式は秒までなので、端数のない日時にして読み直しと比べる
        manifest.createdAt = Date(timeIntervalSince1970: 1_800_000_000)
        manifest.media.width = 1600
        manifest.media.height = 1000
        manifest.media.duration = 4
        manifest.media.fps = 30
        manifest.media.cameraFile = "camera.mov"
        manifest.media.cameraOffset = 0.25
        manifest.media.hasSystemAudio = true
        manifest.export.fps = 30
        manifest.export.resolution = .p720
        manifest.captions.segments = [CaptionSegment(start: 1.0, end: 3.0, text: "これは字幕のテスト。ズームとワイプも確認する")]
        manifest.credit.customText = "VOICEVOX:テスト"
        manifest.zoom.segments = AutoZoom.generate(events: events, duration: 4, params: manifest.zoom.auto, transition: manifest.zoom.transition)

        // とどまった区間にズームが 1 つできている
        XCTAssertEqual(manifest.zoom.segments.count, 1)
        let seg = try XCTUnwrap(manifest.zoom.segments.first)
        XCTAssertEqual(seg.centerX, 0.75, accuracy: 0.03)
        XCTAssertEqual(seg.centerY, 0.3, accuracy: 0.03)
        XCTAssertEqual(seg.start, 1.0, accuracy: 0.3)
        XCTAssertEqual(seg.end, 3.0, accuracy: 0.05)

        try ProjectStore.saveEvents(events, to: dir)
        try ProjectStore.saveManifest(manifest, to: dir)

        // 保存したものを読み直して書き出す
        let project = try ProjectStore.load(dir)
        XCTAssertEqual(project.manifest, manifest)
        XCTAssertEqual(project.events, events)

        // カメラが時間軸に載っている
        let box = RenderStateBox(RenderState(manifest: project.manifest, events: project.events))
        let built = try await CompositionBuilder.build(project: project, box: box, canvas: project.manifest.canvasSize(), fps: 30)
        let instruction = try XCTUnwrap(built.videoComposition.instructions.first as? KatsubenInstruction)
        let cameraID = try XCTUnwrap(instruction.cameraTrackID)
        let cameraTrack = try XCTUnwrap(built.asset.track(withTrackID: cameraID))
        // 先頭に 0.25 秒の空白、その後ろに映像
        XCTAssertEqual(cameraTrack.segments.count, 2)
        let lead = try XCTUnwrap(cameraTrack.segments.first)
        XCTAssertTrue(lead.isEmpty)
        XCTAssertEqual(lead.timeMapping.target.duration.seconds, 0.25, accuracy: 0.01)
        XCTAssertEqual(cameraTrack.timeRange.end.seconds, 3.75, accuracy: 0.05)

        let out = root.appendingPathComponent("export.mp4")
        let exporter = Exporter()
        try await exporter.export(project: project, to: out) { _ in }

        let asset = AVURLAsset(url: out)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 4.0, accuracy: 0.15)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(videoTracks.first)
        let size = try await video.load(.naturalSize)
        XCTAssertEqual(size.height, 720)
        XCTAssertEqual(size.width, 1152)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
        print("EXPORTED: \(out.path)")
    }

    func testZoomTimeline() {
        let a = ZoomSegment(start: 1, end: 3, scale: 2, centerX: 0.9, centerY: 0.1, auto: false)
        let b = ZoomSegment(start: 3, end: 5, scale: 3, centerX: 0.2, centerY: 0.8, auto: false)
        let timeline = ZoomTimeline(segments: [b, a], transition: 0.5)
        XCTAssertEqual(timeline.state(at: 0.5), .identity)
        XCTAssertEqual(timeline.state(at: 2).scale, 2, accuracy: 1e-9)
        // つながった区間の境目では引かない
        XCTAssertEqual(timeline.state(at: 2.9).scale, 2, accuracy: 1e-9)
        XCTAssertGreaterThan(timeline.state(at: 3.25).scale, 2)
        XCTAssertEqual(timeline.state(at: 4).scale, 3, accuracy: 1e-9)
        XCTAssertEqual(timeline.state(at: 5.5), .identity)
        // 端に寄ったズームでも、映す範囲は画面内に収まる
        let crop = timeline.state(at: 2).cropRect
        XCTAssertEqual(crop.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(crop.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(crop.width, 0.5, accuracy: 1e-9)
    }

    func testVoiceTerms() {
        XCTAssertEqual(VoicevoxCredit.characterName(fromDisplayName: "ずんだもん（ノーマル）"), "ずんだもん")
        XCTAssertEqual(VoicevoxCredit.characterName(fromDisplayName: "四国めたん"), "四国めたん")

        var voice = VoiceSettings()
        XCTAssertEqual(voice.engine, .voicevox)
        XCTAssertEqual(voice.terms.credit, "VOICEVOX:ずんだもん")
        XCTAssertEqual(voice.terms.level, .creditRequired)
        XCTAssertFalse(voice.usesCharacterVoice)

        voice.voicevoxSpeakerName = "もち子さん（ノーマル）"
        XCTAssertEqual(voice.terms.credit, "VOICEVOX:もち子(cv 明日葉よもぎ)")

        voice.engine = .qwen
        XCTAssertNil(voice.terms.credit)
        XCTAssertEqual(voice.terms.level, .info)

        // 外したエンジン（macOS 標準音声）が保存されたプロジェクトは、既定のエンジンで開く
        let old = try? JSONDecoder().decode([VoiceEngineKind].self, from: Data(#"["system","qwen"]"#.utf8))
        XCTAssertEqual(old, [.voicevox, .qwen])

        voice.mode = .character
        voice.clips = [VoiceClip(captionID: UUID(), file: "a.wav", duration: 1, text: "a", signature: voice.signature)]
        XCTAssertTrue(voice.usesCharacterVoice)
    }

    func testCreditInVideo() {
        var manifest = ProjectManifest()
        manifest.media.duration = 20
        // 既定：入れる設定だが、キャラクターの声を使っていなければ何も入らない
        XCTAssertTrue(manifest.credit.enabled)
        XCTAssertNil(manifest.creditText)

        manifest.voice.mode = .character
        manifest.voice.clips = [VoiceClip(captionID: UUID(), file: "a.wav", duration: 1, text: "a", signature: manifest.voice.signature)]
        XCTAssertEqual(manifest.creditText, "VOICEVOX:ずんだもん")

        // トグルを切ると入らない
        manifest.credit.enabled = false
        XCTAssertNil(manifest.creditText)
        manifest.credit.enabled = true

        // クレジットが要らない声では入らない。自分で文面を書けば入る
        manifest.voice.engine = .qwen
        XCTAssertNil(manifest.creditText)
        manifest.credit.customText = "  音声：Qwen3-TTS  "
        XCTAssertEqual(manifest.creditText, "音声：Qwen3-TTS")

        // 出す時間
        var credit = CreditSettings()
        XCTAssertEqual(credit.opacity(at: 10, start: 0, end: 20), 1)
        credit.timing = .start
        XCTAssertEqual(credit.opacity(at: 0, start: 0, end: 20), 1)
        XCTAssertEqual(credit.opacity(at: 4.5, start: 0, end: 20), 1)
        XCTAssertEqual(credit.opacity(at: 4.8, start: 0, end: 20), 0.5, accuracy: 0.01)
        XCTAssertEqual(credit.opacity(at: 6, start: 0, end: 20), 0)
        credit.timing = .end
        XCTAssertEqual(credit.opacity(at: 10, start: 0, end: 20), 0)
        XCTAssertEqual(credit.opacity(at: 15.2, start: 0, end: 20), 0.5, accuracy: 0.01)
        XCTAssertEqual(credit.opacity(at: 20, start: 0, end: 20), 1)

        // 設定の節が無い古いプロジェクトも開ける
        let old = #"{"media":{"width":100,"height":100,"duration":1,"fps":60,"hasSystemAudio":false,"sourceTitle":""}}"#
        if let decoded = try? JSONDecoder().decode(ProjectManifest.self, from: Data(old.utf8)) {
            XCTAssertEqual(decoded.credit, CreditSettings())
        }
    }

    func testBundledLicenseDocuments() throws {
        for name in ["THIRD_PARTY_NOTICES.md", "ArgmaxOSS-LICENSE.txt", "ArgmaxOSS-NOTICES.txt"] {
            XCTAssertFalse(KatsubenResources.text(named: name).isEmpty, name)
        }
    }

    /// CIImage を 8bit RGBA の画素にする
    private func pixels(_ image: CIImage, size: CGSize) -> (data: [UInt8], width: Int, height: Int) {
        let w = Int(size.width), h = Int(size.height)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        KatsubenCompositor.context.render(
            image, toBitmap: &data, rowBytes: w * 4, bounds: CGRect(origin: .zero, size: size),
            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        return (data, w, h)
    }

    private func writePNG(_ image: CIImage, size: CGSize, to url: URL) throws {
        let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: CGRect(origin: .zero, size: size)))
        let rep = NSBitmapImageRep(cgImage: cg)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    func testCutoutWipe() throws {
        // 既定は図形（円）。古いプロジェクトの値もそのまま読める
        XCTAssertEqual(CameraSettings().shape, .circle)
        let saved = try JSONEncoder().encode(CameraSettings())
        XCTAssertEqual(try JSONDecoder().decode(CameraSettings.self, from: saved), CameraSettings())

        var settings = CameraSettings()
        settings.shape = .cutout
        settings.size = 0.5
        settings.margin = 0.05
        let canvas = CGSize(width: 1280, height: 720)
        let camera = CGSize(width: 1920, height: 1080)

        // 高さが size、幅はカメラの縦横比。下の位置では画面の下端に付く
        settings.anchor = .bottomRight
        var rect = FrameRenderer.cutoutRect(settings: settings, cameraSize: camera, unit: 720, canvas: canvas)
        XCTAssertEqual(rect, CGRect(x: 1280 - 36 - 640, y: 0, width: 640, height: 360))
        settings.anchor = .bottomCenter
        rect = FrameRenderer.cutoutRect(settings: settings, cameraSize: camera, unit: 720, canvas: canvas)
        XCTAssertEqual(rect, CGRect(x: 320, y: 0, width: 640, height: 360))
        // 上の位置では、端からの距離だけ離す
        settings.anchor = .topLeft
        rect = FrameRenderer.cutoutRect(settings: settings, cameraSize: camera, unit: 720, canvas: canvas)
        XCTAssertEqual(rect, CGRect(x: 36, y: 720 - 36 - 360, width: 640, height: 360))

        // 人物の範囲があれば、それが基準になる：範囲の高さが size、範囲の端が画面の端に合う。
        // 映像の枠そのものは、画面の外へはみ出してよい
        settings.personBox = PersonBox(x: 0.25, y: 0.1, width: 0.5, height: 0.9)
        settings.mirrored = false
        settings.anchor = .bottomRight
        settings.margin = 0
        rect = FrameRenderer.cutoutRect(settings: settings, cameraSize: camera, unit: 720, canvas: canvas)
        // 人物の範囲の高さ = 枠の高さ × 0.9 = 360
        XCTAssertEqual(rect.height * 0.9, 360, accuracy: 1)
        // 人物の範囲の右端（枠の 75% の位置）が、画面の右端
        XCTAssertEqual(rect.minX + rect.width * 0.75, 1280, accuracy: 1.5)
        // 人物の範囲の下端（枠の下端）が、画面の下端
        XCTAssertEqual(rect.minY, 0, accuracy: 1)
        XCTAssertGreaterThan(rect.maxX, 1280)
        // 鏡にすると、範囲も左右が入れ替わる（左から 25% → 右から 25%）
        settings.mirrored = true
        settings.anchor = .bottomLeft
        rect = FrameRenderer.cutoutRect(settings: settings, cameraSize: camera, unit: 720, canvas: canvas)
        XCTAssertEqual(rect.minX + rect.width * 0.25, 0, accuracy: 1.5)
        // マイナスの距離で、画面の外へ出せる
        settings.margin = -0.1
        rect = FrameRenderer.cutoutRect(settings: settings, cameraSize: camera, unit: 720, canvas: canvas)
        XCTAssertEqual(rect.minX + rect.width * 0.25, -72, accuracy: 1.5)
        settings.personBox = nil
        settings.margin = 0.05
        settings.mirrored = CameraSettings().mirrored

        // 何枚かの範囲から、ふだんの範囲を決める。大きく外れた 1 枚には引っぱられない
        var boxes = (0..<20).map { _ in PersonBox(x: 0.3, y: 0.2, width: 0.4, height: 0.8) }
        boxes.append(PersonBox(x: 0, y: 0, width: 1, height: 1))
        let typical = try XCTUnwrap(PersonBoxAnalyzer.typical(boxes))
        XCTAssertEqual(typical.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(typical.width, 0.4, accuracy: 1e-9)
        XCTAssertEqual(typical.y, 0.2, accuracy: 1e-9)
        XCTAssertNil(PersonBoxAnalyzer.typical([]))
        // 人物の範囲が無い古い設定も読める
        XCTAssertNil(try JSONDecoder().decode(CameraSettings.self, from: saved).personBox)

        // 人物が映っていないカメラ映像では、何も描かれない（四角い映像が出てこない）
        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 1
        manifest.canvas.padding = 0
        manifest.keys.enabled = false
        manifest.camera = settings
        manifest.camera.anchor = .bottomRight
        let state = RenderState(manifest: manifest, events: RecordedEvents())
        let screen = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(origin: .zero, size: canvas))
        let empty = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: camera))
        let renderer = FrameRenderer()
        let image = renderer.render(screen: screen, camera: empty, time: 0, state: state, canvas: canvas)
        let p = pixels(image, size: canvas)
        // 切り抜きの置き場所の中央（下から 180px、右から 36+320px）。画素は上から並ぶ
        let i = ((p.height - 1 - 180) * p.width + (p.width - 36 - 320)) * 4
        XCTAssertLessThan(p.data[i], 40, "人物がいないのにカメラ映像（赤）が出ている")
        XCTAssertGreaterThan(p.data[i + 2], 200)

        // 図形のワイプでは、同じ映像がそのまま出る
        manifest.camera.shape = .square
        let boxed = renderer.render(screen: screen, camera: empty, time: 0, state: RenderState(manifest: manifest, events: RecordedEvents()), canvas: canvas)
        let q = pixels(boxed, size: canvas)
        let d = 360, m = 36
        let j = ((q.height - 1 - (m + d / 2)) * q.width + (q.width - m - d / 2)) * 4
        XCTAssertGreaterThan(q.data[j], 200)
    }

    /// 実際の録画で切り抜きを確かめる。KATSUBEN_TEST_PROJECT にプロジェクトのパスを入れたときだけ動く。
    /// プロジェクトは読むだけで、書き換えない
    func testCutoutOnRealProject() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["KATSUBEN_TEST_PROJECT"], let outPath = env["KATSUBEN_TEST_OUT"] else {
            throw XCTSkip("KATSUBEN_TEST_PROJECT と KATSUBEN_TEST_OUT が無い")
        }
        let project = try ProjectStore.load(URL(fileURLWithPath: path))
        let cameraURL = try XCTUnwrap(project.cameraURL, "カメラ映像が無い録画")
        let canvas = project.manifest.canvasSize()

        func frame(_ url: URL, at seconds: Double) async throws -> CIImage {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let cg = try await generator.image(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600)).image
            return CIImage(cgImage: cg)
        }

        let measureStart = Date()
        let box = await PersonBoxAnalyzer.analyze(cameraURL: cameraURL)
        print("PERSON BOX: \(String(describing: box)) in \(Int(Date().timeIntervalSince(measureStart) * 1000)) ms")
        XCTAssertNotNil(box, "カメラ映像に人物が見つからない")

        let renderer = FrameRenderer()
        let times = [0.2, 0.5, 0.8].map { project.manifest.media.duration * $0 }
        for (n, t) in times.enumerated() {
            let screen = try await frame(project.screenURL, at: t)
            let camera = try await frame(cameraURL, at: t - project.manifest.media.cameraOffset)
            for (name, anchor, size) in [("bottom", OverlayAnchor.bottomRight, 0.5), ("left", OverlayAnchor.bottomLeft, 0.4), ("top", OverlayAnchor.topLeft, 0.35)] {
                var manifest = project.manifest
                manifest.camera.enabled = true
                manifest.camera.shape = .cutout
                manifest.camera.anchor = anchor
                manifest.camera.size = size
                manifest.camera.margin = 0
                manifest.camera.personBox = box
                let state = RenderState(manifest: manifest, events: project.events)
                let image = renderer.render(screen: screen, camera: camera, time: t, state: state, canvas: canvas)
                let started = Date()
                try writePNG(image, size: canvas, to: URL(fileURLWithPath: outPath).appendingPathComponent("cutout-\(n)-\(name).png"))
                print("CUTOUT \(n) \(name): \(Int(Date().timeIntervalSince(started) * 1000)) ms, canvas \(Int(canvas.width))x\(Int(canvas.height)), camera \(Int(camera.extent.width))x\(Int(camera.extent.height))")
            }
        }
    }

    /// 人物が写った画像 1 枚で、範囲の検出と配置を確かめる。KATSUBEN_TEST_IMAGE に画像のパスを入れたときだけ動く
    func testPersonBoxOnImage() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["KATSUBEN_TEST_IMAGE"], let outPath = env["KATSUBEN_TEST_OUT"] else {
            throw XCTSkip("KATSUBEN_TEST_IMAGE と KATSUBEN_TEST_OUT が無い")
        }
        let camera = try XCTUnwrap(CIImage(contentsOf: URL(fileURLWithPath: path)))
        let started = Date()
        let box = try XCTUnwrap(PersonBoxAnalyzer.box(in: camera), "画像に人物が見つからない")
        print("PERSON BOX: \(box) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")

        let canvas = CGSize(width: 1280, height: 720)
        let screen = CIImage(color: CIColor(red: 0.1, green: 0.2, blue: 0.5)).cropped(to: CGRect(origin: .zero, size: canvas))
        let renderer = FrameRenderer()
        for (name, anchor) in [("left", OverlayAnchor.bottomLeft), ("right", OverlayAnchor.bottomRight), ("top", OverlayAnchor.topRight)] {
            var manifest = ProjectManifest()
            manifest.media.width = 1280
            manifest.media.height = 720
            manifest.media.duration = 1
            manifest.canvas.padding = 0
            manifest.keys.enabled = false
            manifest.camera.shape = .cutout
            manifest.camera.mirrored = false
            manifest.camera.anchor = anchor
            manifest.camera.size = 0.6
            manifest.camera.margin = 0
            manifest.camera.personBox = box
            let state = RenderState(manifest: manifest, events: RecordedEvents())
            let image = renderer.render(screen: screen, camera: camera, time: 0, state: state, canvas: canvas)
            try writePNG(image, size: canvas, to: URL(fileURLWithPath: outPath).appendingPathComponent("personbox-\(name).png"))
        }
    }

    /// レーザーツールの分割と、クリップの選択
    func testSplitsAndClips() throws {
        var edits = EditSettings()
        // 0〜10 の録画を 3 と 6 で分割 → クリップは 0〜3 / 3〜6 / 6〜10
        XCTAssertTrue(edits.split(at: 6))
        XCTAssertTrue(edits.split(at: 3))
        XCTAssertEqual(edits.splits, [3, 6])
        // 既存の境目に近すぎる位置では分割しない
        XCTAssertFalse(edits.split(at: 3.05))
        XCTAssertEqual(edits.splits, [3, 6])

        var clip = try XCTUnwrap(edits.clip(at: 4, start: 0, end: 10))
        XCTAssertEqual(clip.range, 3...6)
        XCTAssertNil(clip.editID)
        clip = try XCTUnwrap(edits.clip(at: 8, start: 0, end: 9))
        XCTAssertEqual(clip.range, 6...9, "トリムの終了点がクリップの端になる")
        XCTAssertNil(edits.clip(at: 9.5, start: 0, end: 9), "トリムの外にクリップは無い")

        // 中央のクリップを削除 → 書き出しは 7 秒。分割位置は区間の端として残る
        edits.add(TimeEdit(start: 3, end: 6, kind: .cut))
        XCTAssertEqual(TimeMap(start: 0, end: 10, edits: edits.ranges).outputDuration, 7, accuracy: 1e-9)
        XCTAssertEqual(edits.splits, [3, 6])
        XCTAssertTrue(edits.visibleSplits(start: 0, end: 10).isEmpty, "区間の端にある分割位置は、区間の表示で足りる")
        clip = try XCTUnwrap(edits.clip(at: 4, start: 0, end: 10))
        XCTAssertEqual(clip.editID, edits.ranges[0].id)
        clip = try XCTUnwrap(edits.clip(at: 1, start: 0, end: 10))
        XCTAssertEqual(clip.range, 0...3)

        // 区間の中で分割すると、区間が 2 つになる（書き出しは変わらない）
        XCTAssertTrue(edits.split(at: 4.5))
        XCTAssertEqual(edits.ranges.map(\.start), [3, 4.5])
        XCTAssertEqual(edits.ranges.map(\.end), [4.5, 6])
        XCTAssertNotEqual(edits.ranges[0].id, edits.ranges[1].id)
        XCTAssertEqual(TimeMap(start: 0, end: 10, edits: edits.ranges).outputDuration, 7, accuracy: 1e-9)

        // 範囲をまとめて編集すると、内側の分割位置は消える
        var wide = EditSettings()
        wide.split(at: 2)
        wide.split(at: 5)
        wide.split(at: 8)
        wide.add(TimeEdit(start: 2, end: 8, kind: .speed, rate: 4))
        XCTAssertEqual(wide.splits, [2, 8])

        // 保存して読み直せる。分割位置が無い古いプロジェクトも読める
        let data = try JSONEncoder().encode(edits)
        XCTAssertEqual(try JSONDecoder().decode(EditSettings.self, from: data), edits)
        let old = try JSONDecoder().decode(EditSettings.self, from: Data(#"{"ranges":[]}"#.utf8))
        XCTAssertEqual(old, EditSettings())
    }

    /// 表示言語の切り替え
    func testLanguageSwitch() {
        let settings = LanguageSettings.shared
        let before = LanguageSettings.current
        defer { settings.override(before) }
        settings.override(.en)
        XCTAssertEqual(L("削除", "Delete"), "Delete")
        XCTAssertEqual(WipeShape.cutout.label, "Cutout")
        XCTAssertEqual(TimeEdit(start: 0, end: 1, kind: .cut).label, "Deleted")
        settings.override(.ja)
        XCTAssertEqual(L("削除", "Delete"), "削除")
        XCTAssertEqual(WipeShape.cutout.label, "切り抜き")
        XCTAssertEqual(OverlayAnchor.bottomRight.label, "右下")
    }

    func testTimeMap() throws {
        let edits = [
            TimeEdit(start: 2.5, end: 3.5, kind: .speed, rate: 2),
            TimeEdit(start: 1, end: 2, kind: .cut),
        ]
        let map = TimeMap(start: 0, end: 4, edits: edits)
        // 0〜1 そのまま、1〜2 カット、2〜2.5 そのまま、2.5〜3.5 を 2 倍速、3.5〜4 そのまま
        XCTAssertEqual(map.pieces.count, 4)
        XCTAssertEqual(map.outputDuration, 2.5, accuracy: 1e-9)
        XCTAssertEqual(map.output(source: 0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(map.output(source: 1.5), 1.0, accuracy: 1e-9)
        XCTAssertEqual(map.output(source: 2.25), 1.25, accuracy: 1e-9)
        XCTAssertEqual(map.output(source: 3.0), 1.75, accuracy: 1e-9)
        XCTAssertEqual(map.output(source: 9), 2.5, accuracy: 1e-9)
        XCTAssertEqual(map.source(output: 0.5), 0.5, accuracy: 1e-9)
        // カットの境目は、カットの後ろの先頭になる
        XCTAssertEqual(map.source(output: 1.0), 2.0, accuracy: 1e-9)
        XCTAssertEqual(map.source(output: 1.25), 2.25, accuracy: 1e-9)
        XCTAssertEqual(map.source(output: 1.75), 3.0, accuracy: 1e-9)
        XCTAssertEqual(map.source(output: 9), 4.0, accuracy: 1e-9)

        XCTAssertEqual(map.playback(at: 0.5), .play(rate: 1, until: 1))
        XCTAssertEqual(map.playback(at: 1.2), .skip(to: 2))
        XCTAssertEqual(map.playback(at: 3), .play(rate: 2, until: 3.5))
        XCTAssertEqual(map.playback(at: 4), .end)
        XCTAssertEqual(map.boundaries, [0, 1, 2, 2.5, 3.5, 4])

        // 字幕の時刻の読み替え。全部がカットの中なら消える
        XCTAssertNil(map.outputRange(start: 1.2, end: 1.8))
        let kept = try XCTUnwrap(map.outputRange(start: 0.5, end: 1.5))
        XCTAssertEqual(kept.start, 0.5, accuracy: 1e-9)
        XCTAssertEqual(kept.end, 1.0, accuracy: 1e-9)

        // トリムと組み合わせる
        let trimmed = TimeMap(start: 0.5, end: 3, edits: edits)
        XCTAssertEqual(trimmed.outputDuration, 1.25, accuracy: 1e-9)
        XCTAssertEqual(trimmed.source(output: 0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(trimmed.playback(at: 0.2), .skip(to: 0.5))

        // 編集が無ければ、そのまま
        let plain = TimeMap(start: 0, end: 4, edits: [])
        XCTAssertEqual(plain.outputDuration, 4)
        XCTAssertEqual(plain.source(output: 1.3), 1.3, accuracy: 1e-9)

        // 区間を重ねて足すと、新しい区間のぶんだけ古い区間が削られる
        var settings = EditSettings()
        settings.add(TimeEdit(start: 1, end: 3, kind: .cut))
        settings.add(TimeEdit(start: 2, end: 4, kind: .speed, rate: 4))
        XCTAssertEqual(settings.ranges.map(\.start), [1, 2])
        XCTAssertEqual(settings.ranges.map(\.end), [2, 4])
        XCTAssertEqual(settings.ranges.map(\.kind), [.cut, .speed])
        // またぐ区間は 2 つに分かれる
        settings.add(TimeEdit(start: 2.5, end: 3, kind: .cut))
        XCTAssertEqual(settings.ranges.map(\.start), [1, 2, 2.5, 3])
        XCTAssertEqual(settings.ranges.map(\.kind), [.cut, .speed, .cut, .speed])
        XCTAssertEqual(Set(settings.ranges.map(\.id)).count, 4)

        // 編集の節が無い古いプロジェクトも開ける
        let old = #"{"media":{"width":100,"height":100,"duration":1,"fps":60,"hasSystemAudio":false,"sourceTitle":""}}"#
        if let decoded = try? JSONDecoder().decode(ProjectManifest.self, from: Data(old.utf8)) {
            XCTAssertEqual(decoded.edits, EditSettings())
        }
    }

    /// カットと早送りを入れて書き出し、動く青い四角の位置で、どの時刻の映像が出ているかを確かめる
    func testExportWithCutAndSpeed() async throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] ?? NSTemporaryDirectory())
            .appendingPathComponent("katsuben-test-edits", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        let dir = root.appendingPathComponent("edits.katsuben", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try await makeMovie(url: dir.appendingPathComponent("screen.mov"), width: 1600, height: 1000, seconds: 4, fps: 30, hue: 0.3, withAudio: true)

        var manifest = ProjectManifest()
        manifest.name = "edits"
        manifest.media.width = 1600
        manifest.media.height = 1000
        manifest.media.duration = 4
        manifest.media.fps = 30
        manifest.media.hasSystemAudio = true
        manifest.canvas.padding = 0
        manifest.keys.enabled = false
        manifest.export.fps = 30
        manifest.export.resolution = .p720
        manifest.edits.add(TimeEdit(start: 1, end: 2, kind: .cut))
        manifest.edits.add(TimeEdit(start: 2.5, end: 3.5, kind: .speed, rate: 2))
        try ProjectStore.saveEvents(RecordedEvents(), to: dir)
        try ProjectStore.saveManifest(manifest, to: dir)
        let project = try ProjectStore.load(dir)
        XCTAssertEqual(project.manifest.edits, manifest.edits)

        let out = root.appendingPathComponent("edits.mp4")
        try await Exporter().export(project: project, to: out) { _ in }

        let asset = AVURLAsset(url: out)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2.5, accuracy: 0.12)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        /// 青い四角の中心の x（0...1）
        func blueCenter(at seconds: Double) async throws -> Double {
            let cg = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            let p = pixels(CIImage(cgImage: cg), size: CGSize(width: cg.width, height: cg.height))
            let row = p.height / 2
            var sum = 0, count = 0
            for x in 0..<p.width {
                let i = (row * p.width + x) * 4
                if p.data[i + 2] > 170, p.data[i] < 110, p.data[i + 1] < 110 {
                    sum += x
                    count += 1
                }
            }
            XCTAssertGreaterThan(count, 10, "青い四角が見つからない（\(seconds) 秒）")
            return Double(sum) / Double(max(1, count)) / Double(p.width)
        }
        /// 元の録画のその時刻での、青い四角の中心の x（0...1）
        func expected(source t: Double) -> Double {
            let progress = min(1, t * 30 / 119)
            return (40 + progress * 1440 + 40) / 1600
        }
        let frame = 1.0 / 119 * 1440 / 1600

        // カットの前：そのまま
        var x = try await blueCenter(at: 0.5)
        XCTAssertEqual(x, expected(source: 0.5), accuracy: frame * 2)
        // カットの後：出力 1.25 秒は、元の 2.25 秒
        x = try await blueCenter(at: 1.25)
        XCTAssertEqual(x, expected(source: 2.25), accuracy: frame * 2)
        // 早送りの中：出力 1.75 秒は、元の 3.0 秒
        x = try await blueCenter(at: 1.75)
        XCTAssertEqual(x, expected(source: 3.0), accuracy: frame * 4)
        // 早送りの後：出力 2.25 秒は、元の 3.75 秒
        x = try await blueCenter(at: 2.25)
        XCTAssertEqual(x, expected(source: 3.75), accuracy: frame * 3)
        print("EXPORTED: \(out.path)")
    }

    /// 人から受け取ったプロジェクトが、フォルダの外のファイルや外のサーバーを指していても、使わない
    func testUntrustedProject() throws {
        XCTAssertTrue(Project.isSafeFileName("screen.mov"))
        for bad in ["", ".", "..", "../screen.mov", "/etc/hosts", "voice/a.wav", "a\\b.wav"] {
            XCTAssertFalse(Project.isSafeFileName(bad), bad)
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-untrusted-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("evil.katsuben", isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("voice"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside.mov")
        try Data("x".utf8).write(to: outside)
        try Data("x".utf8).write(to: dir.appendingPathComponent("screen.mov"))
        try Data("x".utf8).write(to: dir.appendingPathComponent("voice/ok.wav"))
        // フォルダの中の名前だが、外のファイルへのリンク
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("camera.mov"), withDestinationURL: outside)

        var manifest = ProjectManifest()
        manifest.media.duration = 1
        manifest.media.micFile = "../outside.mov"
        manifest.media.cameraFile = "camera.mov"
        manifest.media.eventsFile = "../../events.json"
        manifest.voice.clips = [
            VoiceClip(captionID: UUID(), file: "ok.wav", duration: 1, text: "a", signature: "s"),
            VoiceClip(captionID: UUID(), file: "../../outside.mov", duration: 1, text: "b", signature: "s"),
        ]
        try ProjectStore.saveManifest(manifest, to: dir)
        let loaded = try ProjectStore.load(dir)
        XCTAssertNil(loaded.manifest.media.micFile)
        XCTAssertNil(loaded.manifest.media.cameraFile)
        XCTAssertEqual(loaded.manifest.media.eventsFile, "events.json")
        XCTAssertEqual(loaded.manifest.voice.clips.map(\.file), ["ok.wav"])

        // 画面の映像が外を指すプロジェクトは開かない
        manifest.media.screenFile = "../outside.mov"
        try ProjectStore.saveManifest(manifest, to: dir)
        XCTAssertThrowsError(try ProjectStore.load(dir))

        // VOICEVOX の接続先は、この Mac の中だけ
        for ok in ["http://127.0.0.1:50021", "http://localhost:50021", "http://[::1]:50021"] {
            XCTAssertNoThrow(try VoiceSynth.voicevoxBase(ok), ok)
        }
        for remote in ["http://example.com:50021", "http://127.0.0.1@example.com:50021", "http://192.168.1.5:50021", "https://127.0.0.1.example.com"] {
            XCTAssertThrowsError(try VoiceSynth.voicevoxBase(remote), remote) { error in
                guard case VoiceSynthError.voicevoxNotLocal = error else { return XCTFail("\(remote): \(error)") }
            }
        }
        for broken in ["", "ftp://127.0.0.1", "127.0.0.1:50021"] {
            XCTAssertThrowsError(try VoiceSynth.voicevoxBase(broken), broken)
        }
    }

    func testKeyBadges(){
        let keys = [
            KeyEvent(t: 0.0, key: "H", modifiers: [], special: false),
            KeyEvent(t: 0.2, key: "I", modifiers: [], special: false),
            KeyEvent(t: 0.5, key: "S", modifiers: ["⌘"], special: false),
            KeyEvent(t: 3.0, key: "↩", modifiers: [], special: true),
        ]
        let shortcuts = KeyBadge.build(keys: keys, mode: .shortcuts)
        XCTAssertEqual(shortcuts.map { $0.text(at: 10) }, ["⌘S", "↩"])
        let all = KeyBadge.build(keys: keys, mode: .all)
        XCTAssertEqual(all.map { $0.text(at: 10) }, ["HI", "⌘S", "↩"])
        XCTAssertEqual(all[0].text(at: 0.1), "H")
    }
}

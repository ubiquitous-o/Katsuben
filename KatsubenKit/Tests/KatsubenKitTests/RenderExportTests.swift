import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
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

        // クリックした場所（1.9 秒）にズームが 1 つできている。押す少し前から寄り、しばらく寄ったまま
        XCTAssertEqual(manifest.zoom.segments.count, 1)
        let seg = try XCTUnwrap(manifest.zoom.segments.first)
        XCTAssertEqual(seg.centerX, 0.75, accuracy: 0.001)
        XCTAssertEqual(seg.centerY, 0.3, accuracy: 0.001)
        XCTAssertEqual(seg.start, 1.15, accuracy: 0.01)
        XCTAssertEqual(seg.end, 3.5, accuracy: 0.01)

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

    /// 追従するズームは、カーソルが動いた先を映す。固定のズームは動かない
    func testZoomFollowsCursor() throws {
        /// 3 秒まで (0.3, 0.3)、4 秒までに (0.8, 0.7) へ動いて、そこに留まる
        func cursor(_ t: Double) -> CGPoint {
            let f = min(max(t - 3, 0), 1)
            return CGPoint(x: 0.3 + 0.5 * f, y: 0.3 + 0.4 * f)
        }
        let mouse = (0...600).map { k -> MouseSample in
            let p = cursor(Double(k) / 60)
            return MouseSample(t: Double(k) / 60, x: p.x, y: p.y)
        }
        /// 映す範囲の半分と、遊び
        let half = 0.25, zone = 0.25 * FollowTrack.slack

        // 追従：寄る先は、寄り終えるときのカーソルの位置（保存されている中心ではない）
        let follow = ZoomSegment(start: 1, end: 8, scale: 2, centerX: 0.9, centerY: 0.9, auto: false)
        XCTAssertTrue(follow.follow)
        var timeline = ZoomTimeline(segments: [follow], transition: 0.5, mouse: mouse)
        XCTAssertEqual(timeline.state(at: 2).center.x, 0.3, accuracy: 1e-3)
        XCTAssertEqual(timeline.state(at: 2).center.y, 0.3, accuracy: 1e-3)
        // 動いたあとは、カーソルが遊びの中に収まるところまで動いている。行きすぎない
        let after = timeline.state(at: 7)
        XCTAssertEqual(after.center.x, 0.8 - zone, accuracy: 1e-3)
        XCTAssertEqual(after.center.y, 0.7 - zone, accuracy: 1e-3)
        // 動いている最中も、カーソルは映っている。中心は急に飛ばない
        var previous = timeline.state(at: 1).center
        for k in 0...420 {
            let t = 1 + Double(k) / 60
            let state = timeline.state(at: t)
            if state.scale == 2 {
                XCTAssertTrue(state.cropRect.insetBy(dx: -1e-9, dy: -1e-9).contains(cursor(t)), "t=\(t)")
            }
            XCTAssertLessThan(hypot(state.center.x - previous.x, state.center.y - previous.y), 0.012, "t=\(t)")
            previous = state.center
        }

        // 遊びの中の小さな動きでは、動かさない
        let small = (0...600).map { k -> MouseSample in
            let t = Double(k) / 60
            return MouseSample(t: t, x: 0.5 + 0.08 * sin(t * 7), y: 0.5 + 0.08 * cos(t * 5))
        }
        timeline = ZoomTimeline(segments: [ZoomSegment(start: 1, end: 8, scale: 2, centerX: 0.5, centerY: 0.5, auto: true)], transition: 0.5, mouse: small)
        for t in stride(from: 1.0, through: 8.0, by: 0.25) {
            XCTAssertEqual(timeline.state(at: t).center.x, 0.5, accuracy: 1e-9)
            XCTAssertEqual(timeline.state(at: t).center.y, 0.5, accuracy: 1e-9)
        }

        // 自動ズームは、きっかけの位置（保存されている中心）に寄ってから追う
        timeline = ZoomTimeline(segments: [ZoomSegment(start: 1, end: 8, scale: 2, centerX: 0.4, centerY: 0.35, auto: true)], transition: 0.5, mouse: mouse)
        XCTAssertEqual(timeline.state(at: 2).center.x, 0.4, accuracy: 1e-3)
        XCTAssertEqual(timeline.state(at: 2).center.y, 0.35, accuracy: 1e-3)
        XCTAssertEqual(timeline.state(at: 7).center.x, 0.8 - zone, accuracy: 1e-3)

        // 区間を後ろへ動かすと、寄る先もそのときのカーソルの位置に変わる。
        // 中心は、映す範囲が録画対象からはみ出さないところ（1 - half）で止まる
        timeline = ZoomTimeline(segments: [ZoomSegment(start: 4.5, end: 8, scale: 2, centerX: 0.1, centerY: 0.1, auto: false)], transition: 0.5, mouse: mouse)
        XCTAssertEqual(timeline.state(at: 6).center.x, 1 - half, accuracy: 1e-6)
        XCTAssertEqual(timeline.state(at: 6).cropRect.maxX, 1, accuracy: 1e-6)
        XCTAssertEqual(timeline.state(at: 6).center.y, 0.7, accuracy: 1e-6)

        // 固定：カーソルが動いても、保存されている中心のまま
        let fixed = ZoomSegment(start: 1, end: 8, scale: 2, centerX: 0.4, centerY: 0.6, auto: false, follow: false)
        timeline = ZoomTimeline(segments: [fixed], transition: 0.5, mouse: mouse)
        XCTAssertEqual(timeline.state(at: 2).center, CGPoint(x: 0.4, y: 0.6))
        XCTAssertEqual(timeline.state(at: 7).center, CGPoint(x: 0.4, y: 0.6))
        // カーソルの記録が無いときも、保存されている中心のまま
        XCTAssertEqual(ZoomTimeline(segments: [follow], transition: 0.5).state(at: 7).center, CGPoint(x: 0.9, y: 0.9))

        // 受け取ったプロジェクトの値が壊れていても、落ちない。軌道は際限なく大きくならない
        for (start, end) in [(-1e308, 1e308), (0.0, 1e308), (-1e308, 5.0), (1e300, 1e308), (2.0, 1e12)] {
            let broken = ZoomSegment(start: start, end: end, scale: 2, centerX: 0.5, centerY: 0.5, auto: false)
            XCTAssertLessThanOrEqual(FollowTrack(segment: broken, transition: 0.5, mouse: mouse).centers.count, 12 * 60 + 1, "\(start)〜\(end)")
            let state = ZoomTimeline(segments: [broken], transition: 0.5, mouse: mouse).state(at: 7)
            XCTAssertTrue(state.center.x.isFinite && state.center.y.isFinite, "\(start)〜\(end)")
        }
        let far = [MouseSample(t: 0, x: 0.2, y: 0.2), MouseSample(t: 1e308, x: 0.8, y: 0.8)]
        let long = ZoomSegment(start: 0, end: 1e308, scale: 2, centerX: 0.5, centerY: 0.5, auto: false)
        XCTAssertLessThanOrEqual(FollowTrack(segment: long, transition: 0.5, mouse: far).centers.count, Int(FollowTrack.maximumDuration * 60) + 1)
        // カーソルの記録が区間の途中で終わっていても、最後の位置のまま続く
        let short = Array(mouse.prefix(300))
        timeline = ZoomTimeline(segments: [follow], transition: 0.5, mouse: short)
        XCTAssertEqual(timeline.state(at: 7).center, timeline.state(at: 6).center)
        XCTAssertEqual(timeline.state(at: 7).center.x, ZoomTimeline(segments: [follow], transition: 0.5, mouse: mouse).state(at: 7).center.x, accuracy: 1e-3)

        // 保存と読み込み。follow が無い以前のプロジェクトは、追従するものとして読む
        XCTAssertEqual(try JSONDecoder().decode(ZoomSegment.self, from: JSONEncoder().encode(fixed)), fixed)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fixed)) as? [String: Any])
        object["follow"] = nil
        XCTAssertTrue(try JSONDecoder().decode(ZoomSegment.self, from: JSONSerialization.data(withJSONObject: object)).follow)
    }

    /// 実際の録画で、自動ズームの出方を書き出す。KATSUBEN_TEST_PROJECT にプロジェクトのパスを入れたときだけ動く
    func testAutoZoomOnRealProject() throws {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_PROJECT"] else {
            throw XCTSkip("KATSUBEN_TEST_PROJECT が無い")
        }
        let project = try ProjectStore.load(URL(fileURLWithPath: path))
        let duration = project.manifest.media.duration
        let events = project.events
        print(String(format: "ZOOM 長さ %.1f 秒、クリック %d、カーソルの記録 %d", duration, events.clicks.count, events.mouse.count))
        print("ZOOM クリック: " + events.clicks.map { String(format: "%.1f", $0.t) }.joined(separator: " "))
        for w in AutoZoom.wiggles(events.mouse) {
            print(String(format: "ZOOM 示す動き %.2f〜%.2f (%.2f, %.2f)", w.start, w.end, w.x, w.y))
        }
        let segments = AutoZoom.generate(events: events, duration: duration, params: AutoZoomParams(), transition: project.manifest.zoom.transition)
        for s in segments {
            print(String(format: "ZOOM 区間 %.2f〜%.2f (%.2f, %.2f)", s.start, s.end, s.centerX, s.centerY))
        }
        let timeline = ZoomTimeline(segments: segments, transition: project.manifest.zoom.transition)
        let steps = Int(duration * 10)
        let zoomed = (0..<max(1, steps)).filter { timeline.state(at: Double($0) / 10).scale > 1.01 }.count
        print(String(format: "ZOOM 寄っている時間 %.0f%%、区間 %d", 100 * Double(zoomed) / Double(max(1, steps)), segments.count))

        // 保存されているズーム（手で作ったもの、伸ばしたものを含む）で、カーソルへの追従の出方を見る
        let saved = project.manifest.zoom.segments
        let fixed = ZoomTimeline(segments: saved, transition: project.manifest.zoom.transition)
        let followed = ZoomTimeline(segments: saved, transition: project.manifest.zoom.transition, mouse: events.mouse)
        for s in saved.sorted(by: { $0.start < $1.start }) {
            var total = 0, visibleFixed = 0, visibleFollowed = 0, moving = 0
            var travel = 0.0, fastest = 0.0
            var previous: CGPoint?
            for t in stride(from: s.start, through: s.end, by: 1.0 / 60) {
                guard let p = events.cursorPosition(at: t), p.x >= 0, p.x <= 1, p.y >= 0, p.y <= 1 else { continue }
                total += 1
                if fixed.state(at: t).cropRect.contains(p) { visibleFixed += 1 }
                let state = followed.state(at: t)
                if state.cropRect.contains(p) { visibleFollowed += 1 }
                if let previous {
                    let d = hypot(state.center.x - previous.x, state.center.y - previous.y)
                    travel += d
                    fastest = max(fastest, d * 60)
                    if d * 60 > 0.01 { moving += 1 }
                }
                previous = state.center
            }
            print(String(
                format: "ZOOM 追従 %.2f〜%.2f %@ カーソルが映る 固定 %.0f%% → 追従 %.0f%%、中心の移動 %.2f、最速 %.2f/秒、動いている時間 %.0f%%",
                s.start, s.end, s.auto ? "自動" : "手動",
                100 * Double(visibleFixed) / Double(max(1, total)), 100 * Double(visibleFollowed) / Double(max(1, total)),
                travel, fastest, 100 * Double(moving) / Double(max(1, total))
            ))
        }
    }

    func testAutoZoom() throws {
        let params = AutoZoomParams()
        func zooms(_ events: RecordedEvents, _ params: AutoZoomParams = AutoZoomParams()) -> [ZoomSegment] {
            AutoZoom.generate(events: events, duration: 20, params: params, transition: 0.6)
        }
        /// (cx, cy) のまわりを、半径 r で毎秒 loops 周まわす
        func circle(from: Double, to: Double, cx: Double, cy: Double, r: Double, loops: Double) -> [MouseSample] {
            stride(from: from, to: to, by: 1.0 / 90).map { t in
                let a = (t - from) * loops * 2 * Double.pi
                return MouseSample(t: t, x: cx + r * cos(a), y: cy + r * sin(a))
            }
        }

        // カーソルを動かしてから止めているだけでは、ズームしない
        var events = RecordedEvents()
        for i in 0...90 { events.mouse.append(MouseSample(t: Double(i) / 90, x: 0.1 + 0.6 * Double(i) / 90, y: 0.4)) }
        events.mouse.append(MouseSample(t: 8, x: 0.7, y: 0.4))
        XCTAssertTrue(zooms(events).isEmpty)

        // クリック：押す 0.75 秒前から寄り、押したあと 1 秒は寄ったまま、0.6 秒で引く
        events.clicks = [ClickEvent(t: 5, x: 0.7, y: 0.4, button: 0)]
        var result = zooms(events)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].start, 4.25, accuracy: 1e-9)
        XCTAssertEqual(result[0].end, 6.6, accuracy: 1e-9)
        XCTAssertEqual(result[0].centerX, 0.7)
        XCTAssertEqual(result[0].centerY, 0.4)
        XCTAssertEqual(result[0].scale, params.scale)
        XCTAssertTrue(result[0].auto)
        // 押した瞬間には寄り終わっている
        XCTAssertEqual(ZoomTimeline(segments: result, transition: 0.6).state(at: 5).scale, 2, accuracy: 1e-9)

        // ほぼ同じ場所を続けて押したら、1 つのズームのまま延ばす
        events.clicks = [ClickEvent(t: 5, x: 0.7, y: 0.4, button: 0), ClickEvent(t: 6, x: 0.75, y: 0.45, button: 0)]
        result = zooms(events)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].end, 7.6, accuracy: 1e-9)
        XCTAssertEqual(result[0].centerX, 0.7)

        // 別の場所を押したら、いったん引いて全体を見せてから寄り直す（横へ移動してつながない）
        events.clicks = [ClickEvent(t: 5, x: 0.7, y: 0.4, button: 0), ClickEvent(t: 8, x: 0.15, y: 0.8, button: 0)]
        result = zooms(events)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].end, 6.45, accuracy: 1e-9, "前のズームを早めに引く")
        XCTAssertEqual(result[1].start, 7.25, accuracy: 1e-9)
        XCTAssertEqual(result[1].centerX, 0.15)
        XCTAssertEqual(result[1].end, 9.6, accuracy: 1e-9)
        var timeline = ZoomTimeline(segments: result, transition: 0.6)
        XCTAssertEqual(timeline.state(at: 5).center.x, 0.7, accuracy: 1e-9)
        XCTAssertEqual(timeline.state(at: 5.5).scale, 2, accuracy: 1e-9, "押したあと、少しは寄ったまま")
        XCTAssertEqual(timeline.state(at: 6.5), .identity, "あいだで引いて、全体を見せる")
        XCTAssertEqual(timeline.state(at: 7.2), .identity)
        XCTAssertEqual(timeline.state(at: 8).scale, 2, accuracy: 1e-9)
        XCTAssertEqual(timeline.state(at: 8).center.x, 0.15, accuracy: 1e-9)

        // 引いて見せる間もなく続けて押したら、後のほうには寄らない。前のズームはふつうに引く。
        // 同じ画面の中でも、離れた場所なら同じ
        for second in [ClickEvent(t: 6, x: 0.15, y: 0.8, button: 0), ClickEvent(t: 7, x: 0.55, y: 0.3, button: 0)] {
            events.clicks = [ClickEvent(t: 5, x: 0.7, y: 0.4, button: 0), second]
            result = zooms(events)
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result[0].end, 6.6, accuracy: 1e-9)
            XCTAssertEqual(result[0].centerX, 0.7)
        }
        // 寄らなかったクリックのあと、間がある次のクリックには寄る
        events.clicks = [ClickEvent(t: 5, x: 0.7, y: 0.4, button: 0), ClickEvent(t: 6, x: 0.15, y: 0.8, button: 0), ClickEvent(t: 7.5, x: 0.2, y: 0.1, button: 0)]
        result = zooms(events)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[1].centerX, 0.2)
        timeline = ZoomTimeline(segments: result, transition: 0.6)
        XCTAssertEqual(timeline.state(at: 6.5), .identity)
        XCTAssertEqual(timeline.state(at: 7.5).scale, 2, accuracy: 1e-9)

        // 2 秒おきに次々と押しても、ずっと寄ったままにはならない。出入りの動きを除いても、4 割以上の時間は全体が見えている
        let corners: [(x: Double, y: Double)] = [(0.2, 0.2), (0.8, 0.8), (0.2, 0.8), (0.8, 0.2), (0.2, 0.2), (0.8, 0.8)]
        for spread in [1.0, 0.25] {
            events.clicks = []
            for (i, corner) in corners.enumerated() {
                events.clicks.append(ClickEvent(t: 3 + Double(i) * 2, x: 0.5 + (corner.x - 0.5) * spread, y: 0.5 + (corner.y - 0.5) * spread, button: 0))
            }
            timeline = ZoomTimeline(segments: zooms(events), transition: 0.6)
            let times = Array(stride(from: 2.0, to: 15.0, by: 0.05))
            let wide = times.filter { timeline.state(at: $0).scale < 1.01 }.count
            XCTAssertGreaterThan(Double(wide) / Double(times.count), 0.4, "spread \(spread)")
            XCTAssertEqual(timeline.state(at: 3).scale, 2, accuracy: 1e-9, "最初のクリックには寄る")
        }

        // あいだが空いたクリックは、別々のズーム
        events.clicks = [ClickEvent(t: 5, x: 0.7, y: 0.4, button: 0), ClickEvent(t: 12, x: 0.72, y: 0.4, button: 1)]
        result = zooms(events)
        XCTAssertEqual(result.count, 2)
        XCTAssertLessThan(result[0].end, result[1].start)
        timeline = ZoomTimeline(segments: result, transition: 0.6)
        XCTAssertEqual(timeline.state(at: 9), .identity)

        // 録画対象の外のクリックと、クリックを切ったときは、ズームしない
        var off = params
        off.onClick = false
        XCTAssertTrue(zooms(events, off).isEmpty)
        events.clicks = [ClickEvent(t: 5, x: 1.2, y: 0.4, button: 0)]
        XCTAssertTrue(zooms(events).isEmpty)

        // カーソルを小さく回す：その場所へズームする。回しはじめる前から寄り、回し終えてからもしばらく寄ったまま
        events = RecordedEvents()
        for i in 0...90 { events.mouse.append(MouseSample(t: 1 + Double(i) / 90, x: 0.1 + 0.5 * Double(i) / 90, y: 0.4)) }
        events.mouse += circle(from: 3, to: 4.5, cx: 0.6, cy: 0.4, r: 0.03, loops: 2.5)
        events.mouse.append(MouseSample(t: 12, x: 0.9, y: 0.9))
        result = zooms(events)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].centerX, 0.6, accuracy: 0.02)
        XCTAssertEqual(result[0].centerY, 0.4, accuracy: 0.02)
        XCTAssertLessThan(result[0].start, 3)
        XCTAssertGreaterThan(result[0].start, 1.5)
        XCTAssertEqual(result[0].end, 4.5 + 1.0 + 0.6, accuracy: 0.1)
        off = params
        off.onWiggle = false
        XCTAssertTrue(zooms(events, off).isEmpty)

        // 左右に振る動きも同じ
        events = RecordedEvents()
        events.mouse = stride(from: 3.0, to: 4.5, by: 1.0 / 90).map { t in
            MouseSample(t: t, x: 0.3 + 0.04 * sin((t - 3) * 3 * 2 * Double.pi), y: 0.7)
        }
        result = zooms(events)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].centerX, 0.3, accuracy: 0.02)

        // ゆっくり回す、大きく回す、止まっているときの小さな揺れは、当てはまらない
        events = RecordedEvents()
        events.mouse = circle(from: 3, to: 9, cx: 0.6, cy: 0.4, r: 0.03, loops: 0.4)
        XCTAssertTrue(zooms(events).isEmpty)
        events.mouse = circle(from: 3, to: 5, cx: 0.5, cy: 0.5, r: 0.3, loops: 2.5)
        XCTAssertTrue(zooms(events).isEmpty)
        events.mouse = circle(from: 3, to: 5, cx: 0.5, cy: 0.5, r: 0.002, loops: 4)
        XCTAssertTrue(zooms(events).isEmpty)

        // 回してから、その場所を押す：1 つのズームになる
        events.mouse = circle(from: 3, to: 4.5, cx: 0.6, cy: 0.4, r: 0.03, loops: 2.5)
        events.clicks = [ClickEvent(t: 5, x: 0.6, y: 0.4, button: 0)]
        result = zooms(events)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].end, 6.6, accuracy: 1e-9)

        // 以前のプロジェクトの設定（とどまる時間と範囲）も読める。ズームの区間は失われない
        let old = try JSONDecoder().decode(AutoZoomParams.self, from: Data(#"{"dwell":1.2,"radius":0.07,"scale":2.5}"#.utf8))
        XCTAssertEqual(old.scale, 2.5)
        XCTAssertEqual(old.hold, 1.0)
        XCTAssertTrue(old.onClick && old.onWiggle)
        var settings = ZoomSettings()
        settings.segments = result
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        object["auto"] = ["dwell": 1.2, "radius": 0.07, "scale": 2.0]
        XCTAssertEqual(try JSONDecoder().decode(ZoomSettings.self, from: JSONSerialization.data(withJSONObject: object)), settings)
    }

    func testVoiceTerms() throws {
        XCTAssertEqual(VoicevoxCredit.characterName(fromDisplayName: "ずんだもん（ノーマル）"), "ずんだもん")
        XCTAssertEqual(VoicevoxCredit.characterName(fromDisplayName: "四国めたん"), "四国めたん")

        var voice = VoiceSettings()
        XCTAssertEqual(voice.engine, .voicevox)
        XCTAssertEqual(voice.voicevoxSpeaker, 48)
        XCTAssertEqual(voice.terms.credit, "VOICEVOX:ナースロボ＿タイプＴ")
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

        // AquesTalk：クレジット表記は無い。公開の前に、ライセンスの確認が要る
        voice.engine = .aquestalk
        XCTAssertNil(voice.terms.credit)
        XCTAssertEqual(voice.terms.level, .caution)
        XCTAssertEqual(try? JSONDecoder().decode([VoiceEngineKind].self, from: Data(#"["aquestalk"]"#.utf8)), [.aquestalk])
        // プリセット名は、前後の空白を除く。空なら指定なし。変えたら、声の作り直しが要る
        XCTAssertNil(voice.aquestalkPresetName)
        XCTAssertEqual(voice.signature, "aquestalk:")
        voice.aquestalkPreset = "   "
        XCTAssertNil(voice.aquestalkPresetName)
        voice.aquestalkPreset = " まりさ "
        XCTAssertEqual(voice.aquestalkPresetName, "まりさ")
        XCTAssertEqual(voice.signature, "aquestalk:まりさ")
        // プリセット名の項目が無い、以前のプロジェクトも、作った声ごと読める
        voice.aquestalkPreset = nil
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(voice)) as? [String: Any])
        XCTAssertNil(object["aquestalkPreset"])
        object["engine"] = "voicevox"
        let loaded = try JSONDecoder().decode(VoiceSettings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(loaded.clips, voice.clips)
    }

    /// AquesTalkPlayer の代わりのプログラムを呼んで、渡す引数と、エラーの扱いを確かめる
    func testAquesTalkPlayer() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-aquestalk-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let sample = dir.appendingPathComponent("sample.wav")
        try VoiceSynth.writeWAV(samples: [Float](repeating: 0.1, count: 8000), sampleRate: 8000, to: sample)
        let log = dir.appendingPathComponent("log.txt")
        let player = dir.appendingPathComponent("AquesTalkPlayer")
        let script = """
        #!/bin/sh
        while [ $# -gt 0 ]; do
          case "$1" in
            -F) text="$2"; shift 2;;
            -P) preset="$2"; shift 2;;
            -W) out="$2"; shift 2;;
            *) echo "unknown $1" >> "\(log.path)"; shift;;
          esac
        done
        printf '%s|%s|' "${preset-unset}" "$(cat "$text")" >> "\(log.path)"
        [ "$preset" = "none" ] && exit 29
        [ "$preset" = "long" ] && exit 135
        cp "\(sample.path)" "$out"
        """
        try Data(script.utf8).write(to: player)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: player.path)
        setenv("KATSUBEN_AQUESTALK_PLAYER", player.path, 1)
        defer { unsetenv("KATSUBEN_AQUESTALK_PLAYER") }
        XCTAssertEqual(VoiceSynth.aquestalkPlayer()?.path, player.path)

        var voice = VoiceSettings()
        voice.engine = .aquestalk
        let out = dir.appendingPathComponent("voice/out.wav")

        // プリセットの指定なし：-P は渡さない。テキストはファイルで渡す（改行は LF、行の前後の空白は除く）
        var duration = try await VoiceSynth.shared.synthesize(text: "こんにちは\r\n  -P ゆっくり ", settings: voice, to: out) { _ in }
        XCTAssertEqual(duration, 1, accuracy: 0.01)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "unset|こんにちは\n-P ゆっくり|")

        // プリセットの指定あり。前に作った音声ファイルは置き換える
        try Data().write(to: log)
        voice.aquestalkPreset = " まりさ "
        duration = try await VoiceSynth.shared.synthesize(text: "テスト", settings: voice, to: out) { _ in }
        XCTAssertEqual(duration, 1, accuracy: 0.01)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "まりさ|テスト|")

        // AquesTalkPlayer のエラーコードを、原因のわかるエラーにする
        voice.aquestalkPreset = "none"
        do {
            _ = try await VoiceSynth.shared.synthesize(text: "テスト", settings: voice, to: out) { _ in }
            XCTFail("エラーにならない")
        } catch VoiceSynthError.aquestalkPresetMissing(let name) {
            XCTAssertEqual(name, "none")
        }
        // 失敗しても、前に作った音声ファイルは残る
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        voice.aquestalkPreset = "long"
        do {
            _ = try await VoiceSynth.shared.synthesize(text: "テスト", settings: voice, to: out) { _ in }
            XCTFail("エラーにならない")
        } catch VoiceSynthError.aquestalkFailed(let code) {
            XCTAssertEqual(code, 135)
        }

        // 引数に見えるプリセット名、制御文字の入ったもの、長すぎるものは、AquesTalkPlayer に渡さない
        try Data().write(to: log)
        for bad in ["-W", "-P", "a\nb", "a\u{0}b", String(repeating: "あ", count: 65)] {
            voice.aquestalkPreset = bad
            do {
                _ = try await VoiceSynth.shared.synthesize(text: "テスト", settings: voice, to: out) { _ in }
                XCTFail("エラーにならない: \(bad)")
            } catch VoiceSynthError.aquestalkPresetMissing {}
        }
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "")

        // 終わらないときは止める
        do {
            _ = try await VoiceSynth.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], timeout: 0.3)
            XCTFail("エラーにならない")
        } catch VoiceSynthError.aquestalkStopped {}

        // AquesTalkPlayer が入っていない
        setenv("KATSUBEN_AQUESTALK_PLAYER", dir.appendingPathComponent("missing").path, 1)
        XCTAssertNil(VoiceSynth.aquestalkPlayer())
        do {
            _ = try await VoiceSynth.shared.synthesize(text: "テスト", settings: voice, to: out) { _ in }
            XCTFail("エラーにならない")
        } catch VoiceSynthError.aquestalkMissing {}
    }

    func testCreditInVideo() {
        var manifest = ProjectManifest()
        manifest.media.duration = 20
        // 既定：入れない。キャラクターの声を使っていても、動画には入らない（表記そのものは求められる）
        XCTAssertFalse(manifest.credit.enabled)
        XCTAssertNil(manifest.creditText)

        manifest.voice.mode = .character
        manifest.voice.clips = [VoiceClip(captionID: UUID(), file: "a.wav", duration: 1, text: "a", signature: manifest.voice.signature)]
        XCTAssertNil(manifest.creditText)
        XCTAssertEqual(manifest.automaticCreditText, "VOICEVOX:ナースロボ＿タイプＴ")

        // トグルを入れると入る
        manifest.credit.enabled = true
        XCTAssertEqual(manifest.creditText, "VOICEVOX:ナースロボ＿タイプＴ")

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
        for name in ["THIRD_PARTY_NOTICES.md", "THIRD_PARTY_NOTICES.en.md", "ArgmaxOSS-LICENSE.txt", "ArgmaxOSS-NOTICES.txt", "VRMKit-LICENSE.txt"] {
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

        // 図形のワイプで、人物の後ろを画像に差し替える。人物がいない映像では、全体が画像になる
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] ?? NSTemporaryDirectory())
            .appendingPathComponent("katsuben-test-backdrop", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backdropSize = CGSize(width: 400, height: 300)
        let green = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: CGRect(origin: .zero, size: backdropSize))
        try writePNG(green, size: backdropSize, to: folder.appendingPathComponent("camera-backdrop.jpg"))
        manifest.camera.backdrop = .image
        manifest.camera.backdropFile = "camera-backdrop.jpg"
        manifest.camera.backdropBlur = 0.5
        XCTAssertNotNil(manifest.cameraBackdropURL(in: folder))
        let replaced = renderer.render(screen: screen, camera: empty, time: 0, state: RenderState(manifest: manifest, events: RecordedEvents(), directory: folder), canvas: canvas)
        let r = pixels(replaced, size: canvas)
        XCTAssertLessThan(r.data[j], 60, "背景を差し替えたのに、カメラ映像（赤）が出ている")
        XCTAssertGreaterThan(r.data[j + 1], 200)
        // ぼかすだけ（差し替えない）なら、カメラ映像のまま
        manifest.camera.backdrop = .original
        XCTAssertNil(manifest.cameraBackdropURL(in: folder))
        let blurred = renderer.render(screen: screen, camera: empty, time: 0, state: RenderState(manifest: manifest, events: RecordedEvents(), directory: folder), canvas: canvas)
        XCTAssertGreaterThan(pixels(blurred, size: canvas).data[j], 200)
        // フォルダの外を指す名前は使わない
        manifest.camera.backdrop = .image
        manifest.camera.backdropFile = "../camera-backdrop.jpg"
        XCTAssertNil(manifest.cameraBackdropURL(in: folder))
        // 保存して読み直せる
        let camera2 = try JSONDecoder().decode(CameraSettings.self, from: JSONEncoder().encode(manifest.camera))
        XCTAssertEqual(camera2, manifest.camera)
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

        // 図形のワイプ：背景を画像に差し替えたもの、ぼかしただけのもの
        let folder = URL(fileURLWithPath: outPath)
        let stripes = CIFilter.stripesGenerator()
        stripes.color0 = CIColor(red: 0.95, green: 0.75, blue: 0.2)
        stripes.color1 = CIColor(red: 0.2, green: 0.6, blue: 0.4)
        stripes.width = 40
        let backdropSize = CGSize(width: 800, height: 600)
        try writePNG(try XCTUnwrap(stripes.outputImage).cropped(to: CGRect(origin: .zero, size: backdropSize)), size: backdropSize, to: folder.appendingPathComponent("camera-backdrop.jpg"))
        for (name, kind, blur) in [("image", CameraBackdrop.image, 0.0), ("image-blur", .image, 0.6), ("blur", .original, 0.6)] {
            var manifest = ProjectManifest()
            manifest.media.width = 1280
            manifest.media.height = 720
            manifest.media.duration = 1
            manifest.canvas.padding = 0
            manifest.keys.enabled = false
            manifest.camera.shape = .circle
            manifest.camera.mirrored = false
            manifest.camera.size = 0.8
            manifest.camera.backdrop = kind
            manifest.camera.backdropFile = "camera-backdrop.jpg"
            manifest.camera.backdropBlur = blur
            let state = RenderState(manifest: manifest, events: RecordedEvents(), directory: folder)
            let image = renderer.render(screen: screen, camera: camera, time: 0, state: state, canvas: canvas)
            try writePNG(image, size: canvas, to: folder.appendingPathComponent("wipe-\(name).png"))
        }
    }

    /// 映像トラックの編集：分割、削除（空白になる）、空白の削除（詰まる）、速度
    func testTimelineEditing() throws {
        var m = ProjectManifest()
        m.media.duration = 10
        // 未編集：録画全体のクリップ 1 つ
        XCTAssertEqual(m.timeline.count, 1)
        XCTAssertEqual(m.timeMap.outputDuration, 10, accuracy: 1e-9)
        XCTAssertFalse(m.deleteTimelineItem(m.timeline[0].id), "最後のクリップは削除できない")

        // 3 と 6 で分割 → 0〜3 / 3〜6 / 6〜10
        XCTAssertTrue(m.splitTimeline(at: 6))
        XCTAssertTrue(m.splitTimeline(at: 3))
        XCTAssertEqual(m.timeline.map(\.sourceStart), [0, 3, 6])
        XCTAssertEqual(m.timeline.map(\.sourceEnd), [3, 6, 10])
        XCTAssertEqual(Set(m.timeline.map(\.id)).count, 3)
        // 端に近すぎる位置では分割しない
        XCTAssertFalse(m.splitTimeline(at: 3.05))
        XCTAssertEqual(m.timeline.count, 3)

        // 中央のクリップを削除 → 同じ長さの空白になる。全体の長さは変わらない
        let middle = try XCTUnwrap(m.timelineItem(at: 4))
        XCTAssertEqual(middle.start, 3, accuracy: 1e-9)
        XCTAssertEqual(middle.end, 6, accuracy: 1e-9)
        XCTAssertTrue(m.deleteTimelineItem(middle.item.id))
        XCTAssertEqual(m.timeline.map(\.isClip), [true, false, true])
        var map = m.timeMap
        XCTAssertEqual(map.outputDuration, 10, accuracy: 1e-9)
        XCTAssertNil(map.visibleSource(output: 4), "空白の中には映すものが無い")
        XCTAssertEqual(try XCTUnwrap(map.visibleSource(output: 7)), 7, accuracy: 1e-9)
        XCTAssertEqual(map.source(output: 4), 6, accuracy: 1e-9, "空白の中は、直後のクリップの先頭")
        XCTAssertNil(map.visibleOutput(source: 4), "削除した場面のイベントは出さない")
        XCTAssertEqual(map.output(source: 4), 6, accuracy: 1e-9)
        // 空白は分割できない
        XCTAssertFalse(m.splitTimeline(at: 4.5))

        // 空白を削除 → 後ろが前に詰まる
        let gap = try XCTUnwrap(m.timelineItem(at: 4))
        XCTAssertFalse(gap.item.isClip)
        XCTAssertTrue(m.deleteTimelineItem(gap.item.id))
        XCTAssertEqual(m.timeline.map(\.isClip), [true, true])
        map = m.timeMap
        XCTAssertEqual(map.outputDuration, 7, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(map.visibleSource(output: 3.5)), 6.5, accuracy: 1e-9)
        XCTAssertEqual(map.source(output: 3), 6, accuracy: 1e-9)
        // 字幕の時刻の読み替え。全部が削除した場面の中なら消える
        XCTAssertNil(map.outputRange(start: 3.5, end: 5.5))
        let kept = try XCTUnwrap(map.outputRange(start: 2, end: 4))
        XCTAssertEqual(kept.start, 2, accuracy: 1e-9)
        XCTAssertEqual(kept.end, 3, accuracy: 1e-9)

        // 後ろのクリップ（6〜10）を 2 倍速にする → 3 + 4 / 2 = 5 秒
        let last = m.timeline[1]
        m.setTimelineRate(2, for: last.id)
        map = m.timeMap
        XCTAssertEqual(map.outputDuration, 5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(map.visibleSource(output: 4)), 8, accuracy: 1e-9)
        XCTAssertEqual(map.output(source: 8), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.timelineItem(at: 4.5)).item.id, last.id)

        // 保存して読み直せる
        let data = try JSONEncoder().encode(m)
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: data).edits, m.edits)

        // 末尾のクリップを削除すると、空白は残らず、全体が短くなる
        XCTAssertTrue(m.deleteTimelineItem(last.id))
        XCTAssertEqual(m.timeline.count, 1)
        XCTAssertEqual(m.timeMap.outputDuration, 3, accuracy: 1e-9)

        // 先頭のクリップを削除すると、先頭に空白が残る。隣り合う空白は 1 つにまとまる
        var head = ProjectManifest()
        head.media.duration = 10
        head.splitTimeline(at: 3)
        head.splitTimeline(at: 6)
        XCTAssertTrue(head.deleteTimelineItem(head.timeline[0].id))
        XCTAssertTrue(head.deleteTimelineItem(head.timeline[1].id))
        XCTAssertEqual(head.timeline.map(\.isClip), [false, true])
        XCTAssertEqual(head.timeline[0].duration, 6, accuracy: 1e-9)
        XCTAssertEqual(head.timeMap.outputDuration, 10, accuracy: 1e-9)
        XCTAssertEqual(head.timeMap.source(output: 1), 6, accuracy: 1e-9)
        XCTAssertFalse(head.deleteTimelineItem(head.timeline[1].id), "最後のクリップは削除できない")
    }

    /// 以前の形式（トリム、カット・早送りの区間、分割位置）のプロジェクトを、クリップの並びとして開ける
    func testLegacyEditsMigration() throws {
        var manifest = ProjectManifest()
        manifest.media.duration = 10
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any])
        json["trim"] = ["start": 1.0, "end": 9.0]
        json["edits"] = [
            "ranges": [
                ["id": UUID().uuidString, "start": 3.0, "end": 4.0, "kind": "cut", "rate": 4.0],
                ["id": UUID().uuidString, "start": 6.0, "end": 8.0, "kind": "speed", "rate": 2.0],
            ],
            "splits": [2.0],
        ]
        let opened = try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: json))
        // 1〜2 / 2〜3 /（3〜4 は削除）/ 4〜6 / 6〜8 を 2 倍速 / 8〜9
        XCTAssertEqual(opened.timeline.map(\.isClip), [true, true, true, true, true])
        XCTAssertEqual(opened.timeline.map(\.sourceStart), [1, 2, 4, 6, 8])
        XCTAssertEqual(opened.timeline.map(\.sourceEnd), [2, 3, 6, 8, 9])
        XCTAssertEqual(opened.timeline.map(\.rate), [1, 1, 1, 2, 1])
        XCTAssertEqual(opened.timeMap.outputDuration, 6, accuracy: 1e-9)
        // 保存し直すと、新しい形式だけになる
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any])
        XCTAssertNil(saved["trim"])
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: JSONEncoder().encode(opened)).edits, opened.edits)

        // 編集の無い以前のプロジェクトは、未編集のまま
        json["trim"] = [String: Any]()
        json["edits"] = ["ranges": [Any]()]
        let plain = try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(plain.edits, EditSettings())
        XCTAssertEqual(plain.timeMap.outputDuration, 10, accuracy: 1e-9)
        XCTAssertEqual(plain.timeMap.source(output: 1.3), 1.3, accuracy: 1e-9)
    }

    /// 表示言語の切り替え
    func testLanguageSwitch() {
        let settings = LanguageSettings.shared
        let before = LanguageSettings.current
        defer { settings.override(before) }
        settings.override(.en)
        XCTAssertEqual(L("削除", "Delete"), "Delete")
        XCTAssertEqual(WipeShape.cutout.label, "Cutout")
        XCTAssertEqual(ClickEvent(t: 0, x: 0, y: 0, button: 1).label, "Right Click")
        settings.override(.ja)
        XCTAssertEqual(L("削除", "Delete"), "削除")
        XCTAssertEqual(WipeShape.cutout.label, "切り抜き")
        XCTAssertEqual(OverlayAnchor.bottomRight.label, "右下")
        XCTAssertEqual(ClickEvent(t: 0, x: 0, y: 0, button: 1).label, "右クリック")
    }

    /// 削除（空白）と速度変更を入れて書き出し、動く青い四角の位置で、どの時刻の映像が出ているかを確かめる。
    /// 空白は黒。空白を削除すると詰まる
    func testExportWithGapAndSpeed() async throws {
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
        // 0〜1 そのまま / 1〜2 を削除（空白）/ 2〜2.5 そのまま / 2.5〜3.5 を 2 倍速 / 3.5〜4 そのまま
        for t in [1.0, 2.0, 2.5, 3.5] { XCTAssertTrue(manifest.splitTimeline(at: t)) }
        XCTAssertTrue(manifest.deleteTimelineItem(try XCTUnwrap(manifest.timelineItem(at: 1.5)).item.id))
        manifest.setTimelineRate(2, for: try XCTUnwrap(manifest.timelineItem(at: 3)).item.id)
        XCTAssertEqual(manifest.timeMap.outputDuration, 3.5, accuracy: 1e-9)
        try ProjectStore.saveEvents(RecordedEvents(), to: dir)
        try ProjectStore.saveManifest(manifest, to: dir)
        var project = try ProjectStore.load(dir)
        XCTAssertEqual(project.manifest.edits, manifest.edits)

        /// 青い四角の中心の x（0...1）。青い四角が無ければ nil
        func blueCenter(_ generator: AVAssetImageGenerator, at seconds: Double) async throws -> Double? {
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
            return count > 10 ? Double(sum) / Double(count) / Double(p.width) : nil
        }
        /// 画面の中ほどが黒いか
        func isBlack(_ generator: AVAssetImageGenerator, at seconds: Double) async throws -> Bool {
            let cg = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            let p = pixels(CIImage(cgImage: cg), size: CGSize(width: cg.width, height: cg.height))
            for y in stride(from: p.height / 4, to: p.height * 3 / 4, by: 37) {
                for x in stride(from: p.width / 8, to: p.width * 7 / 8, by: 41) {
                    let i = (y * p.width + x) * 4
                    if p.data[i] > 24 || p.data[i + 1] > 24 || p.data[i + 2] > 24 { return false }
                }
            }
            return true
        }
        func open(_ url: URL) -> AVAssetImageGenerator {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return generator
        }
        /// 元の録画のその時刻での、青い四角の中心の x（0...1）
        func expected(source t: Double) -> Double {
            let progress = min(1, t * 30 / 119)
            return (40 + progress * 1440 + 40) / 1600
        }
        let frame = 1.0 / 119 * 1440 / 1600

        // 空白を残したまま書き出す
        let out = root.appendingPathComponent("edits-gap.mp4")
        try await Exporter().export(project: project, to: out) { _ in }
        var asset = AVURLAsset(url: out)
        var seconds = try await asset.load(.duration).seconds
        XCTAssertEqual(seconds, 3.5, accuracy: 0.12)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
        var generator = open(out)
        // 削除の前：そのまま
        var x = try await blueCenter(generator, at: 0.5)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 0.5), accuracy: frame * 2)
        // 空白：黒
        let black = try await isBlack(generator, at: 1.5)
        XCTAssertTrue(black, "空白は黒になる")
        // 空白の後：タイムライン 2.25 秒は、元の 2.25 秒
        x = try await blueCenter(generator, at: 2.25)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 2.25), accuracy: frame * 2)
        // 2 倍速の中：タイムライン 2.75 秒は、元の 3.0 秒
        x = try await blueCenter(generator, at: 2.75)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 3.0), accuracy: frame * 4)
        // 2 倍速の後：タイムライン 3.25 秒は、元の 3.75 秒
        x = try await blueCenter(generator, at: 3.25)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 3.75), accuracy: frame * 3)
        print("EXPORTED: \(out.path)")

        // 空白を削除すると、後ろが詰まる
        XCTAssertTrue(manifest.deleteTimelineItem(try XCTUnwrap(manifest.timelineItem(at: 1.5)).item.id))
        XCTAssertEqual(manifest.timeMap.outputDuration, 2.5, accuracy: 1e-9)
        try ProjectStore.saveManifest(manifest, to: dir)
        project = try ProjectStore.load(dir)
        let closed = root.appendingPathComponent("edits-closed.mp4")
        try await Exporter().export(project: project, to: closed) { _ in }
        asset = AVURLAsset(url: closed)
        seconds = try await asset.load(.duration).seconds
        XCTAssertEqual(seconds, 2.5, accuracy: 0.12)
        generator = open(closed)
        x = try await blueCenter(generator, at: 0.5)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 0.5), accuracy: frame * 2)
        x = try await blueCenter(generator, at: 1.25)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 2.25), accuracy: frame * 2)
        x = try await blueCenter(generator, at: 1.75)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 3.0), accuracy: frame * 4)
        x = try await blueCenter(generator, at: 2.25)
        XCTAssertEqual(try XCTUnwrap(x), expected(source: 3.75), accuracy: frame * 3)
        print("EXPORTED: \(closed.path)")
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

    /// 最近使ったプロジェクトの並びは、録画した日時の新しい順。開いても入れ替わらない
    func testRecentProjects() throws {
        let suite = "katsuben-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: dir) }
        var urls: [URL] = []
        for (i, name) in ["old", "middle", "new"].enumerated() {
            let url = dir.appendingPathComponent("\(name).katsuben")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var manifest = ProjectManifest()
            manifest.createdAt = Date(timeIntervalSince1970: 1_800_000_000 + Double(i) * 600)
            try ProjectStore.saveManifest(manifest, to: url)
            urls.append(url)
        }
        let names = { ProjectStore.recentProjects(defaults: defaults).map { $0.deletingPathExtension().lastPathComponent } }
        XCTAssertEqual(names(), [])
        // どの順に開いても、並びは同じ
        for order in [[0, 1, 2], [2, 1, 0], [1, 2, 0], [0, 0, 2, 1, 0]] {
            for i in order { ProjectStore.noteRecent(urls[i], defaults: defaults) }
            XCTAssertEqual(names(), ["new", "middle", "old"], "\(order)")
        }
        // フォルダの中のプロジェクトを、まとめて覚える。プロジェクトでないものは数えない
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("not-a-project"), withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("file.txt"))
        XCTAssertEqual(ProjectStore.projects(in: dir).map { $0.deletingPathExtension().lastPathComponent }, ["new", "middle", "old"])
        XCTAssertEqual(ProjectStore.projects(in: urls[0]), [])
        defaults.removeObject(forKey: "recentProjects")
        XCTAssertEqual(names(), [])
        ProjectStore.noteRecent(contentsOf: ProjectStore.projects(in: dir), defaults: defaults)
        XCTAssertEqual(names(), ["new", "middle", "old"])
        // 消えたプロジェクトは出さない
        try FileManager.default.removeItem(at: urls[1])
        XCTAssertEqual(names(), ["new", "old"])
        // 覚えるのは 20 件まで。開いたのがいちばん古いものから外す
        for i in 0..<20 { ProjectStore.noteRecent(dir.appendingPathComponent("missing-\(i).katsuben"), defaults: defaults) }
        XCTAssertEqual(names(), [])
        ProjectStore.noteRecent(urls[0], defaults: defaults)
        XCTAssertEqual(names(), ["old"])
    }

    func testKeyBadges() {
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

    func testMouseIndicator() throws {
        var events = RecordedEvents()
        events.clicks = [
            ClickEvent(t: 1.0, x: 0.5, y: 0.5, button: 0, count: 1),
            ClickEvent(t: 1.2, x: 0.5, y: 0.5, button: 0, count: 2),
            ClickEvent(t: 2.0, x: 0.5, y: 0.5, button: 1, count: 1, modifiers: ["⌘"]),
            ClickEvent(t: 3.0, x: 0.5, y: 0.5, button: 2),
            ClickEvent(t: 3.5, x: 0.5, y: 0.5, button: 4),
        ]
        events.scrolls = [
            ScrollEvent(t: 4, end: 4.8, x: 0.5, y: 0.5, dx: 0, dy: -30),
            ScrollEvent(t: 6, end: 6.2, x: 0.5, y: 0.5, dx: 0, dy: 0.2, kind: .pinch),
            ScrollEvent(t: 7, end: 7.1, x: 0.5, y: 0.5, dx: 0, dy: 12, modifiers: ["⌃"]),
        ]

        // 何もしていないあいだは、どこも塗らない
        XCTAssertTrue(MouseIndicatorState(events: events, at: 0.5).isIdle)
        // 左クリックは左のボタンだけ
        var s = MouseIndicatorState(events: events, at: 1.05)
        XCTAssertEqual(s.left, 1)
        XCTAssertEqual(s.right, 0)
        XCTAssertEqual(s.label, "")
        // ダブルクリックは、もう一度押して「×2」を添える。あいだでいったん弱まる
        XCTAssertLessThan(MouseIndicatorState(events: events, at: 1.19).left, 0.8)
        s = MouseIndicatorState(events: events, at: 1.25)
        XCTAssertEqual(s.left, 1)
        XCTAssertEqual(s.label, "×2")
        // 右クリックは右のボタン。押していた修飾キーを添える
        s = MouseIndicatorState(events: events, at: 2.05)
        XCTAssertEqual(s.right, 1)
        XCTAssertEqual(s.left, 0)
        XCTAssertEqual(s.label, "⌘")
        // 押したあとは、すぐに元へ戻る。文字はもう少し残る
        XCTAssertEqual(MouseIndicatorState(events: events, at: 2.25).right, 0.5, accuracy: 0.01)
        s = MouseIndicatorState(events: events, at: 2.5)
        XCTAssertEqual(s.right, 0)
        XCTAssertEqual(s.label, "⌘")
        XCTAssertEqual(MouseIndicatorState(events: events, at: 2.8).label, "")
        // ホイールのクリックと、そのほかのボタン
        XCTAssertEqual(MouseIndicatorState(events: events, at: 3.05).middle, 1)
        s = MouseIndicatorState(events: events, at: 3.55)
        XCTAssertEqual(s.side, 1)
        XCTAssertEqual(s.middle, 0)
        // スクロールは、回しているあいだ続く。止めると消えていく
        s = MouseIndicatorState(events: events, at: 4.4)
        XCTAssertEqual(s.wheel?.kind, .scroll)
        XCTAssertEqual(s.wheel?.direction, 1)
        XCTAssertEqual(s.wheel?.strength, 1)
        XCTAssertFalse(s.isIdle)
        XCTAssertEqual(try XCTUnwrap(MouseIndicatorState(events: events, at: 4.95).wheel).strength, 0.5, accuracy: 0.01)
        XCTAssertNil(MouseIndicatorState(events: events, at: 5.2).wheel)
        // ピンチ
        s = MouseIndicatorState(events: events, at: 6.1)
        XCTAssertEqual(s.wheel?.kind, .pinch)
        XCTAssertEqual(s.wheel?.direction, 0)
        // 修飾キーを押しながらのスクロール
        s = MouseIndicatorState(events: events, at: 7.05)
        XCTAssertEqual(s.wheel?.direction, 0)
        XCTAssertEqual(s.label, "⌃")

        // 画面の隅に図を描く。押したボタンだけが色で塗られる
        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 10
        manifest.canvas.background = .solid
        manifest.canvas.colorA = RGBA(0, 0, 1)
        // 既定は、マウス操作が右上、キー入力が中央上。以下は左下に置いて確かめる
        XCTAssertEqual(manifest.mouse.anchor, .topRight)
        XCTAssertEqual(manifest.keys.anchor, .topCenter)
        manifest.mouse.anchor = .bottomLeft
        let canvas = CGSize(width: 1280, height: 720)
        let renderer = FrameRenderer()
        func frame(_ time: Double, _ manifest: ProjectManifest) -> CIImage {
            renderer.render(screen: nil, camera: nil, time: time, state: RenderState(manifest: manifest, events: events), canvas: canvas)
        }
        // 図の高さは 720 × 0.11 = 79、幅は 51。左下の角から 22 + 3 の位置に本体がある
        func color(_ image: CIImage, x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
            let q = pixels(image, size: canvas)
            let j = ((q.height - 1 - y) * q.width + x) * 4
            return (Int(q.data[j]), Int(q.data[j + 1]), Int(q.data[j + 2]))
        }
        let leftButton = (x: 35, y: 90), rightButton = (x: 66, y: 90), palm = (x: 50, y: 45)
        var image = frame(1.05, manifest)
        var c = color(image, x: leftButton.x, y: leftButton.y)
        XCTAssertGreaterThan(c.r, 200, "左のボタンが塗られる")
        XCTAssertLessThan(c.b, 90)
        c = color(image, x: rightButton.x, y: rightButton.y)
        XCTAssertLessThan(c.r, 80, "右のボタンは塗られない")
        image = frame(2.05, manifest)
        XCTAssertGreaterThan(color(image, x: rightButton.x, y: rightButton.y).r, 200, "右のボタンが塗られる")
        XCTAssertLessThan(color(image, x: leftButton.x, y: leftButton.y).r, 80)
        // 何もしていないときも、図そのものは出ている
        c = color(frame(0.5, manifest), x: palm.x, y: palm.y)
        XCTAssertLessThan(c.b, 120, "本体の暗い色")
        // 表示を切ると出ない。位置を変えると、そこには出ない
        var hidden = manifest
        hidden.mouse.enabled = false
        XCTAssertGreaterThan(color(frame(1.05, hidden), x: palm.x, y: palm.y).b, 240)
        var moved = manifest
        moved.mouse.anchor = .topRight
        XCTAssertGreaterThan(color(frame(1.05, moved), x: palm.x, y: palm.y).b, 240)
        XCTAssertLessThan(color(frame(1.05, moved), x: 1280 - 1 - palm.x, y: 720 - 22 - 3 - 79 + 20).b, 120)
        // マウス操作の記録が無い録画では出さない
        let empty = renderer.render(screen: nil, camera: nil, time: 1, state: RenderState(manifest: manifest, events: RecordedEvents()), canvas: canvas)
        XCTAssertGreaterThan(color(empty, x: palm.x, y: palm.y).b, 240)

        // 目で確かめるための一覧（KATSUBEN_TEST_OUT があるときだけ）
        if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
            var big = manifest
            big.mouse.size = 0.3
            big.canvas.colorA = RGBA(0.2, 0.45, 0.4)
            let times = [0.5, 1.05, 1.25, 2.05, 3.05, 3.55, 4.1, 4.3, 6.05, 6.2, 7.05]
            let cell = CGRect(x: 0, y: 0, width: 190, height: 330)
            var sheet = CIImage.empty()
            for (i, time) in times.enumerated() {
                sheet = frame(time, big).cropped(to: cell).transformed(by: CGAffineTransform(translationX: cell.width * CGFloat(i), y: 0)).composited(over: sheet)
            }
            try writePNG(sheet, size: CGSize(width: cell.width * CGFloat(times.count), height: cell.height), to: URL(fileURLWithPath: out).appendingPathComponent("mouse-indicator.png"))
            try writePNG(frame(2.05, manifest), size: canvas, to: URL(fileURLWithPath: out).appendingPathComponent("mouse-frame.png"))
        }

        // 保存して読み直せる。スクロールや押した回数の無い、以前の録画も読める
        let before = LanguageSettings.current
        defer { LanguageSettings.shared.override(before) }
        LanguageSettings.shared.override(.ja)
        XCTAssertEqual(try JSONDecoder().decode(RecordedEvents.self, from: JSONEncoder().encode(events)), events)
        let old = try JSONDecoder().decode(RecordedEvents.self, from: Data(#"{"mouse":[],"clicks":[{"t":1,"x":0.5,"y":0.5,"button":1}],"keys":[]}"#.utf8))
        XCTAssertEqual(old.clicks.first?.label, "右クリック")
        XCTAssertTrue(old.scrolls.isEmpty)
        XCTAssertEqual(MouseIndicatorState(events: old, at: 1.05).right, 1)

        // 以前のプロジェクト：マウス操作の切り替えは、キー表示の設定の中にあった
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: JSONEncoder().encode(moved)).mouse, moved.mouse)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ProjectManifest())) as? [String: Any])
        XCTAssertNotNil(object["mouse"])
        object["mouse"] = nil
        XCTAssertTrue(try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object)).mouse.enabled)
        var oldKeys = try XCTUnwrap(object["keys"] as? [String: Any])
        oldKeys["showMouse"] = false
        object["keys"] = oldKeys
        let migrated = try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(migrated.mouse.enabled)
        XCTAssertTrue(migrated.keys.enabled)
    }

    /// ゲームコントローラーの操作の表示。記録は「変わったときの状態」で、次の記録まで同じ状態が続く
    func testGamepadIndicator() throws {
        var events = RecordedEvents()
        events.gamepad = [
            GamepadSample(t: 0),
            GamepadSample(t: 1.0, buttons: [.south]),
            GamepadSample(t: 1.5),
            GamepadSample(t: 2.0, buttons: [.east, .up]),
            GamepadSample(t: 2.5),
            GamepadSample(t: 3.0, lx: 1, ly: 0, rt: 0.5),
            GamepadSample(t: 4.0, buttons: [.leftShoulder, .leftStick], lt: 1),
            GamepadSample(t: 5.0),
        ]
        XCTAssertTrue(events.hasGamepadInput)
        XCTAssertFalse(events.isEmpty)
        XCTAssertNil(events.gamepad.index(at: -0.1))
        XCTAssertEqual(events.gamepad.index(at: 0), 0)
        XCTAssertEqual(events.gamepad.index(at: 1.2), 1)
        XCTAssertEqual(events.gamepad.index(at: 99), 7)

        // 押しているあいだは 1。離すと、0.2 秒かけて消える
        XCTAssertTrue(GamepadIndicatorState(events: events, at: -1).isIdle)
        XCTAssertTrue(GamepadIndicatorState(events: events, at: 0.5).isIdle)
        var s = GamepadIndicatorState(events: events, at: 1.2)
        XCTAssertEqual(s.level(.south), 1)
        XCTAssertEqual(s.level(.east), 0)
        XCTAssertFalse(s.isIdle)
        XCTAssertEqual(GamepadIndicatorState(events: events, at: 1.55).level(.south), 0.75, accuracy: 0.01)
        XCTAssertTrue(GamepadIndicatorState(events: events, at: 1.8).isIdle)
        s = GamepadIndicatorState(events: events, at: 2.1)
        XCTAssertEqual(s.level(.east), 1)
        XCTAssertEqual(s.level(.up), 1)
        XCTAssertEqual(s.level(.south), 0)
        // スティックとトリガーは、そのときの値
        s = GamepadIndicatorState(events: events, at: 3.5)
        XCTAssertEqual(s.leftStick, CGPoint(x: 1, y: 0))
        XCTAssertEqual(s.rightTrigger, 0.5)
        XCTAssertEqual(s.leftTrigger, 0)
        XCTAssertFalse(s.isIdle)
        s = GamepadIndicatorState(events: events, at: 4.5)
        XCTAssertEqual(s.level(.leftShoulder), 1)
        XCTAssertEqual(s.level(.leftStick), 1)
        XCTAssertEqual(s.leftTrigger, 1)
        XCTAssertEqual(s.leftStick, .zero)
        XCTAssertTrue(GamepadIndicatorState(events: events, at: 6).isIdle)
        XCTAssertTrue(GamepadIndicatorState(events: RecordedEvents(), at: 1).isIdle)

        // 画面の隅に図を描く
        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 10
        manifest.canvas.background = .solid
        manifest.canvas.colorA = RGBA(0, 0, 1)
        XCTAssertEqual(manifest.mouse.device, .mouse, "既定はマウス")
        manifest.mouse.device = .gamepad
        manifest.mouse.anchor = .bottomLeft
        let canvas = CGSize(width: 1280, height: 720)
        let renderer = FrameRenderer()
        func frame(_ time: Double, _ manifest: ProjectManifest, _ events: RecordedEvents) -> CIImage {
            renderer.render(screen: nil, camera: nil, time: time, state: RenderState(manifest: manifest, events: events), canvas: canvas)
        }
        // 図の高さは 720 × 0.11 × 1.3 = 103。左下の角から 22 + 4 の位置に本体がある
        let height = FrameRenderer.gamepadHeight(settings: manifest.mouse, unit: 720).rounded()
        XCTAssertEqual(height, 103)
        let layout = GamepadGlyph.Layout(height: height)
        func color(_ image: CIImage, _ point: CGPoint) -> (r: Int, g: Int, b: Int) {
            let q = pixels(image, size: canvas)
            let x = Int((point.x + 26).rounded()), y = Int((point.y + 26).rounded())
            let j = ((q.height - 1 - y) * q.width + x) * 4
            return (Int(q.data[j]), Int(q.data[j + 1]), Int(q.data[j + 2]))
        }
        let palm = layout.point(0.5, 0.42)
        var image = frame(1.2, manifest, events)
        XCTAssertGreaterThan(color(image, layout.face(.south)).r, 200, "下のボタンが塗られる")
        XCTAssertLessThan(color(image, layout.face(.south)).b, 90)
        XCTAssertLessThan(color(image, layout.face(.east)).r, 80, "右のボタンは塗られない")
        XCTAssertLessThan(color(image, palm).b, 120, "本体の暗い色")
        image = frame(2.1, manifest, events)
        XCTAssertGreaterThan(color(image, layout.face(.east)).r, 200, "右のボタンが塗られる")
        XCTAssertLessThan(color(image, layout.face(.south)).r, 80)
        let up = layout.dpadArm(.up), down = layout.dpadArm(.down)
        XCTAssertGreaterThan(color(image, CGPoint(x: up.midX, y: up.midY)).r, 200, "十字キーの上が塗られる")
        XCTAssertLessThan(color(image, CGPoint(x: down.midX, y: down.midY)).r, 80)
        // スティックのつまみは、倒した向きへ動いて塗られる。トリガーは、押し込んだぶんだけ下から塗られる
        image = frame(3.5, manifest, events)
        let leftStick = layout.stick(left: true)
        XCTAssertGreaterThan(color(image, CGPoint(x: leftStick.x + layout.stickTravel, y: leftStick.y)).r, 200)
        XCTAssertLessThan(color(image, layout.stick(left: false)).r, 80, "右のスティックは塗られない")
        let trigger = layout.trigger(left: false)
        XCTAssertGreaterThan(color(image, CGPoint(x: trigger.midX, y: trigger.minY + trigger.height * 0.3)).r, 200)
        XCTAssertLessThan(color(image, CGPoint(x: trigger.midX, y: trigger.minY + trigger.height * 0.72)).r, 80)
        image = frame(4.5, manifest, events)
        let shoulder = layout.shoulder(left: true)
        XCTAssertGreaterThan(color(image, CGPoint(x: shoulder.midX, y: shoulder.midY)).r, 200, "左上のボタンが塗られる")
        XCTAssertGreaterThan(color(image, leftStick).r, 200, "押し込んだスティックが塗られる")
        // 何もしていないときも、図そのものは出ている
        XCTAssertLessThan(color(frame(0.5, manifest, events), palm).b, 120)
        // 表示を切ると出ない。機器がマウスなら、コントローラーの図は出ない（この録画には、マウス操作の記録も無い）
        var hidden = manifest
        hidden.mouse.enabled = false
        XCTAssertGreaterThan(color(frame(1.2, hidden, events), palm).b, 240)
        var mouse = manifest
        mouse.mouse.device = .mouse
        XCTAssertGreaterThan(color(frame(1.2, mouse, events), palm).b, 240)
        // コントローラーの記録が無い録画では出さない
        XCTAssertGreaterThan(color(frame(1.2, manifest, RecordedEvents()), palm).b, 240)

        // 目で確かめるための一覧（KATSUBEN_TEST_OUT があるときだけ）
        if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
            var big = manifest
            big.mouse.size = 0.22
            big.canvas.colorA = RGBA(0.2, 0.45, 0.4)
            var all = events
            all.gamepad += [
                GamepadSample(t: 6, buttons: [.north, .west, .down, .left, .right, .rightShoulder, .menu, .options, .home, .rightStick], lx: -0.7, ly: 0.7, rx: 0.3, ry: -1, lt: 0.3, rt: 1),
                GamepadSample(t: 7),
            ]
            let times = [0.5, 1.2, 1.6, 2.1, 3.5, 4.5, 6.5]
            let cell = CGRect(x: 0, y: 0, width: 360, height: 260)
            var sheet = CIImage.empty()
            for (i, time) in times.enumerated() {
                sheet = frame(time, big, all).cropped(to: cell).transformed(by: CGAffineTransform(translationX: cell.width * CGFloat(i % 4), y: cell.height * CGFloat(1 - i / 4))).composited(over: sheet)
            }
            try writePNG(sheet, size: CGSize(width: cell.width * 4, height: cell.height * 2), to: URL(fileURLWithPath: out).appendingPathComponent("gamepad-indicator.png"))
            try writePNG(frame(2.1, manifest, events), size: canvas, to: URL(fileURLWithPath: out).appendingPathComponent("gamepad-frame.png"))
        }

        // 保存して読み直せる。動かしていないスティックやトリガーの値は、書かない
        XCTAssertEqual(try JSONDecoder().decode(RecordedEvents.self, from: JSONEncoder().encode(events)), events)
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(events)) as? [String: Any])
        let samples = try XCTUnwrap(stored["gamepad"] as? [[String: Any]])
        XCTAssertEqual(Set(samples[0].keys), ["t"])
        XCTAssertEqual(Set(samples[1].keys), ["t", "buttons"])
        XCTAssertEqual(Set(samples[5].keys), ["t", "lx", "rt"])
        // コントローラーの記録が無い、以前の録画も読める
        let old = try JSONDecoder().decode(RecordedEvents.self, from: Data(#"{"mouse":[],"clicks":[],"keys":[]}"#.utf8))
        XCTAssertTrue(old.gamepad.isEmpty)
        XCTAssertFalse(old.hasGamepadInput)
        // 手で書き換えたファイル：時刻順に並べ直し、値は範囲に収め、知らないボタンのビットがあっても読む
        let odd = try JSONDecoder().decode(RecordedEvents.self, from: Data(#"{"gamepad":[{"t":2,"lx":1e300,"lt":-5},{"t":1,"buttons":1048577,"ry":-9}]}"#.utf8))
        XCTAssertEqual(odd.gamepad.map(\.t), [1, 2])
        XCTAssertEqual(odd.gamepad[0].ry, -1)
        XCTAssertEqual(odd.gamepad[1].lx, 1)
        XCTAssertEqual(odd.gamepad[1].lt, 0)
        XCTAssertEqual(GamepadIndicatorState(events: odd, at: 1.5).level(.south), 1)
        XCTAssertFalse(frame(1.5, manifest, odd).extent.isEmpty)

        // 設定：機器の項目が無い、以前のプロジェクトはマウス。ほかの値はそのまま残る。知らない機器もマウス
        var custom = ProjectManifest()
        custom.mouse.device = .gamepad
        custom.mouse.anchor = .bottomRight
        custom.mouse.size = 0.2
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: JSONEncoder().encode(custom)).mouse, custom.mouse)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(custom)) as? [String: Any])
        var saved = try XCTUnwrap(object["mouse"] as? [String: Any])
        XCTAssertEqual(saved["device"] as? String, "gamepad")
        saved["device"] = nil
        object["mouse"] = saved
        var loaded = try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object)).mouse
        XCTAssertEqual(loaded.device, .mouse)
        XCTAssertEqual(loaded.anchor, .bottomRight)
        XCTAssertEqual(loaded.size, 0.2)
        saved["device"] = "steeringWheel"
        object["mouse"] = saved
        loaded = try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object)).mouse
        XCTAssertEqual(loaded.device, .mouse)
        XCTAssertEqual(loaded.size, 0.2)

        // 記録する側：スティックの遊びより小さい傾きは 0。値は小数 2 桁
        XCTAssertTrue(GamepadRecorder.stick(x: 0.05, y: -0.08) == (0, 0))
        XCTAssertTrue(GamepadRecorder.stick(x: 0.70711, y: -0.5) == (0.71, -0.5))
        XCTAssertTrue(GamepadRecorder.stick(x: .nan, y: 1) == (0, 0))
        XCTAssertEqual(GamepadRecorder.trigger(0.02), 0)
        XCTAssertEqual(GamepadRecorder.trigger(0.456), 0.46)
        XCTAssertEqual(GamepadRecorder.trigger(7), 1)
        // 録画の先頭の時刻を 0 にする。録画より前の最後の状態は、t = 0 として残す。録画より後は捨てる
        let raw = [
            GamepadSample(t: 98), GamepadSample(t: 99, buttons: [.west]), GamepadSample(t: 101),
            GamepadSample(t: 103, buttons: [.north]), GamepadSample(t: 120, buttons: [.south]),
        ]
        let finalized = GamepadRecorder.finalize(raw, origin: 100, duration: 10)
        XCTAssertEqual(finalized.map(\.t), [0, 1, 3])
        XCTAssertEqual(finalized.map(\.buttons), [[.west], [], [.north]])
        // つないだだけで、何も操作していない録画は、空にする
        XCTAssertTrue(GamepadRecorder.finalize([GamepadSample(t: 99), GamepadSample(t: 101)], origin: 100, duration: 10).isEmpty)
        XCTAssertTrue(GamepadRecorder.finalize([], origin: 100, duration: 10).isEmpty)
    }
}

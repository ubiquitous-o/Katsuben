import AVFoundation
import CoreImage
import simd
@testable import KatsubenKit
import XCTest

/// 実物の 3D モデル（VRM）で描く。アプリに入っているサンプルで確かめるものは、いつも動く。
/// ほかは、KATSUBEN_TEST_VRM（ファイルの場所）を入れたときだけ動く。
/// KATSUBEN_TEST_OUT（出力先）も入れると、描いた絵を書き出す
final class VRMModelTests: XCTestCase {
    private func render(_ model: AvatarModel, _ request: AvatarModelRequest) async throws -> CIImage {
        let image: CIImage? = await withCheckedContinuation { continuation in
            model.render(request) { continuation.resume(returning: $0) }
        }
        return try XCTUnwrap(image, "絵が描けない")
    }

    private func pixel(_ image: CIImage, x: CGFloat, y: CGFloat) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        KatsubenCompositor.context.render(image, toBitmap: &data, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return data
    }

    func testRenderModel() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["KATSUBEN_TEST_VRM"] else { throw XCTSkip("KATSUBEN_TEST_VRM が無い") }
        let model = try await AvatarModel.load(url: URL(fileURLWithPath: path))
        print("INFO", model.info)
        XCTAssertFalse(model.info.format.isEmpty)

        var sheet: [CIImage] = []
        for zoom in [0.75, 0.5, 0.0] {
            let height = 480
            let width = Int((Double(height) * AvatarSettings.aspect(zoom: zoom)).rounded())
            var request = AvatarModelRequest(time: 1, width: width, height: height, zoom: zoom, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0.6)
            let start = Date()
            let quiet = try await render(model, request)
            XCTAssertEqual(quiet.extent, CGRect(x: 0, y: 0, width: width, height: height))
            // 角は透明、まんなかはモデルが映る
            XCTAssertEqual(pixel(quiet, x: 1, y: CGFloat(height) - 2)[3], 0, "背景は透明")
            XCTAssertGreaterThan(pixel(quiet, x: CGFloat(width) / 2, y: CGFloat(height) * 0.5)[3], 200, "モデルが映る")
            request.time = 1 + 1.0 / 60
            request.mouth = 1
            request.blink = 1
            let talking = try await render(model, request)
            print("TIME", zoom, Date().timeIntervalSince(start) / 2)
            sheet.append(quiet)
            sheet.append(talking)
        }
        // 続けて描いて、速さを測る
        let start = Date()
        for i in 0..<60 {
            let t = 2 + Double(i) / 60
            _ = try await render(model, AvatarModelRequest(time: t, width: 432, height: 480, zoom: 0.5, mouth: 0.5 + 0.5 * sin(t * 20), blink: 0, hop: 0, talk: 0, motion: 0.6))
        }
        print("PER FRAME", Date().timeIntervalSince(start) / 60)
        // 2 秒ぶん続けて描いたあと（髪や服のゆれが落ち着いた姿）
        var settled: CIImage?
        for i in 0..<120 {
            settled = try await render(model, AvatarModelRequest(time: 3 + Double(i) / 60, width: 264, height: 480, zoom: 0, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0.6))
        }
        if let settled { sheet.append(settled) }
        // 時刻が飛んでも（シーク）、描ける
        _ = try await render(model, AvatarModelRequest(time: 0.2, width: 264, height: 480, zoom: 0, mouth: 0, blink: 0, hop: 1, talk: 0, motion: 1))

        // 話しているあいだの身ぶり（腕・足）と、話し始めの跳ね。続けて描いて、0.4 秒おきに抜き出す
        var motion: [CIImage] = []
        for i in 0..<300 {
            let t = 10 + Double(i) / 60
            // 前半は話している。後半は黙る。途中で 1 回、話し始めの跳ねを入れる
            let talk = i < 190 ? min(Double(i) / 12, 1) : max(1 - Double(i - 190) / 30, 0)
            let hop = (60..<77).contains(i) ? sin(.pi * Double(i - 60) / 17) : 0
            let request = AvatarModelRequest(time: t, width: 264, height: 480, zoom: 0, mouth: talk * (0.5 + 0.5 * sin(t * 20)), blink: 0, hop: hop, talk: talk, motion: 1)
            let image = try await render(model, request)
            if i % 24 == 0 || i == 68 { motion.append(image) }
        }
        // 動きを 0 にすると、身ぶりは付かない（描けることだけ確かめる）
        _ = try await render(model, AvatarModelRequest(time: 20, width: 264, height: 480, zoom: 0, mouth: 1, blink: 0, hop: 1, talk: 1, motion: 0))

        if let out = env["KATSUBEN_TEST_OUT"] {
            var x: CGFloat = 0
            var image = CIImage.empty()
            for part in motion {
                image = part.transformed(by: CGAffineTransform(translationX: x, y: 0)).composited(over: image)
                x += part.extent.width
            }
            let rect = CGRect(x: 0, y: 0, width: x, height: 480)
            image = image.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: rect))
            let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: rect))
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out).appendingPathComponent("vrm-motion-\(name).png"))
        }

        if let out = env["KATSUBEN_TEST_OUT"] {
            // 並べて 1 枚にする（灰色の地に置いて、透明な部分がわかるようにする）
            var x: CGFloat = 0
            var image = CIImage.empty()
            for part in sheet {
                image = part.transformed(by: CGAffineTransform(translationX: x, y: 0)).composited(over: image)
                x += part.extent.width + 8
            }
            let rect = CGRect(x: 0, y: 0, width: x, height: 480)
            image = image.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: rect))
            let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: rect))
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out).appendingPathComponent("vrm-\(name).png"))
        }
    }

    /// アニメーションの付け方ごとの絵：自動（気分・強調・体のアニメーション）、カメラ映像の姿勢
    func testMotionModes() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["KATSUBEN_TEST_VRM"] else { throw XCTSkip("KATSUBEN_TEST_VRM が無い") }
        let model = try await AvatarModel.load(url: URL(fileURLWithPath: path))
        let width = 300, height = 480

        /// 同じ調子をしばらく続けて描き（髪や服のゆれを落ち着かせる）、最後の 1 枚を返す
        func settled(_ change: (inout AvatarModelRequest) -> Void) async throws -> CIImage {
            var image: CIImage?
            for i in 0..<20 {
                var request = AvatarModelRequest(time: 30 + Double(i) / 60, width: width, height: height, zoom: 0, mouth: 0.6, blink: 0, hop: 0, talk: 1, motion: 0.8)
                change(&request)
                image = try await render(model, request)
            }
            return try XCTUnwrap(image)
        }

        var cells: [CIImage] = []
        // 自動：気分ごと
        cells.append(try await settled { _ in })
        cells.append(try await settled { $0.cue = AvatarCue(mood: AvatarMood(joy: 1)) })
        cells.append(try await settled { $0.cue = AvatarCue(mood: AvatarMood(anger: 1)) })
        cells.append(try await settled { $0.cue = AvatarCue(mood: AvatarMood(sorrow: 1)) })
        cells.append(try await settled { $0.cue = AvatarCue(mood: AvatarMood(surprise: 1)) })
        cells.append(try await settled { $0.cue = AvatarCue(mood: AvatarMood(question: 1)) })
        // 自動：強く言った所（左右の手をかわるがわる）と、高い声
        cells.append(try await settled { $0.cue = AvatarCue(intonation: 1, emphasis: 0.7, beat: 0) })
        cells.append(try await settled { $0.cue = AvatarCue(intonation: -1, emphasis: 0.7, beat: 1) })
        // 自動：体のアニメーションの姿勢。体の左の腕（画面の右側）を、横から上へ上げる
        var raised = AvatarMotionPose()
        raised.rotations[AvatarMotionBone.leftUpperArm.index] = simd_quatf(angle: 1.1, axis: SIMD3(0, 0, 1))
        raised.rotations[AvatarMotionBone.rightUpperArm.index] = simd_quatf(angle: 1.2, axis: SIMD3(0, 0, 1))
        let gesture = try await settled { $0.gesture = raised }
        cells.append(gesture)
        // 重みが 0 なら、ふだんの姿勢のまま
        raised.weight = 0
        let unused = try await settled { $0.gesture = raised }
        cells.append(unused)
        // カメラ映像：頭を画面の右へ向け、体を傾け、画面右側の腕を横から上へ、左側の腕を前へ
        var body = AvatarBodyPose()
        body.head = 1
        body.torso = 1
        body.headYaw = 0.5
        body.headRoll = 0.15
        body.lean = 0.12
        body.shiftX = 0.3
        body.screenRight = .init(upper: simd_normalize(SIMD3(0.9, 0.3, 0.1)), lower: simd_normalize(SIMD3(0.1, 1, 0.1)), weight: 1, lowerWeight: 1)
        body.screenLeft = .init(upper: simd_normalize(SIMD3(-0.2, -0.8, 0.5)), lower: simd_normalize(SIMD3(0.3, 0.2, 0.9)), weight: 1, lowerWeight: 1)
        let camera = try await settled {
            $0.mode = .camera
            $0.body = body
        }
        cells.append(camera)
        // カメラ映像に人が映っていないあいだは、自動の動き
        cells.append(try await settled {
            $0.mode = .camera
            $0.body = AvatarBodyPose.none
        })

        // 画面右側の腕を上げた絵では、右上に腕が映る（ふだんは何も無い所）
        let handX = CGFloat(width) * 0.86, handY = CGFloat(height) * 0.8
        XCTAssertEqual(pixel(cells[0], x: handX, y: handY)[3], 0, "ふだんは腕が無い所")
        var found = false
        for dx in stride(from: -60.0, through: 30.0, by: 6) {
            for dy in stride(from: -90.0, through: 80.0, by: 6) where pixel(camera, x: handX + dx, y: handY + dy)[3] > 200 { found = true }
        }
        XCTAssertTrue(found, "上げた腕が映る")
        // 体のアニメーションで上げた腕も、右上に映る。重みが 0 なら映らない
        found = false
        for dx in stride(from: -60.0, through: 30.0, by: 6) {
            for dy in stride(from: -90.0, through: 80.0, by: 6) where pixel(gesture, x: handX + dx, y: handY + dy)[3] > 200 { found = true }
        }
        XCTAssertTrue(found, "体のアニメーションで上げた腕が映る")
        XCTAssertEqual(pixel(unused, x: handX, y: handY)[3], 0, "重みが 0 なら、腕は上がらない")

        if let out = env["KATSUBEN_TEST_OUT"] {
            var x: CGFloat = 0
            var image = CIImage.empty()
            for part in cells {
                image = part.transformed(by: CGAffineTransform(translationX: x, y: 0)).composited(over: image)
                x += part.extent.width
            }
            let rect = CGRect(x: 0, y: 0, width: x, height: CGFloat(height))
            image = image.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: rect))
            let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: rect))
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out).appendingPathComponent("vrm-modes-\(name).png"))
        }
    }

    /// アプリに入っている体のアニメーションを、3D モデルに写して描く
    func testBuiltinGestures() async throws {
        let wanted = Set((ProcessInfo.processInfo.environment["KATSUBEN_TEST_GESTURES"] ?? "").split(separator: ",").map(String.init))
        let clips = AvatarMotionLibrary.builtin.filter { wanted.isEmpty || wanted.contains($0.name) }
        XCTAssertFalse(clips.isEmpty)
        try await gestureSheet(clips, file: "vrm-builtin.png")
    }

    /// アニメーションごとに 1 段、はじめから終わりまでを 7 枚に分けて描く。KATSUBEN_TEST_OUT があれば、絵を書き出す
    private func gestureSheet(_ clips: [AvatarMotionClip], file: String, columns: Int = 7) async throws {
        let env = ProcessInfo.processInfo.environment
        let url = env["KATSUBEN_TEST_VRM"].map { URL(fileURLWithPath: $0) } ?? AvatarSample.available.first?.url
        let model = try await AvatarModel.load(url: try XCTUnwrap(url))
        let width = 220, height = 360
        var rows: [[CIImage]] = []
        for clip in clips {
            var row: [CIImage] = []
            for column in 0..<columns {
                let local = clip.duration * Double(column) / Double(columns - 1)
                // 同じ姿勢を少し続けて描いて、髪や服のゆれを落ち着かせる
                var image: CIImage?
                for i in 0..<6 {
                    var request = AvatarModelRequest(time: 40 + Double(i) / 60, width: width, height: height, zoom: 0, mouth: 0.4, blink: 0, hop: 0, talk: 1, motion: 0.6)
                    request.gesture = clip.pose(at: local)
                    image = try await render(model, request)
                }
                row.append(try XCTUnwrap(image))
            }
            // 足もとは、枠の下のほうに映っている（体が浮いたり沈んだりしていない）
            let feet = (0..<width).contains { pixel(row[0], x: CGFloat($0), y: CGFloat(height) * 0.06)[3] > 200 }
            XCTAssertTrue(feet, "\(clip.name)：足もとが映る")
            rows.append(row)
        }
        if let out = env["KATSUBEN_TEST_OUT"] {
            var image = CIImage.empty()
            for (r, row) in rows.enumerated() {
                for (c, cell) in row.enumerated() {
                    image = cell.transformed(by: CGAffineTransform(translationX: CGFloat(c * width), y: CGFloat((rows.count - 1 - r) * height))).composited(over: image)
                }
            }
            let rect = CGRect(x: 0, y: 0, width: columns * width, height: rows.count * height)
            image = image.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: rect))
            let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: rect))
            try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out).appendingPathComponent(file))
            print("CLIPS", clips.map(\.name))
        }
    }

    /// 表示範囲の外の余白：腕を広げても切れない。表示範囲の中の絵は、余白を付けないときと同じ
    func testPadding() async throws {
        let model = try await AvatarModel.load(url: try XCTUnwrap(AvatarSample.available.first?.url))
        let clip = try XCTUnwrap(AvatarMotionLibrary.builtin.first { $0.name == "Wave" })
        let zoom = 0.5, height = 360
        let width = Int((Double(height) * AvatarSettings.aspect(zoom: zoom)).rounded())
        let padding = FrameRenderer.avatarModelPadding(zoom: zoom, width: width, height: height)
        func draw(side: Int, top: Int) async throws -> CIImage {
            var image: CIImage?
            for i in 0..<6 {
                var request = AvatarModelRequest(time: 50 + Double(i) / 60, width: width, height: height, side: side, top: top, zoom: zoom, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0.6)
                request.gesture = clip.pose(at: 0.8)
                image = try await render(model, request)
            }
            return try XCTUnwrap(image)
        }
        let plain = try await draw(side: 0, top: 0)
        let padded = try await draw(side: padding.side, top: padding.top)
        XCTAssertEqual(plain.extent.size, CGSize(width: width, height: height))
        XCTAssertEqual(padded.extent.size, CGSize(width: width + padding.side * 2, height: height + padding.top))

        func opaque(_ image: CIImage, x: Int, y: Int) -> Bool { pixel(image, x: CGFloat(x), y: CGFloat(y))[3] > 128 }
        let rows = stride(from: 0, to: height, by: 4)
        XCTAssertTrue(rows.contains { opaque(plain, x: 1, y: $0) || opaque(plain, x: width - 2, y: $0) }, "余白が無いと、広げた腕が端で切れる")
        let tall = stride(from: 0, to: height + padding.top, by: 4)
        XCTAssertFalse(tall.contains { opaque(padded, x: 1, y: $0) || opaque(padded, x: width + padding.side * 2 - 2, y: $0) }, "余白があれば、左右の端まで届かない")
        XCTAssertFalse(stride(from: 0, to: width + padding.side * 2, by: 4).contains { opaque(padded, x: $0, y: height + padding.top - 2) }, "上の端にも届かない")
        XCTAssertTrue(tall.contains { y in stride(from: 2, to: padding.side, by: 4).contains { opaque(padded, x: $0, y: y) } }, "腕は、表示範囲の外の余白に描かれる")

        // 表示範囲の中は、同じ絵（位置も大きさも変わらない）。髪のゆれのぶんだけ、少しの違いは許す
        var differing = 0, total = 0
        for y in stride(from: 6, to: height, by: 12) {
            for x in stride(from: 6, to: width, by: 12) {
                total += 1
                if opaque(plain, x: x, y: y) != opaque(padded, x: x + padding.side, y: y) { differing += 1 }
            }
        }
        XCTAssertLessThan(Double(differing), Double(total) * 0.02, "表示範囲の中の絵が変わらない")

        if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
            let gap = 20
            let rect = CGRect(x: 0, y: 0, width: width + gap + width + padding.side * 2, height: height + padding.top)
            // 右の絵には、表示範囲を白い線で入れる
            let area = CGRect(x: width + gap + padding.side, y: 0, width: width, height: height)
            let line = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.6)).cropped(to: area)
                .composited(over: CIImage.empty())
            let inner = CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: area.insetBy(dx: 1, dy: 1))
            var image = CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: rect)
            image = inner.composited(over: line).composited(over: image)
            image = plain.composited(over: image)
            image = padded.transformed(by: CGAffineTransform(translationX: CGFloat(width + gap), y: 0)).composited(over: image)
            let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: rect))
            try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out).appendingPathComponent("vrm-padding.png"))
        }
    }

    /// 往復：腕を上げたアバターを動画にして、カメラ映像として読み取り、姿勢に戻す。
    /// アプリに入っているサンプルで確かめる（頭身の低いモデルは、Vision が腕を人の腕と認めないことがある）
    func testCameraRoundTrip() async throws {
        let model = try await AvatarModel.load(url: try XCTUnwrap(AvatarSample.available.first?.url))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-roundtrip-\(UUID().uuidString).katsuben", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("camera.mov")
        let width = 480, height = 640, fps = 15, seconds = 4

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        // 前半は両腕を斜め下へ広げた姿勢、後半は画面右側の腕を横へ上げ、体を傾ける
        // （腕を体に付けて立つ絵は、Vision が人と認めないことがある）
        var raised = AvatarBodyPose()
        raised.torso = 1
        raised.lean = 0.12
        raised.screenRight = .init(upper: simd_normalize(SIMD3(0.95, 0.25, 0)), lower: simd_normalize(SIMD3(0.2, 1, 0)), weight: 1, lowerWeight: 1)
        raised.screenLeft = .init(upper: simd_normalize(SIMD3(-0.7, -0.7, 0)), lower: simd_normalize(SIMD3(-0.7, -0.7, 0)), weight: 1, lowerWeight: 1)
        var rest = raised
        rest.lean = 0
        rest.screenRight = .init(upper: simd_normalize(SIMD3(0.7, -0.7, 0)), lower: simd_normalize(SIMD3(0.7, -0.7, 0)), weight: 1, lowerWeight: 1)
        let backdrop = CIImage(color: CIColor(red: 0.5, green: 0.55, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        for i in 0..<(fps * seconds) {
            var request = AvatarModelRequest(time: Double(i) / Double(fps), width: width, height: height, zoom: 0, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0.6)
            request.mode = .camera
            request.body = i < fps * seconds / 2 ? rest : raised
            let image = try await render(model, request).composited(over: backdrop)
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let target = try XCTUnwrap(buffer)
            KatsubenCompositor.context.render(image, to: target)
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertTrue(adaptor.append(target, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        var manifest = ProjectManifest()
        manifest.media.duration = Double(seconds)
        manifest.media.cameraFile = "camera.mov"
        // カメラ映像は、画面映像より 0.2 秒遅れて始まった
        manifest.media.cameraOffset = 0.2
        let project = Project(url: dir, manifest: manifest, events: RecordedEvents())
        XCTAssertNil(AvatarBodyTrack.cached(project: project))
        let loaded = await AvatarBodyTrack.load(project: project)
        let track = try XCTUnwrap(loaded)
        XCTAssertEqual(track.count, seconds * fps + 1)

        let before = track.pose(at: 1.2), after = track.pose(at: 3.4)
        print("BEFORE", before)
        print("AFTER", after)
        XCTAssertGreaterThan(before.torso, 0.9)
        XCTAssertGreaterThan(after.screenRight.weight, 0.9, "画面右側の腕が映っている")
        XCTAssertGreaterThan(after.screenRight.upper.x, 0.6, "腕は画面の右へ")
        XCTAssertLessThan(before.screenRight.upper.y, -0.4, "はじめは斜め下")
        XCTAssertGreaterThan(after.screenRight.upper.y, before.screenRight.upper.y + 0.5, "腕が上がった")
        XCTAssertGreaterThan(after.screenRight.lower.y, 0.7, "ひじから先は上へ")
        XCTAssertLessThan(after.screenLeft.upper.x, -0.4, "反対の腕は画面の左へ")
        XCTAssertGreaterThan(after.lean, before.lean + 0.04, "体が傾いた")
        // 画面映像より遅れて始まったぶん、はじめの 0.2 秒には映像が無い
        XCTAssertLessThan(track.pose(at: 0).torso, track.pose(at: 1).torso)

        // 調べた記録は、プロジェクトの中に保存する。次からは、それを使う
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.avatarDirectory.appendingPathComponent(AvatarBodyTrack.fileName).path))
        XCTAssertEqual(AvatarBodyTrack.cached(project: project), track)
        // カメラ映像の位置が変わったら、調べ直す
        manifest.media.cameraOffset = 0.5
        XCTAssertNil(AvatarBodyTrack.cached(project: Project(url: dir, manifest: manifest, events: RecordedEvents())))
    }

    /// 寄り具合（全身から顔まで）と、向き（左右・上下）。
    /// KATSUBEN_TEST_VRM が無ければ、アプリに入っているサンプルで確かめる
    func testZoomAndRotation() async throws {
        let env = ProcessInfo.processInfo.environment
        let bundled = try XCTUnwrap(AvatarSample.available.first?.url)
        let url = env["KATSUBEN_TEST_VRM"].map { URL(fileURLWithPath: $0) } ?? bundled
        let model = try await AvatarModel.load(url: url)
        let height = 480

        func shot(zoom: Double, yaw: Double = 0, pitch: Double = 0) async throws -> CIImage {
            let width = Int((Double(height) * AvatarSettings.aspect(zoom: zoom)).rounded())
            var request = AvatarModelRequest(time: 1, width: width, height: height, zoom: zoom, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0)
            request.yaw = yaw
            request.pitch = pitch
            let image = try await render(model, request)
            XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: width, height: height))
            return image
        }
        /// 絵の透明度（1 画素 4 バイト、上の行から）
        func bitmap(_ image: CIImage) -> (data: [UInt8], width: Int, height: Int) {
            let w = Int(image.extent.width), h = Int(image.extent.height)
            var data = [UInt8](repeating: 0, count: w * h * 4)
            KatsubenCompositor.context.render(image, toBitmap: &data, rowBytes: w * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (data, w, h)
        }
        /// モデルが映っている広さ（絵の高さを 1 として）。絵の幅は寄り具合で変わるので、幅では割らない
        func coverage(_ image: CIImage) -> Double {
            let map = bitmap(image)
            var filled = 0
            for i in stride(from: 3, to: map.data.count, by: 4) where map.data[i] > 128 { filled += 1 }
            return Double(filled) / Double(map.height * map.height)
        }
        /// 絵の、いちばん下の数行にモデルが映っているか
        func touchesBottom(_ image: CIImage) -> Bool {
            let map = bitmap(image)
            for row in (map.height - 3)..<map.height {
                for x in 0..<map.width where map.data[(row * map.width + x) * 4 + 3] > 128 { return true }
            }
            return false
        }

        // 寄るほど、モデルが大きく映る。全身は足もとまで入り（下に余白）、寄ると体の途中で切れる
        var zooms: [CIImage] = []
        var last = 0.0
        for zoom in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let image = try await shot(zoom: zoom)
            let filled = coverage(image)
            print("ZOOM", zoom, filled)
            XCTAssertGreaterThan(filled, last, "寄り具合 \(zoom)")
            last = filled
            XCTAssertEqual(touchesBottom(image), zoom > 0, "寄り具合 \(zoom)")
            XCTAssertEqual(pixel(image, x: 1, y: CGFloat(height) - 2)[3], 0, "上の角は透明")
            zooms.append(image)
        }

        // 向きを変えると、絵が変わる。変えても、モデルは絵のまんなかに映る
        let front = coverage(zooms[2])
        var turns: [CIImage] = []
        var filled: [Double] = []
        for (yaw, pitch) in [(-1.2, 0.0), (-0.6, 0.0), (0.6, 0.0), (1.2, 0.0), (Double.pi, 0.0), (0.0, 0.5), (0.0, -0.5), (0.8, 0.4)] {
            let image = try await shot(zoom: 0.5, yaw: yaw, pitch: pitch)
            let value = coverage(image)
            print("TURN", yaw, pitch, value)
            XCTAssertGreaterThan(value, 0.12, "向き \(yaw), \(pitch)")
            XCTAssertNotEqual(value, front, "向き \(yaw), \(pitch)")
            XCTAssertGreaterThan(pixel(image, x: image.extent.width / 2, y: CGFloat(height) * 0.5)[3], 200, "モデルは、まんなかに映る")
            turns.append(image)
            filled.append(value)
        }
        // 左右に同じだけ回した絵は、ほぼ同じ広さ（回す中心が、モデルのまんなかにある）
        XCTAssertEqual(filled[1], filled[2], accuracy: 0.05)
        // 範囲を超えた向きは、上限に収める（上下は pitchLimit まで）
        let over = try await shot(zoom: 0.5, pitch: 5)
        let limit = try await shot(zoom: 0.5, pitch: AvatarSettings.pitchLimit)
        XCTAssertEqual(coverage(over), coverage(limit), accuracy: 0.002)

        if let out = env["KATSUBEN_TEST_OUT"] {
            var y: CGFloat = 0
            var image = CIImage.empty()
            var widest: CGFloat = 0
            for row in [turns, zooms] {
                var x: CGFloat = 0
                for part in row {
                    image = part.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: image)
                    x += part.extent.width + 8
                }
                widest = max(widest, x)
                y += CGFloat(height) + 8
            }
            let rect = CGRect(x: 0, y: 0, width: widest, height: y)
            image = image.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: rect))
            let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: rect))
            let name = url.deletingPathExtension().lastPathComponent
            try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out).appendingPathComponent("vrm-zoom-\(name).png"))
        }
    }

    private func uint32(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian
    }

    /// GLB のチャンク（種類と中身）を順に取り出す
    private func chunks(of data: Data) -> [(type: UInt32, body: Data)] {
        var result: [(UInt32, Data)] = []
        var position = 12
        while data.count - position >= 8 {
            let length = Int(uint32(data, at: position))
            result.append((uint32(data, at: position + 4), data.subdata(in: (position + 8)..<(position + 8 + length))))
            position += 8 + length
        }
        return result
    }

    /// 種類と中身から、GLB を組み立てる（長さは、渡された中身のまま）
    private func glb(_ chunks: [(type: UInt32, body: Data)]) -> Data {
        func bytes(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var body = Data()
        for chunk in chunks { body += bytes(UInt32(chunk.body.count)) + bytes(chunk.type) + chunk.body }
        return bytes(0x4654_6C67) + bytes(2) + bytes(UInt32(12 + body.count)) + body
    }

    /// 詰め物の足りない GLB を、決まりどおりの形に直す
    func testGLBRepair() throws {
        let json: UInt32 = 0x4E4F_534A
        let bin: UInt32 = 0x004E_4942
        // JSON が 13 バイト、バイナリが 6 バイト。どちらも 4 の倍数ではない
        let broken = glb([(json, Data(#"{"asset":{}}"#.utf8) + Data([0x20])), (bin, Data([1, 2, 3, 4, 5, 6]))])
        let fixed = GLBRepair.aligned(broken)
        XCTAssertEqual(Int(uint32(fixed, at: 8)), fixed.count, "先頭に書く全体の長さ")
        let parts = chunks(of: fixed)
        XCTAssertEqual(parts.map(\.type), [json, bin])
        XCTAssertEqual(parts.map(\.body.count), [16, 8])
        // 詰め物は、JSON が空白、バイナリが 0。もとの中身は変えない
        XCTAssertEqual(String(decoding: parts[0].body, as: UTF8.self), #"{"asset":{}}    "#)
        XCTAssertEqual(Array(parts[1].body), [1, 2, 3, 4, 5, 6, 0, 0])
        // 直してあるものは、そのまま返す
        XCTAssertEqual(GLBRepair.aligned(fixed), fixed)
        // GLB ではないもの、短すぎるもの、チャンクがはみ出しているものは、触らない
        for other in [Data(), Data("not a glb file at all".utf8), broken.prefix(10), broken.dropLast(3)] {
            XCTAssertEqual(GLBRepair.aligned(Data(other)), Data(other))
        }
    }

    /// 詰め物を入れずに書き出された VRM も読み込める（VRMKit は、そのままでは読まない）
    func testLoadsUnalignedModel() async throws {
        let url = try XCTUnwrap(AvatarSample.available.first?.url)
        let original = try Data(contentsOf: url)
        var parts = chunks(of: original)
        XCTAssertEqual(parts.count, 2)
        // JSON の終わりに空白を 1 つ足して、長さを 4 の倍数でなくする。中身の意味は変わらない
        parts[0].body.append(0x20)
        let unaligned = glb(parts)
        XCTAssertFalse(parts[0].body.count.isMultiple(of: 4))
        XCTAssertNotEqual(GLBRepair.aligned(unaligned), unaligned)

        let model = try await AvatarModel.load(data: unaligned, rootDirectory: nil)
        XCTAssertEqual(model.info.name, AvatarSample.available.first?.name)
        let image = try await render(model, AvatarModelRequest(time: 1, width: 300, height: 480, zoom: 0, mouth: 0.5, blink: 0, hop: 0, talk: 1, motion: 0.6))
        XCTAssertGreaterThan(pixel(image, x: 150, y: 240)[3], 200, "モデルが映る")
    }

    /// 手元の VRM を、フォルダごと読み込んでみる。KATSUBEN_TEST_VRM_DIR（フォルダの場所）を入れたときだけ動く
    func testLoadsModelsInFolder() async throws {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_VRM_DIR"] else {
            throw XCTSkip("KATSUBEN_TEST_VRM_DIR が無い")
        }
        let folder = URL(fileURLWithPath: path)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "vrm" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let data = try Data(contentsOf: file)
            let repaired = GLBRepair.aligned(data) != data
            do {
                let model = try await AvatarModel.load(url: file)
                let image = try await render(model, AvatarModelRequest(time: 1, width: 300, height: 480, zoom: 0, mouth: 0.5, blink: 0, hop: 0, talk: 1, motion: 0.6))
                print("VRMDIR ok", file.lastPathComponent, repaired ? "（詰め物を直した）" : "", model.info.format, image.extent.size)
            } catch {
                XCTFail("\(file.lastPathComponent)：\(error.localizedDescription)")
                print("VRMDIR 失敗", file.lastPathComponent, repaired ? "（詰め物を直した）" : "", error.localizedDescription)
            }
        }
    }

    /// ライトの明るさ。下げるとモデルが暗くなり、上げると明るくなる。形（透明な所）は変わらない
    func testLightBrightness() async throws {
        XCTAssertEqual(AvatarSettings().light, 1)
        XCTAssertEqual(AvatarModelRequest(time: 0, width: 10, height: 10, zoom: 0, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0).light, 1)
        // 以前のプロジェクト（項目が無い）は標準の明るさ。範囲の外の値は、範囲に収める
        func decoded(_ json: String) throws -> AvatarSettings { try JSONDecoder().decode(AvatarSettings.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decoded("{}").light, 1)
        XCTAssertEqual(try decoded(#"{"light":0.6}"#).light, 0.6)
        XCTAssertEqual(try decoded(#"{"light":0}"#).light, AvatarSettings.lightRange.lowerBound)
        XCTAssertEqual(try decoded(#"{"light":99}"#).light, AvatarSettings.lightRange.upperBound)
        var settings = AvatarSettings()
        settings.light = 0.6
        XCTAssertEqual(try JSONDecoder().decode(AvatarSettings.self, from: JSONEncoder().encode(settings)).light, 0.6)

        // 設定の値が、絵の注文に入る
        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 10
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        manifest.avatar.light = 0.6
        let model = try await AvatarModel.load(url: try XCTUnwrap(AvatarSample.available.first?.url))
        var state = RenderState(manifest: manifest, events: RecordedEvents())
        state.avatarModel = model
        XCTAssertEqual(FrameRenderer.avatarModelRequest(time: 1, state: state, canvas: CGSize(width: 1280, height: 720))?.light, 0.6)

        // 絵の全体の明るさ（不透明な所の、赤・緑・青の合計）と、不透明な所の数
        func measure(_ light: Double) async throws -> (brightness: Double, covered: Int) {
            var request = AvatarModelRequest(time: 1, width: 150, height: 240, zoom: 0, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0.6)
            request.light = light
            let image = try await render(model, request)
            var data = [UInt8](repeating: 0, count: 150 * 240 * 4)
            KatsubenCompositor.context.render(image, toBitmap: &data, rowBytes: 150 * 4, bounds: CGRect(x: 0, y: 0, width: 150, height: 240), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            var sum = 0.0
            var covered = 0
            for i in stride(from: 0, to: data.count, by: 4) where data[i + 3] > 200 {
                sum += Double(data[i]) + Double(data[i + 1]) + Double(data[i + 2])
                covered += 1
            }
            return (sum / Double(max(covered, 1)), covered)
        }
        let dim = try await measure(0.5)
        let standard = try await measure(1)
        let bright = try await measure(1.5)
        print("LIGHT", dim, standard, bright)
        XCTAssertGreaterThan(standard.covered, 1000, "モデルが映る")
        XCTAssertLessThan(dim.brightness, standard.brightness * 0.9, "下げると暗くなる")
        XCTAssertGreaterThan(bright.brightness, standard.brightness * 1.02, "上げると明るくなる")
        XCTAssertEqual(Double(dim.covered), Double(standard.covered), accuracy: Double(standard.covered) * 0.01, "形は変わらない")
        // 標準に戻すと、もとの明るさに戻る
        let again = try await measure(1)
        XCTAssertEqual(again.brightness, standard.brightness, accuracy: 1)
    }

    /// アプリに入っているサンプルの 3D モデル。読み込めて、利用条件が読める
    func testBundledSamples() async throws {
        XCTAssertEqual(AvatarSample.available.map(\.id), ["constraint-twist-sample"])
        XCTAssertNil(AvatarSample.named("no-such-sample"))
        XCTAssertNil(AvatarSample.named("seed-san"), "入れるのをやめたサンプル")
        let sample = try XCTUnwrap(AvatarSample.available.first)
        let url = try XCTUnwrap(sample.url)
        // 配布元のファイルを、変更せずに入れている
        XCTAssertEqual(try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize), 10_776_032)
        let model = try await AvatarModel.load(url: url)
        print("SAMPLE", sample.id, model.info.name, model.info.format, model.info.terms.map { "\($0.label)=\($0.value)" }, model.info.links, model.info.credit as Any)
        XCTAssertEqual(model.info.name, sample.name)
        XCTAssertTrue(model.info.terms.contains { $0.value.contains(sample.author) }, "作者")
        XCTAssertEqual(model.info.links.first?.absoluteString, "https://vrm.dev/licenses/1.0/")
        // 作者は、クレジット表記を求めていない
        XCTAssertNil(model.info.credit)
        let image = try await render(model, AvatarModelRequest(time: 1, width: 300, height: 480, zoom: 0, mouth: 0.5, blink: 0, hop: 0, talk: 1, motion: 0.6))
        XCTAssertGreaterThan(pixel(image, x: 150, y: 240)[3], 200, "モデルが映る")

        // サンプルを選んだプロジェクトは、アプリの中のファイルを使う
        var manifest = ProjectManifest()
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        manifest.avatar.sample = sample.id
        XCTAssertEqual(manifest.avatarModelURL(in: FileManager.default.temporaryDirectory), url)
        XCTAssertNil(manifest.avatarCreditText)
        // 作者がクレジット表記を求めているモデルでは、その表記を動画に入れる。3D モデルを使っているときだけ
        manifest.avatar.credit = "Model by Someone / VRM Public License 1.0"
        XCTAssertEqual(manifest.avatarCreditText, "Model by Someone / VRM Public License 1.0")
        XCTAssertEqual(manifest.automaticCreditText, manifest.avatarCreditText)
        manifest.avatar.kind = .character
        XCTAssertNil(manifest.avatarCreditText)
        manifest.avatar.kind = .vrm
        // 以前のプロジェクトが、入れるのをやめたサンプルを指していたら、何も出さない
        manifest.avatar.sample = "seed-san"
        XCTAssertNil(manifest.avatarModelURL(in: FileManager.default.temporaryDirectory))
    }
}

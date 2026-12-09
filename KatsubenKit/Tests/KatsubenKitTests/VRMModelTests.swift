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

    /// 絵を並べて 1 枚にして、KATSUBEN_TEST_OUT に書き出す（無ければ何もしない）。rows は、段ごとの絵
    private func writeSheet(_ rows: [[CIImage]], file: String) throws {
        guard let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] else { return }
        var image = CIImage.empty()
        var y: CGFloat = 0, width: CGFloat = 0
        for row in rows.reversed() {
            var x: CGFloat = 0
            for cell in row {
                image = cell.transformed(by: CGAffineTransform(translationX: x - cell.extent.minX, y: y - cell.extent.minY)).composited(over: image)
                x += cell.extent.width
            }
            width = max(width, x)
            y += row.map(\.extent.height).max() ?? 0
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: y)
        image = image.composited(over: CIImage(color: CIColor(red: 0.35, green: 0.45, blue: 0.4)).cropped(to: rect))
        let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: rect))
        try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: out).appendingPathComponent(file))
    }

    /// 手もとの動きを付けて描く。同じ時刻の前から少し続けて描いて、髪や服のゆれを落ち着かせる
    private func drawHands(_ model: AvatarModel, _ activity: AvatarActivity, at time: Double, keys: [KeyEvent] = [], offset: AvatarPropOffset = AvatarPropOffset(), width: Int, height: Int, zoom: Double, yaw: Double, pitch: Double, change: (inout AvatarModelRequest) -> Void = { _ in }) async throws -> CIImage {
        let motion = AvatarHandMotion(activity: activity, keys: keys, arms: model.arms, offset: offset)
        var image: CIImage?
        for i in 0..<6 {
            let t = time - Double(5 - i) / 60
            var request = AvatarModelRequest(time: t, width: width, height: height, zoom: zoom, mouth: 0.3, blink: 0, hop: 0, talk: 0, motion: 0.6)
            request.yaw = yaw
            request.pitch = pitch
            request.light = AvatarSettings().light
            request.gesture = AvatarMotionLibrary.handsFree.first?.pose(at: t.truncatingRemainder(dividingBy: 6))
            request.hands = motion?.pose(at: t)
            change(&request)
            image = try await render(model, request)
        }
        return try XCTUnwrap(image)
    }

    /// 手もとの動き：キーボードとゲームコントローラー。はじめの値の表示範囲と向きで描いた絵を、書き出す
    func testHandActivitySheet() async throws {
        let env = ProcessInfo.processInfo.environment
        let url = env["KATSUBEN_TEST_VRM"].map { URL(fileURLWithPath: $0) } ?? AvatarSample.available.first?.url
        let model = try await AvatarModel.load(url: try XCTUnwrap(url))
        print("ARMS", model.arms)
        let settings = AvatarSettings()
        let height = 560
        let width = Int((Double(height) * AvatarSettings.aspect(zoom: settings.zoom)).rounded())
        var rows: [[CIImage]] = []
        // はじめの値の向き、正面、上から見下ろした向き
        for (yaw, pitch) in [(settings.yaw, settings.pitch), (0.0, 0.0), (0.5, 0.55)] {
            var row: [CIImage] = []
            row.append(try await drawHands(model, .standard, at: 1, width: width, height: height, zoom: settings.zoom, yaw: yaw, pitch: pitch))
            for time in [1.0, 1.2] {
                row.append(try await drawHands(model, .keyboard, at: time, width: width, height: height, zoom: settings.zoom, yaw: yaw, pitch: pitch))
            }
            for time in [1.0, 2.6] {
                row.append(try await drawHands(model, .controller, at: time, width: width, height: height, zoom: settings.zoom, yaw: yaw, pitch: pitch))
            }
            rows.append(row)
        }
        let name = env["KATSUBEN_TEST_VRM"].map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "sample"
        try writeSheet(rows, file: "vrm-hands-\(name).png")

        // 手もとに寄った絵（大きく描いて、手のあたりを切り出す）。絵を書き出すときだけ
        guard env["KATSUBEN_TEST_OUT"] != nil else { return }
        let big = 1500
        let wide = Int((Double(big) * AvatarSettings.aspect(zoom: settings.zoom)).rounded())
        let area = CGRect(x: Double(wide) * 0.12, y: Double(big) * 0.22, width: Double(wide) * 0.76, height: Double(big) * 0.36)
        var close: [[CIImage]] = []
        for (yaw, pitch) in [(settings.yaw, settings.pitch), (0.0, 0.0), (0.5, 0.55)] {
            var row: [CIImage] = []
            for (activity, time) in [(AvatarActivity.keyboard, 1.0), (.keyboard, 1.2), (.controller, 1.0), (.controller, 2.6)] {
                row.append(try await drawHands(model, activity, at: time, width: wide, height: big, zoom: settings.zoom, yaw: yaw, pitch: pitch).cropped(to: area))
            }
            close.append(row)
        }
        try writeSheet(close, file: "vrm-hands-close-\(name).png")

        // 動きの流れ：キーボード（0.15 秒おき）とゲームコントローラー（0.3 秒おき）を、正面から
        var strips: [[CIImage]] = []
        for (activity, start, step) in [(AvatarActivity.keyboard, 1.0, 0.15), (.controller, 1.0, 0.3), (.controller, 5.0, 0.3)] {
            var row: [CIImage] = []
            for i in 0..<8 {
                row.append(try await drawHands(model, activity, at: start + Double(i) * step, width: width, height: height, zoom: settings.zoom, yaw: 0, pitch: 0.15))
            }
            strips.append(row)
        }
        try writeSheet(strips, file: "vrm-hands-motion-\(name).png")
    }

    /// 小道具の大きさと位置の調整：いちばん大きくして左右の端へ寄せても、小道具が絵の左右の端で切れない
    /// （表示範囲の外の余白に収まる）。アプリと同じ余白で描いて、絵の左右の端の列が透明なことを確かめる
    func testHandPropAdjustmentSheet() async throws {
        let env = ProcessInfo.processInfo.environment
        let url = env["KATSUBEN_TEST_VRM"].map { URL(fileURLWithPath: $0) } ?? AvatarSample.available.first?.url
        let model = try await AvatarModel.load(url: try XCTUnwrap(url))
        let settings = AvatarSettings()
        let height = 420
        let width = Int((Double(height) * AvatarSettings.aspect(zoom: settings.zoom)).rounded())
        let largest = AvatarPropOffset.sizeRange.upperBound
        var rows: [[CIImage]] = []
        for activity in [AvatarActivity.keyboard, .controller] {
            for (yaw, pitch) in [(0.0, 0.0), (settings.yaw, settings.pitch), (0.5, 0.55)] {
                var row: [CIImage] = []
                for offset in [
                    AvatarPropOffset(size: largest), AvatarPropOffset(x: 1, size: largest), AvatarPropOffset(x: -1, size: largest),
                    AvatarPropOffset(x: 1, z: 1, size: largest), AvatarPropOffset(x: -1, y: 1, z: 1, size: largest), AvatarPropOffset(size: 0.5),
                ] {
                    let padding = model.padding(zoom: settings.zoom, width: width, height: height, hands: AvatarHandMotion(activity: activity, arms: model.arms, offset: offset))
                    let image = try await drawHands(model, activity, at: 2.6, offset: offset, width: width, height: height, zoom: settings.zoom, yaw: yaw, pitch: pitch) {
                        $0.side = padding.side
                        $0.top = padding.top
                    }
                    let e = image.extent
                    XCTAssertEqual(e.width, CGFloat(width + padding.side * 2))
                    for x in [e.minX, e.maxX - 1] {
                        var column = [UInt8](repeating: 0, count: Int(e.height) * 4)
                        KatsubenCompositor.context.render(image, toBitmap: &column, rowBytes: 4, bounds: CGRect(x: x, y: e.minY, width: 1, height: e.height), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                        let covered = stride(from: 3, to: column.count, by: 4).filter { column[$0] > 8 }.count
                        XCTAssertEqual(covered, 0, "\(activity) \(offset) yaw \(yaw)：絵の端（x = \(x)）で切れている")
                    }
                    // 見比べやすいように、背景を敷く
                    row.append(image.composited(over: CIImage(color: CIColor(red: 0.36, green: 0.45, blue: 0.4)).cropped(to: e)))
                }
                rows.append(row)
            }
        }
        let name = env["KATSUBEN_TEST_VRM"].map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "sample"
        try writeSheet(rows, file: "vrm-hands-adjust-\(name).png")
    }

    /// 2 枚の絵で、違う点の割合（格子の点で比べる）。rect の中だけを見る
    private func difference(_ a: CIImage, _ b: CIImage, in rect: CGRect, step: Int = 4) -> Double {
        func bitmap(_ image: CIImage) -> [UInt8] {
            let width = Int(rect.width), height = Int(rect.height)
            var data = [UInt8](repeating: 0, count: width * height * 4)
            KatsubenCompositor.context.render(image, toBitmap: &data, rowBytes: width * 4, bounds: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return data
        }
        let x = bitmap(a), y = bitmap(b)
        let width = Int(rect.width), height = Int(rect.height)
        var differing = 0, total = 0
        for row in stride(from: 0, to: height, by: step) {
            for column in stride(from: 0, to: width, by: step) {
                let i = (row * width + column) * 4
                total += 1
                if (0..<4).contains(where: { abs(Int(x[i + $0]) - Int(y[i + $0])) > 40 }) { differing += 1 }
            }
        }
        return total > 0 ? Double(differing) / Double(total) : 0
    }

    /// 手もとの動き：モードごとに絵が変わり、小道具が映る。標準に戻すと、小道具は残らない。
    /// アニメーションの付け方（自動・カメラ映像から）のどちらでも付く
    func testHandActivities() async throws {
        let model = try await AvatarModel.load(url: try XCTUnwrap(AvatarSample.available.first?.url))
        XCTAssertTrue(model.arms.isMeasured)
        XCTAssertEqual(model.arms, model.arms.resolved)
        // 腕の寸法は、人の体つきに近い（肩幅の半分 < 上腕、手は前腕より短い）
        XCTAssertLessThan(model.arms.shoulder, model.arms.upper)
        XCTAssertLessThan(model.arms.hand, model.arms.lower)
        XCTAssertGreaterThan(model.arms.hand, model.arms.lower * 0.4)

        let settings = AvatarSettings()
        let height = 480
        let width = Int((Double(height) * AvatarSettings.aspect(zoom: settings.zoom)).rounded())
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        func draw(_ activity: AvatarActivity, at time: Double = 1, change: @escaping (inout AvatarModelRequest) -> Void = { _ in }) async throws -> CIImage {
            try await drawHands(model, activity, at: time, width: width, height: height, zoom: settings.zoom, yaw: settings.yaw, pitch: settings.pitch, change: change)
        }
        let standard = try await draw(.standard)
        let keyboard = try await draw(.keyboard)
        let controller = try await draw(.controller)
        XCTAssertEqual(keyboard.extent, all)
        // 同じ注文なら、同じ絵（髪のゆれのぶんだけ、少しの違いは許す）
        let again = try await draw(.standard)
        XCTAssertLessThan(difference(standard, again, in: all), 0.003)
        XCTAssertGreaterThan(difference(standard, keyboard, in: all), 0.02, "キーボードのモードで、絵が変わる")
        XCTAssertGreaterThan(difference(standard, controller, in: all), 0.01, "ゲームコントローラーのモードで、絵が変わる")
        XCTAssertGreaterThan(difference(keyboard, controller, in: all), 0.02, "モードごとに、絵が違う")
        // 頭と肩より上は、変わらない（動くのは、腕と手もと）
        let head = CGRect(x: 0, y: Double(height) * 0.72, width: Double(width), height: Double(height) * 0.28)
        XCTAssertLessThan(difference(standard, keyboard, in: head), 0.01)
        XCTAssertLessThan(difference(standard, controller, in: head), 0.01)
        // 標準に戻すと、小道具は残らない
        let cleared = try await draw(.standard)
        XCTAssertLessThan(difference(standard, cleared, in: all), 0.003, "小道具が残らない")
        // 時間で動く（ゲームコントローラーは、傾きが変わる）
        let tilted = try await draw(.controller, at: 2.6)
        XCTAssertGreaterThan(difference(controller, tilted, in: all, step: 2), 0.001)
        let struck = try await draw(.keyboard, at: 1.2)
        XCTAssertGreaterThan(difference(keyboard, struck, in: all, step: 1), 0.0002)

        // カメラ映像から動かすときも、腕と手は、このモードの動き。映像の腕の向きは、使わない
        var body = AvatarBodyPose()
        body.torso = 1
        body.screenRight = .init(upper: simd_normalize(SIMD3(0.9, 0.3, 0.1)), lower: simd_normalize(SIMD3(0.1, 1, 0.1)), weight: 1, lowerWeight: 1)
        body.screenLeft = .init(upper: simd_normalize(SIMD3(-0.9, 0.3, 0.1)), lower: simd_normalize(SIMD3(-0.1, 1, 0.1)), weight: 1, lowerWeight: 1)
        let raised = try await draw(.standard) {
            $0.mode = .camera
            $0.body = body
            $0.gesture = nil
        }
        let typing = try await draw(.keyboard) {
            $0.mode = .camera
            $0.body = body
            $0.gesture = nil
        }
        // 両腕を上げた映像：標準では、頭の横に腕が映る。キーボードのモードでは、映らない
        let top = CGRect(x: 0, y: Double(height) * 0.8, width: Double(width), height: Double(height) * 0.2)
        XCTAssertGreaterThan(difference(raised, standard, in: top), 0.01, "標準では、映像の腕の向きを写す")
        XCTAssertGreaterThan(difference(raised, typing, in: top), 0.01, "キーボードのモードでは、腕を上げない")
        // 映像の腕の向きが違っても、絵は同じ
        var lowered = body
        lowered.screenRight = .init(upper: SIMD3(0.3, -0.95, 0), lower: SIMD3(0.3, -0.95, 0), weight: 1, lowerWeight: 1)
        lowered.screenLeft = .init(upper: SIMD3(-0.3, -0.95, 0), lower: SIMD3(-0.3, -0.95, 0), weight: 1, lowerWeight: 1)
        let unmoved = try await draw(.keyboard) {
            $0.mode = .camera
            $0.body = lowered
            $0.gesture = nil
        }
        XCTAssertLessThan(difference(typing, unmoved, in: all), 0.005, "映像の腕の向きは、使わない")
        XCTAssertGreaterThan(difference(typing, raised, in: all), 0.02)

        // 壊れた手もとの姿勢（数でない値）でも、描ける
        var broken = try XCTUnwrap(AvatarHandMotion(activity: .keyboard, arms: model.arms)).pose(at: 1)
        broken.pose.rotations[AvatarMotionBone.leftUpperArm.index] = simd_quatf(ix: .nan, iy: 0, iz: 0, r: 1)
        broken.pose.rotations[AvatarMotionBone.rightHand.index] = simd_quatf(ix: 0, iy: 0, iz: 0, r: 0)
        broken.prop.position = SIMD3(.infinity, 0, 0)
        _ = try await draw(.standard) { $0.hands = broken }
        broken.prop.position = .zero
        broken.prop.scale = -1
        _ = try await draw(.standard) { $0.hands = broken }
        broken.prop.scale = .nan
        broken.prop.rotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 0)
        _ = try await draw(.standard) { $0.hands = broken }
        // そのあとも、ふつうに描ける
        let after = try await draw(.keyboard)
        XCTAssertLessThan(difference(keyboard, after, in: all), 0.005)
    }

    /// 指の骨の割り当てを外した VRM。人型の骨の一覧から、指の骨を消す（形と重みは、そのまま）
    private func withoutFingers(_ data: Data) throws -> Data {
        var parts = chunks(of: data)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: parts[0].body) as? [String: Any])
        var extensions = try XCTUnwrap(json["extensions"] as? [String: Any])
        func isFinger(_ name: String) -> Bool { ["Thumb", "Index", "Middle", "Ring", "Little"].contains { name.contains($0) } }
        var removed = 0
        if var vrm = extensions["VRMC_vrm"] as? [String: Any], var humanoid = vrm["humanoid"] as? [String: Any], var bones = humanoid["humanBones"] as? [String: Any] {
            // VRM 1.0：骨の名前がキーの辞書
            for name in bones.keys where isFinger(name) {
                bones[name] = nil
                removed += 1
            }
            humanoid["humanBones"] = bones
            vrm["humanoid"] = humanoid
            extensions["VRMC_vrm"] = vrm
        } else if var vrm = extensions["VRM"] as? [String: Any], var humanoid = vrm["humanoid"] as? [String: Any], let bones = humanoid["humanBones"] as? [[String: Any]] {
            // VRM 0.x：骨の名前を持つ辞書の並び
            let kept = bones.filter { !isFinger(($0["bone"] as? String) ?? "") }
            removed = bones.count - kept.count
            humanoid["humanBones"] = kept
            vrm["humanoid"] = humanoid
            extensions["VRM"] = vrm
        }
        XCTAssertGreaterThan(removed, 0, "指の骨があるモデルを渡すこと")
        json["extensions"] = extensions
        var body = try JSONSerialization.data(withJSONObject: json)
        while !body.count.isMultiple(of: 4) { body.append(0x20) }
        parts[0].body = body
        return glb(parts)
    }

    /// 指の骨が無いモデルでも、手もとの動きを付けて描ける。腕は体の前に出て、小道具が映る
    func testHandActivitiesWithoutFingerBones() async throws {
        let url = try XCTUnwrap(AvatarSample.available.first?.url)
        let full = try await AvatarModel.load(url: url)
        let bare = try await AvatarModel.load(data: try withoutFingers(try Data(contentsOf: url)), rootDirectory: nil)
        XCTAssertTrue(bare.arms.isMeasured)
        // 腕の長さは同じ。手の長さは、見積もりになる
        XCTAssertEqual(bare.arms.upper, full.arms.upper, accuracy: 0.0001)
        XCTAssertEqual(bare.arms.lower, full.arms.lower, accuracy: 0.0001)
        XCTAssertGreaterThan(bare.arms.hand, 0)

        let settings = AvatarSettings()
        let height = 480
        let width = Int((Double(height) * AvatarSettings.aspect(zoom: settings.zoom)).rounded())
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        var row: [CIImage] = []
        let standard = try await drawHands(bare, .standard, at: 1, width: width, height: height, zoom: settings.zoom, yaw: settings.yaw, pitch: settings.pitch)
        row.append(standard)
        for activity in [AvatarActivity.keyboard, .controller] {
            // 続けて 3 秒ぶん描く（止まらない）
            var last: CIImage?
            for step in 0..<12 {
                last = try await drawHands(bare, activity, at: 1 + Double(step) * 0.25, width: width, height: height, zoom: settings.zoom, yaw: settings.yaw, pitch: settings.pitch)
            }
            let image = try XCTUnwrap(last)
            XCTAssertGreaterThan(difference(standard, image, in: all), 0.01, "\(activity)")
            row.append(image)
            // 指のあるモデルの絵とは、指の曲げのぶんだけ違う（指の骨を、確かに使っていない）
            let fingered = try await drawHands(full, activity, at: 3.75, width: width, height: height, zoom: settings.zoom, yaw: settings.yaw, pitch: settings.pitch)
            XCTAssertGreaterThan(difference(fingered, image, in: all, step: 2), 0.0005, "\(activity)")
            row.append(fingered)
        }
        try writeSheet([row], file: "vrm-hands-no-fingers.png")
    }

    /// 手元の VRM を、フォルダごと、手もとの動きを付けて描いてみる。KATSUBEN_TEST_VRM_DIR（フォルダの場所）を入れたときだけ動く
    func testHandActivitiesInFolder() async throws {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_VRM_DIR"] else {
            throw XCTSkip("KATSUBEN_TEST_VRM_DIR が無い")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "vrm" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty)
        let settings = AvatarSettings()
        let height = 320
        let width = Int((Double(height) * AvatarSettings.aspect(zoom: settings.zoom)).rounded())
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        var rows: [[CIImage]] = []
        for file in files {
            do {
                let model = try await AvatarModel.load(url: file)
                XCTAssertTrue(model.arms.isMeasured, file.lastPathComponent)
                // 体の前面を測れている。小道具は、その前に置く（体にめり込まない）
                let ahead = model.arms.front.depth(from: -(model.arms.upper + model.arms.lower), to: 0)
                XCTAssertFalse(model.arms.front.depths.isEmpty, file.lastPathComponent)
                XCTAssertLessThan(ahead, (model.arms.upper + model.arms.lower) * 4 + 0.001, file.lastPathComponent)
                for activity in [AvatarActivity.keyboard, .controller] {
                    let hands = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: model.arms)).pose(at: 1)
                    let y = hands.prop.position.y
                    XCTAssertGreaterThan(hands.prop.position.z, model.arms.front.depth(from: y, to: y), "\(file.lastPathComponent)：\(activity)")
                }
                var row: [CIImage] = []
                for activity in AvatarActivity.allCases {
                    for time in activity == .standard ? [1.0] : [1.0, 2.6] {
                        row.append(try await drawHands(model, activity, at: time, width: width, height: height, zoom: settings.zoom, yaw: settings.yaw, pitch: settings.pitch))
                    }
                }
                let changed = [difference(row[0], row[1], in: all), difference(row[0], row[3], in: all)]
                let arms = model.arms
                print("VRMDIR hands", file.lastPathComponent, String(format: "shoulder %.3f upper %.3f lower %.3f hand %.3f unit %.3f front", arms.shoulder, arms.upper, arms.lower, arms.hand, arms.propUnit), arms.front.depths.map { String(format: "%.2f", $0) }.joined(separator: " "), changed.map { String(format: "%.3f", $0) })
                XCTAssertGreaterThan(changed[0], 0.002, "\(file.lastPathComponent)：キーボード")
                XCTAssertGreaterThan(changed[1], 0.002, "\(file.lastPathComponent)：ゲームコントローラー")
                rows.append(row)
            } catch {
                XCTFail("\(file.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        // 6 体ずつ、1 枚にまとめる
        for (index, start) in stride(from: 0, to: rows.count, by: 6).enumerated() {
            try writeSheet(Array(rows[start..<min(start + 6, rows.count)]), file: "vrm-hands-folder-\(index + 1).png")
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
        let padding = model.padding(zoom: zoom, width: width, height: height)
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
        XCTAssertEqual(AvatarSettings().light, 0.8)
        XCTAssertEqual(AvatarModelRequest(time: 0, width: 10, height: 10, zoom: 0, mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0).light, 1)
        // アバターを出している以前のプロジェクト（項目が無い）は標準の明るさ。範囲の外の値は、範囲に収める
        func decoded(_ json: String) throws -> AvatarSettings { try JSONDecoder().decode(AvatarSettings.self, from: Data(json.utf8)) }
        XCTAssertEqual(try decoded(#"{"enabled":true}"#).light, 1)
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

    /// 絵の、左・右・上の端に、モデルが届いているか（届いていれば、そこで切れている）
    private func touchesEdges(_ image: CIImage) -> (left: Bool, right: Bool, top: Bool) {
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        KatsubenCompositor.context.render(image, toBitmap: &data, rowBytes: w * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        // 書き出した並びは、上の行が先
        func opaque(_ x: Int, _ row: Int) -> Bool { data[(row * w + x) * 4 + 3] > 128 }
        let left = (0..<h).contains { opaque(0, $0) || opaque(1, $0) }
        let right = (0..<h).contains { opaque(w - 1, $0) || opaque(w - 2, $0) }
        let top = (0..<w).contains { opaque($0, 0) || opaque($0, 1) }
        return (left, right, top)
    }

    /// いろいろな寄り具合と動きで描いて、端で切れた組み合わせを返す
    private func clippedCases(_ model: AvatarModel, height: Int = 200) async throws -> [String] {
        var poses: [(name: String, gesture: AvatarMotionPose?, body: AvatarBodyPose?)] = []
        for clip in AvatarMotionLibrary.builtin + AvatarMotionLibrary.builtinFlipped.filter({ $0.name == "Point" }) {
            for part in [0.3, 0.5, 0.8] { poses.append(("\(clip.name)@\(part)", clip.pose(at: clip.duration * part), nil)) }
        }
        // カメラ映像から動かすときの、いちばん外まで届く姿勢：両腕を真横、真上、斜め上
        for (name, direction) in [("横", SIMD3<Float>(1, 0, 0)), ("上", SIMD3<Float>(0, 1, 0)), ("斜め上", SIMD3<Float>(0.7071, 0.7071, 0))] {
            var body = AvatarBodyPose()
            body.torso = 1
            body.screenRight = .init(upper: direction, lower: direction, weight: 1, lowerWeight: 1)
            body.screenLeft = .init(upper: SIMD3(-direction.x, direction.y, 0), lower: SIMD3(-direction.x, direction.y, 0), weight: 1, lowerWeight: 1)
            poses.append(("腕を\(name)", nil, body))
        }
        var clipped: [String] = []
        for zoom in [0, 0.3, 0.5, 0.75, 1.0] {
            let width = Int((Double(height) * AvatarSettings.aspect(zoom: zoom)).rounded())
            let padding = model.padding(zoom: zoom, width: width, height: height)
            for pose in poses {
                var image: CIImage?
                // 動きはなめらかに追いつかせているので、何枚か続けて描く
                for i in 0..<5 {
                    var request = AvatarModelRequest(time: 50 + Double(i) / 30, width: width, height: height, side: padding.side, top: padding.top, zoom: zoom, mouth: 0, blink: 0, hop: 0, talk: 1, motion: 1)
                    request.mode = pose.body == nil ? .auto : .camera
                    request.gesture = pose.gesture
                    request.body = pose.body
                    image = try await render(model, request)
                }
                let edges = touchesEdges(try XCTUnwrap(image))
                if edges.left || edges.right || edges.top {
                    clipped.append("zoom \(zoom) \(pose.name)：\(edges.left ? "左 " : "")\(edges.right ? "右 " : "")\(edges.top ? "上" : "")（余白 横\(padding.side) 上\(padding.top)）")
                }
            }
        }
        return clipped
    }

    /// アプリに入っているサンプルは、どの寄り具合・どの動きでも、余白の端で切れない
    func testNoClippingForSample() async throws {
        let model = try await AvatarModel.load(url: try XCTUnwrap(AvatarSample.available.first?.url))
        let clipped = try await clippedCases(model)
        XCTAssertTrue(clipped.isEmpty, clipped.joined(separator: "\n"))
    }

    /// 余白は、モデルの寸法から決まる。腕の長いモデルほど広く、画面の大きさより広くはならない
    func testPaddingFromGeometry() {
        // 身長 1.6、腰 0.85、胸 1.15、首 1.35。横に 0.9、上に 2.0 まで届く
        var g = AvatarModelGeometry(floor: 0, top: 1.6, hips: 0.85, chest: 1.15, neck: 1.35, reachSide: 0.9, reachTop: 2.0)
        // 全身：映す範囲は -0.032 から 1.6979（1.7299）。高さ 400 ピクセルなら、1 が 231.2 ピクセル
        let full = g.padding(zoom: 0, width: 220, height: 400)
        XCTAssertEqual(full.side, Int((0.9 * 400 / 1.72992 - 110).rounded(.up)))
        XCTAssertEqual(full.top, Int(((2.0 - 1.69792) * 400 / 1.72992).rounded(.up)))
        // 寄るほど、同じ腕が大きく映るので、余白は広くなる
        let half = g.padding(zoom: 0.5, width: 360, height: 400)
        XCTAssertGreaterThan(half.side, full.side)
        XCTAssertGreaterThan(half.top, full.top)
        // 腕の長いモデルは、広くなる。届かないモデルは 0
        var long = g
        long.reachSide = 1.4
        XCTAssertGreaterThan(long.padding(zoom: 0, width: 220, height: 400).side, full.side)
        g.reachSide = 0.2
        g.reachTop = 1.6
        XCTAssertEqual(g.padding(zoom: 0, width: 220, height: 400).side, 0)
        XCTAssertEqual(g.padding(zoom: 0, width: 220, height: 400).top, 0)
        // 描ける大きさ（1 辺 8192）を超えない。おかしな値でも、壊れない
        long.reachSide = 500
        long.reachTop = 500
        let huge = long.padding(zoom: 1, width: 4000, height: 4000)
        XCTAssertLessThanOrEqual(4000 + huge.side * 2, AvatarModelGeometry.maximumSide)
        XCTAssertLessThanOrEqual(4000 + huge.top * 2, AvatarModelGeometry.maximumSide)
        long.reachSide = .nan
        XCTAssertEqual(long.padding(zoom: 0, width: 220, height: 400).side, 0)
        XCTAssertEqual(g.padding(zoom: 0, width: 0, height: 0).side, 0)

        // 画面の外は映らないので、画面の大きさより広くはしない。モデルが無いときは、人の体のおおよその寸法から決める
        final class Wide: AvatarModelSource, @unchecked Sendable {
            func render(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void) { completion(nil) }
            func padding(zoom: Double, width: Int, height: Int) -> (side: Int, top: Int) { (5000, 3000) }
        }
        let canvas = CGSize(width: 1280, height: 720)
        let limited = FrameRenderer.avatarModelPadding(model: Wide(), zoom: 0, width: 200, height: 360, canvas: canvas)
        XCTAssertEqual(limited.side, 1280)
        XCTAssertEqual(limited.top, 720)
        let fallback = FrameRenderer.avatarModelPadding(model: nil, zoom: 0, width: 200, height: 360, canvas: canvas)
        XCTAssertEqual(fallback.side, FrameRenderer.avatarModelPadding(zoom: 0, width: 200, height: 360).side)
        XCTAssertEqual(fallback.top, FrameRenderer.avatarModelPadding(zoom: 0, width: 200, height: 360).top)
    }

    /// 手元の VRM を、フォルダごと、いろいろな寄り具合と動きで描く。どのモデルも、表示範囲の外の余白で切れない。
    /// KATSUBEN_TEST_VRM_DIR（フォルダの場所）を入れたときだけ動く
    func testNoClippingInFolder() async throws {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_VRM_DIR"] else {
            throw XCTSkip("KATSUBEN_TEST_VRM_DIR が無い")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "vrm" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var report: [String] = []
        for file in files {
            let model = try await AvatarModel.load(url: file)
            let clipped = try await clippedCases(model)
            let g = model.geometry
            let height = g.top - g.floor
            report.append(String(format: "%@ %@  横に届く %.2f  上に届く %.2f（身長を 1 として）", file.lastPathComponent, clipped.isEmpty ? "ok" : "\(clipped.count) 件", g.reachSide / height, (g.reachTop - g.floor) / height))
            report += clipped.map { "    " + $0 }
            XCTAssertTrue(clipped.isEmpty, "\(file.lastPathComponent)：\(clipped.count) 件で切れる")
            // 目で確かめるための絵：腰から上で、両腕を真横に。白い枠が表示範囲
            if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
                let zoom = 0.5, h = 200
                let w = Int((Double(h) * AvatarSettings.aspect(zoom: zoom)).rounded())
                let padding = model.padding(zoom: zoom, width: w, height: h)
                var body = AvatarBodyPose()
                body.torso = 1
                body.screenRight = .init(upper: SIMD3(1, 0, 0), lower: SIMD3(1, 0, 0), weight: 1, lowerWeight: 1)
                body.screenLeft = .init(upper: SIMD3(-1, 0, 0), lower: SIMD3(-1, 0, 0), weight: 1, lowerWeight: 1)
                var image: CIImage?
                for i in 0..<5 {
                    var request = AvatarModelRequest(time: 50 + Double(i) / 30, width: w, height: h, side: padding.side, top: padding.top, zoom: zoom, mouth: 0, blink: 0, hop: 0, talk: 1, motion: 1)
                    request.mode = .camera
                    request.body = body
                    image = try await render(model, request)
                }
                let drawn = try XCTUnwrap(image)
                let rect = drawn.extent
                let area = CGRect(x: padding.side, y: 0, width: w, height: h)
                let back = CIImage(color: CIColor(red: 0.3, green: 0.42, blue: 0.4)).cropped(to: rect)
                let frame = CIImage(color: CIColor(red: 0.3, green: 0.42, blue: 0.4)).cropped(to: area.insetBy(dx: 1, dy: 1))
                    .composited(over: CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.7)).cropped(to: area))
                let sheet = drawn.composited(over: frame.composited(over: back))
                let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(sheet, from: rect))
                try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: out).appendingPathComponent("vrm-clip-\(file.deletingPathExtension().lastPathComponent).png"))
            }
        }
        print(report.joined(separator: "\n"))
        if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
            try report.joined(separator: "\n").write(to: URL(fileURLWithPath: out).appendingPathComponent("vrm-clipping.txt"), atomically: true, encoding: .utf8)
        }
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

import AppKit
import AVFoundation
import CoreImage
import XCTest
@testable import KatsubenKit

final class AvatarTests: XCTestCase {
    // MARK: - 道具

    /// 静かな音の中に、声の区間を入れた記録を作る
    private func levels(seconds: Double, noise: Float = 0.001, voices: [(range: ClosedRange<Double>, level: Float)]) -> VoiceLevels {
        let count = Int(seconds * VoiceLevels.rate)
        let values = (0..<count).map { i -> Float in
            let t = Double(i) / VoiceLevels.rate
            return voices.first { $0.range.contains(t) }?.level ?? noise
        }
        return VoiceLevels(values: values)
    }

    /// 前半は無音、後半は 440Hz の音が鳴る WAV（24kHz・モノラル・16bit）を書く
    private func writeWAV(to url: URL, silence: Double, tone: Double, amplitude: Double = 0.5) throws {
        let rate = 24_000
        let total = Int((silence + tone) * Double(rate))
        var samples = [Int16](repeating: 0, count: total)
        for n in Int(silence * Double(rate))..<total {
            samples[n] = Int16(sin(Double(n) / Double(rate) * 440 * 2 * .pi) * amplitude * 32767)
        }
        var data = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let bytes = UInt32(total * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(bytes)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }

    private func writePNG(color: NSColor, width: Int, height: Int, to url: URL) throws {
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(ctx.makeImage()))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    private func writePNG(_ image: CIImage, size: CGSize, to url: URL) throws {
        let cg = try XCTUnwrap(KatsubenCompositor.context.createCGImage(image, from: CGRect(origin: .zero, size: size)))
        try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])).write(to: url)
    }

    /// 画像の 1 点の色。x・y は左下が原点
    private func color(_ image: CIImage, canvas: CGSize, x: CGFloat, y: CGFloat) -> (r: Int, g: Int, b: Int) {
        var data = [UInt8](repeating: 0, count: 4)
        KatsubenCompositor.context.render(
            image, toBitmap: &data, rowBytes: 4, bounds: CGRect(x: x.rounded(.down), y: y.rounded(.down), width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }

    private func folder(_ name: String) throws -> URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] ?? NSTemporaryDirectory())
            .appendingPathComponent("katsuben-avatar-test", isDirectory: true)
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func load(_ manifest: ProjectManifest, in dir: URL) async throws -> VoiceLevels {
        let loaded = await VoiceLevels.load(project: Project(url: dir, manifest: manifest, events: RecordedEvents()))
        return try XCTUnwrap(loaded)
    }

    // MARK: - 口・まばたきの予定表

    func testAvatarTrack() {
        let voice = levels(seconds: 6, voices: [(1.0...2.0, 0.2), (4.0...4.5, 0.2)])
        let track = AvatarTrack(levels: voice, duration: 6, sensitivity: 0.5)

        // 声が出ているあいだだけ口が開く
        XCTAssertLessThan(track.mouthOpenness(at: 0.5), 0.05)
        XCTAssertFalse(track.isMouthOpen(at: 0.5))
        XCTAssertGreaterThan(track.mouthOpenness(at: 1.5), 0.8)
        XCTAssertTrue(track.isMouthOpen(at: 1.5))
        XCTAssertFalse(track.isMouthOpen(at: 3))
        XCTAssertTrue(track.isMouthOpen(at: 4.3))
        XCTAssertFalse(track.isMouthOpen(at: 5.5))
        // 範囲の外の時刻でも落ちない
        XCTAssertEqual(track.mouthOpenness(at: -1), 0)
        XCTAssertEqual(track.mouthOpenness(at: 100), 0)
        XCTAssertFalse(track.isMouthOpen(at: 100))

        // 話し始めに 1 回弾む
        XCTAssertEqual(track.onsets.count, 2)
        XCTAssertEqual(track.onsets[0], 1.0, accuracy: 0.07)
        XCTAssertEqual(track.onsets[1], 4.0, accuracy: 0.07)
        XCTAssertEqual(track.hop(at: 0.5), 0)
        XCTAssertGreaterThan(track.hop(at: track.onsets[0] + 0.14), 0.95)
        XCTAssertEqual(track.hop(at: 1.6), 0)

        // まばたきは毎回同じ時刻。声が無くてもする
        let again = AvatarTrack(levels: nil, duration: 6, sensitivity: 0.5)
        XCTAssertEqual(track.blinks, again.blinks)
        let first = try! XCTUnwrap(track.blinks.first)
        XCTAssertGreaterThanOrEqual(first, 1.2)
        XCTAssertLessThan(first, 3.2)
        XCTAssertTrue(track.isBlinking(at: first + 0.05))
        XCTAssertFalse(track.isBlinking(at: first + 0.2))
        XCTAssertFalse(track.isBlinking(at: first - 0.05))
        XCTAssertFalse(again.isMouthOpen(at: 1.5))
        XCTAssertTrue(AvatarTrack.still.blinks.isEmpty)

        // 声の入っていない録音や、雑音だけの録音では口を開かない
        let silent = AvatarTrack(levels: levels(seconds: 4, noise: 0.0005, voices: []), duration: 4, sensitivity: 1)
        XCTAssertFalse((0..<40).contains { silent.isMouthOpen(at: Double($0) / 10) })
        let hum = AvatarTrack(levels: levels(seconds: 4, noise: 0.01, voices: []), duration: 4, sensitivity: 1)
        XCTAssertFalse((0..<40).contains { hum.isMouthOpen(at: Double($0) / 10) })

        // 感度を上げると、小さな声でも口が開く
        let mixed = levels(seconds: 10, voices: [(1.0...2.0, 0.3), (4.0...5.0, 0.02)])
        XCTAssertFalse(AvatarTrack(levels: mixed, duration: 10, sensitivity: 0.5).isMouthOpen(at: 4.5))
        XCTAssertTrue(AvatarTrack(levels: mixed, duration: 10, sensitivity: 1).isMouthOpen(at: 4.5))
        XCTAssertTrue(AvatarTrack(levels: mixed, duration: 10, sensitivity: 0).isMouthOpen(at: 1.5))

        // キーボードを打つ音のような一瞬の音では、口を開かない。短い声（0.1 秒）では開く
        let click = levels(seconds: 5, voices: [(1.0...2.0, 0.3), (3.0...3.04, 0.3), (4.0...4.1, 0.3)])
        let clicked = AvatarTrack(levels: click, duration: 5, sensitivity: 0.5)
        XCTAssertFalse((290..<340).contains { clicked.isMouthOpen(at: Double($0) / 100) })
        XCTAssertLessThan(clicked.mouthOpenness(at: 3.03), 0.001)
        XCTAssertTrue(clicked.isMouthOpen(at: 4.08))
    }

    // MARK: - 声の大きさを調べる

    func testVoiceLevelsFromFiles() async throws {
        let dir = try folder("levels.katsuben")
        let mic = dir.appendingPathComponent("mic.wav")
        try writeWAV(to: mic, silence: 1, tone: 1)

        // 1/60 秒ごとの実効値。振幅 0.5 の正弦波は 0.354
        let measured = try await VoiceLevels.measure(url: mic)
        XCTAssertEqual(Double(measured.count), 120, accuracy: 2)
        XCTAssertLessThan(measured[30], 0.001)
        XCTAssertEqual(measured[90], 0.354, accuracy: 0.02)

        // マイクの声は、画面の先頭からのずれのぶんだけ後ろに置く
        var manifest = ProjectManifest()
        manifest.media.duration = 3
        manifest.media.micFile = "mic.wav"
        manifest.media.micOffset = 0.5
        XCTAssertEqual(VoiceLevels.key(for: manifest), "mic|mic.wav|0.5")
        var loaded = try await load(manifest, in: dir)
        XCTAssertEqual(loaded.values.count, 180)
        XCTAssertLessThan(loaded.values[60], 0.001, "1.0 秒はまだ無音")
        XCTAssertEqual(loaded.values[120], 0.354, accuracy: 0.02, "2.0 秒は音が鳴っている")
        XCTAssertLessThan(loaded.values[175], 0.001, "音声が終わったあとは無音")
        XCTAssertEqual(loaded.peak, -9, accuracy: 1)
        XCTAssertEqual(loaded.floor, VoiceLevels.silence)
        // 画面より先に始まった録音は、はみ出した先頭を捨てる
        manifest.media.micOffset = -0.5
        loaded = try await load(manifest, in: dir)
        XCTAssertLessThan(loaded.values[15], 0.001)
        XCTAssertEqual(loaded.values[60], 0.354, accuracy: 0.02)

        // キャラクター音声を鳴らすときは、字幕ごとの声を字幕の位置に置く。マイクは見ない
        let voiceDir = dir.appendingPathComponent("voice", isDirectory: true)
        try FileManager.default.createDirectory(at: voiceDir, withIntermediateDirectories: true)
        try writeWAV(to: voiceDir.appendingPathComponent("a.wav"), silence: 0, tone: 0.5)
        let caption = CaptionSegment(start: 2, end: 2.5, text: "テスト")
        manifest.captions.segments = [caption]
        manifest.voice.mode = .character
        manifest.voice.clips = [VoiceClip(captionID: caption.id, file: "a.wav", duration: 0.5, text: "テスト", signature: "s")]
        XCTAssertTrue(manifest.usesCharacterVoice)
        XCTAssertEqual(VoiceLevels.key(for: manifest), "voice|a.wav@2.0:s:テスト")
        loaded = try await load(manifest, in: dir)
        XCTAssertLessThan(loaded.values[60], 0.001, "マイクの音は入らない")
        XCTAssertEqual(loaded.values[135], 0.354, accuracy: 0.02)
        XCTAssertLessThan(loaded.values[160], 0.001)

        // 声の無い録画
        var mute = ProjectManifest()
        mute.media.duration = 3
        XCTAssertNil(VoiceLevels.key(for: mute))
        let none = await VoiceLevels.load(project: Project(url: dir, manifest: mute, events: RecordedEvents()))
        XCTAssertNil(none)
    }

    // MARK: - 描画

    func testAvatarRendering() throws {
        let canvas = CGSize(width: 1280, height: 720)
        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 6
        manifest.canvas.background = .solid
        manifest.canvas.colorA = RGBA(0, 0, 1)
        manifest.avatar.enabled = true
        manifest.avatar.color = RGBA(1, 0.25, 0.2)
        manifest.avatar.motion = 0
        manifest.avatar.marginY = 0
        XCTAssertEqual(manifest.avatar.kind, .builtin)
        XCTAssertEqual(manifest.avatar.anchor, .bottomRight)

        let voice = levels(seconds: 6, voices: [(4.0...5.5, 0.2)])
        let renderer = FrameRenderer()
        func frame(_ time: Double, _ manifest: ProjectManifest, camera: CIImage? = nil, directory: URL? = nil) -> CIImage {
            renderer.render(screen: nil, camera: camera, time: time, state: RenderState(manifest: manifest, events: RecordedEvents(), directory: directory, voice: voice), canvas: canvas)
        }

        // 高さは 720 × 0.34 = 245、幅は 220。右下の角から 22 の位置に、下端を画面の下に付けて置く
        let h: CGFloat = 245
        let size = CGSize(width: (h * AvatarGlyph.aspect).rounded(), height: h)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: size, unit: 720, canvas: canvas)
        XCTAssertEqual(origin.x, 1280 - 22 - size.width)
        XCTAssertEqual(origin.y, 0)
        /// 標準キャラクターの升目（幅 90・高さ 100）の位置の色
        func at(_ image: CIImage, _ ux: CGFloat, _ uy: CGFloat) -> (r: Int, g: Int, b: Int) {
            color(image, canvas: canvas, x: origin.x + ux / 90 * size.width, y: origin.y + uy / 100 * size.height)
        }

        // 黙っているとき：体の色が見え、口は閉じ、目は開いている
        let state = RenderState(manifest: manifest, events: RecordedEvents(), voice: voice)
        let blinkAt = try XCTUnwrap(state.avatar.blinks.first)
        XCTAssertLessThan(blinkAt, 3.5)
        let quiet = frame(blinkAt - 0.5, manifest)
        var c = at(quiet, 45, 15)
        XCTAssertGreaterThan(c.r, 200, "体")
        XCTAssertLessThan(c.b, 120)
        XCTAssertGreaterThan(at(quiet, 45, 34).r, 200, "口は閉じている")
        XCTAssertLessThan(at(quiet, 28.5, 61).r, 90, "目は開いている")
        // キャラクターの外は背景のまま
        c = color(quiet, canvas: canvas, x: origin.x - 30, y: 100)
        XCTAssertGreaterThan(c.b, 240)
        XCTAssertLessThan(c.r, 20)

        // まばたき：目を閉じる
        XCTAssertGreaterThan(at(frame(blinkAt + 0.05, manifest), 28.5, 61).r, 200, "目を閉じている")

        // 話しているとき：口が開く
        XCTAssertLessThan(at(frame(5.0, manifest), 45, 34).r, 170, "口が開いている")

        // 声の音量を 0 にしたときと、速度を変えたクリップ（音を消す）では、口を動かさない
        var muted = manifest
        muted.audio.micVolume = 0
        XCTAssertGreaterThan(at(frame(5.0, muted), 45, 34).r, 200)
        var fast = manifest
        fast.setTimelineRate(2, for: try XCTUnwrap(fast.timelineItem(at: 1)).item.id)
        XCTAssertGreaterThan(at(frame(5.0, fast), 45, 34).r, 200)

        // 位置と大きさ
        var moved = manifest
        moved.avatar.anchor = .topLeft
        moved.avatar.marginY = 0.1
        let movedOrigin = FrameRenderer.avatarOrigin(settings: moved.avatar, size: size, unit: 720, canvas: canvas)
        XCTAssertEqual(movedOrigin.x, 22)
        XCTAssertEqual(movedOrigin.y, 720 - 72 - 245)
        let movedFrame = frame(blinkAt - 0.5, moved)
        XCTAssertGreaterThan(color(movedFrame, canvas: canvas, x: movedOrigin.x + size.width / 2, y: movedOrigin.y + 40).r, 200)
        XCTAssertGreaterThan(at(movedFrame, 45, 15).b, 240, "元の場所には出ない")

        // 話し始めに弾む（動きを入れたとき）。足もとの少し下が、持ち上がったぶん背景になる
        var lively = manifest
        lively.avatar.motion = 1
        lively.avatar.marginY = 0.05
        let onset = try XCTUnwrap(state.avatar.onsets.first)
        let foot = (x: origin.x + size.width / 2, y: CGFloat(36 + 20))
        XCTAssertGreaterThan(color(frame(blinkAt - 0.5, lively), canvas: canvas, x: foot.x, y: foot.y).r, 150, "立っているとき")
        XCTAssertGreaterThan(color(frame(onset + 0.14, lively), canvas: canvas, x: foot.x, y: foot.y).b, 240, "弾んでいるとき")

        // アバターを出すあいだは、カメラ映像は出さない
        let camera = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        var withCamera = manifest
        withCamera.camera.shape = .square
        withCamera.camera.anchor = .bottomLeft
        c = color(frame(1, withCamera, camera: camera), canvas: canvas, x: 100, y: 100)
        XCTAssertGreaterThan(c.b, 240)
        withCamera.avatar.enabled = false
        c = color(frame(1, withCamera, camera: camera), canvas: canvas, x: 100, y: 100)
        XCTAssertGreaterThan(c.g, 200)
        XCTAssertLessThan(at(frame(1, withCamera, camera: camera), 45, 15).r, 20, "アバターは出ない")

        // 画像のアバター：口の状態で画像を切り替える。無い状態は、近い状態の画像で代える
        let dir = try folder("images.katsuben")
        let avatarDir = Project.avatarDirectory(in: dir)
        try FileManager.default.createDirectory(at: avatarDir, withIntermediateDirectories: true)
        try writePNG(color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 100, height: 200, to: avatarDir.appendingPathComponent("idle.png"))
        try writePNG(color: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), width: 100, height: 200, to: avatarDir.appendingPathComponent("talk.png"))
        var pictures = manifest
        pictures.avatar.kind = .images
        pictures.avatar.files = ["idle": "idle.png", "talk": "talk.png"]
        // 高さ 245 に合わせて、幅は 100 × 245 / 200 = 122
        let pictureCenter = (x: CGFloat(1280 - 22 - 61), y: CGFloat(120))
        c = color(frame(blinkAt - 0.5, pictures, directory: dir), canvas: canvas, x: pictureCenter.x, y: pictureCenter.y)
        XCTAssertGreaterThan(c.r, 240)
        XCTAssertLessThan(c.g, 20)
        c = color(frame(5.0, pictures, directory: dir), canvas: canvas, x: pictureCenter.x, y: pictureCenter.y)
        XCTAssertGreaterThan(c.g, 240, "話しているときの画像")
        XCTAssertLessThan(c.r, 20)
        c = color(frame(blinkAt + 0.05, pictures, directory: dir), canvas: canvas, x: pictureCenter.x, y: pictureCenter.y)
        XCTAssertGreaterThan(c.r, 240, "まばたきの画像が無ければ、通常の画像")
        XCTAssertGreaterThan(color(frame(1, pictures, directory: dir), canvas: canvas, x: 1280 - 22 - 122 - 20, y: 120).b, 240, "画像の幅の外は背景")
        XCTAssertEqual(AvatarPose.candidates(mouthOpen: true, blink: true).first, .blinkTalk)
        XCTAssertEqual(Array(AvatarPose.candidates(mouthOpen: true, blink: true).prefix(2)), [.blinkTalk, .talk])

        // 画像がまだ無いあいだ、フォルダの外を指す名前のときは、標準キャラクターを出す
        var unsafe = pictures
        unsafe.avatar.files = ["idle": "../idle.png"]
        XCTAssertTrue(unsafe.avatarImageURLs(in: dir).isEmpty)
        XCTAssertGreaterThan(at(frame(blinkAt - 0.5, unsafe, directory: dir), 45, 15).r, 200)
        XCTAssertLessThan(at(frame(blinkAt - 0.5, unsafe, directory: dir), 28.5, 61).r, 90)

        // 目で確かめるための一覧（KATSUBEN_TEST_OUT があるときだけ）
        if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
            let glyph = AvatarGlyph()
            let cell = CGSize(width: 300, height: 320)
            var sheet = CIImage(color: CIColor(red: 0.16, green: 0.18, blue: 0.24)).cropped(to: CGRect(x: 0, y: 0, width: cell.width * 5, height: cell.height * 2))
            let colors = [AvatarSettings().color, RGBA(1, 0.62, 0.3)]
            for (row, color) in colors.enumerated() {
                let poses: [(Double, Bool)] = [(0, false), (0.34, false), (0.67, false), (1, false), (0.5, true)]
                for (i, pose) in poses.enumerated() {
                    let image = try XCTUnwrap(glyph.image(height: 280, openness: pose.0, blink: pose.1, color: color))
                    sheet = image.transformed(by: CGAffineTransform(translationX: cell.width * CGFloat(i) + 24, y: cell.height * CGFloat(row) + 20)).composited(over: sheet)
                }
            }
            try writePNG(sheet, size: CGSize(width: cell.width * 5, height: cell.height * 2), to: URL(fileURLWithPath: out).appendingPathComponent("avatar-glyph.png"))
            var shown = manifest
            shown.avatar.color = AvatarSettings().color
            shown.canvas.background = .gradient
            try writePNG(frame(5.0, shown), size: canvas, to: URL(fileURLWithPath: out).appendingPathComponent("avatar-frame.png"))
        }
    }

    // MARK: - 保存

    func testAvatarSettingsStorage() throws {
        // 既定では出さない
        XCTAssertFalse(ProjectManifest().avatar.enabled)

        // 保存して読み直せる
        var manifest = ProjectManifest()
        manifest.avatar.enabled = true
        manifest.avatar.kind = .images
        manifest.avatar.files = ["idle": "idle.png", "talk": "talk.png"]
        manifest.avatar.stamp = 12
        manifest.avatar.anchor = .topLeft
        manifest.avatar.sensitivity = 0.8
        let data = try JSONEncoder().encode(manifest)
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: data).avatar, manifest.avatar)

        // アバターの設定が無い、以前のプロジェクトも読める
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object["avatar"])
        object["avatar"] = nil
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object)).avatar, AvatarSettings())
        // 項目が足りなくても、あるものは生かす。知らない種類は標準キャラクターにする
        object["avatar"] = ["enabled": true, "kind": "vrm", "size": 0.5]
        let partial = try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object)).avatar
        XCTAssertTrue(partial.enabled)
        XCTAssertEqual(partial.kind, .builtin)
        XCTAssertEqual(partial.size, 0.5)
        XCTAssertEqual(partial.motion, AvatarSettings().motion)

        // 人から受け取ったプロジェクト：フォルダの外を指す画像の名前は捨てる
        let dir = try folder("storage.katsuben")
        manifest.avatar.files = ["idle": "../../secret.png", "talk": "talk.png", "blink": "sub/blink.png"]
        try ProjectStore.saveManifest(manifest, to: dir)
        try Data().write(to: dir.appendingPathComponent("screen.mov"))
        try FileManager.default.createDirectory(at: Project.avatarDirectory(in: dir), withIntermediateDirectories: true)
        try Data().write(to: Project.avatarDirectory(in: dir).appendingPathComponent("talk.png"))
        XCTAssertEqual(try ProjectStore.load(dir).manifest.avatar.files, ["talk": "talk.png"])
    }

    // MARK: - 書き出し

    /// 単色の短い画面映像を作る
    private func makeScreen(url: URL, width: Int, height: Int, seconds: Double, fps: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<Int(seconds * Double(fps)) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pb = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pb, [])
            let ctx = try XCTUnwrap(CGContext(
                data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ))
            ctx.setFillColor(NSColor(srgbRed: 0.1, green: 0.1, blue: 0.9, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    /// マイクの声だけの録画（カメラなし）を書き出すと、声に合わせて口が動くアバターが入る
    func testExportWithAvatar() async throws {
        let dir = try folder("export.katsuben")
        try await makeScreen(url: dir.appendingPathComponent("screen.mov"), width: 640, height: 360, seconds: 3, fps: 30)
        try writeWAV(to: dir.appendingPathComponent("mic.wav"), silence: 1.5, tone: 1.5)

        var manifest = ProjectManifest()
        manifest.name = "avatar"
        manifest.media.width = 640
        manifest.media.height = 360
        manifest.media.duration = 3
        manifest.media.fps = 30
        manifest.media.micFile = "mic.wav"
        manifest.canvas.padding = 0
        manifest.export.fps = 30
        manifest.export.resolution = .source
        manifest.avatar.enabled = true
        manifest.avatar.color = RGBA(1, 0.25, 0.2)
        manifest.avatar.size = 0.8
        manifest.avatar.motion = 0
        manifest.avatar.marginY = 0
        try ProjectStore.saveManifest(manifest, to: dir)
        try ProjectStore.saveEvents(RecordedEvents(), to: dir)
        let project = try ProjectStore.load(dir)
        XCTAssertNil(project.cameraURL)

        let out = dir.deletingLastPathComponent().appendingPathComponent("avatar-export.mp4")
        try await Exporter().export(project: project, to: out) { _ in }

        let asset = AVURLAsset(url: out)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let canvas = CGSize(width: 640, height: 360)
        // 高さ 360 × 0.8 = 288、幅 259。右下の角から 11 の位置
        let size = CGSize(width: (288 * AvatarGlyph.aspect).rounded(), height: 288)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: size, unit: 360, canvas: canvas)
        func mouth(at time: Double) async throws -> (r: Int, g: Int, b: Int) {
            let cg = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            XCTAssertEqual(cg.width, 640)
            return color(CIImage(cgImage: cg), canvas: canvas, x: origin.x + 45 / 90 * size.width, y: origin.y + 0.34 * size.height)
        }
        // まばたきの時刻と重ならない位置で比べる（口の位置は、まばたきに関係しない）
        let quiet = try await mouth(at: 0.8)
        XCTAssertGreaterThan(quiet.r, 190, "黙っているあいだは口を閉じている")
        let talking = try await mouth(at: 2.3)
        XCTAssertLessThan(talking.r, 170, "音が鳴っているあいだは口が開いている")
        print("EXPORTED: \(out.path)")
    }
}

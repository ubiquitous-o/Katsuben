import AppKit
import AVFoundation
import CoreImage
import simd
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

    /// 透明な絵（100×200）の一部を塗った、部品の絵を書く。rect は左下が原点
    private func writePart(_ url: URL, _ rect: CGRect, _ color: NSColor) throws {
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 100, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(color.cgColor)
        ctx.fill(rect)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(ctx.makeImage()))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }

    private static let whole = CGRect(x: 0, y: 0, width: 100, height: 200)
    private static let eyes = CGRect(x: 20, y: 140, width: 60, height: 20)
    private static let lips = CGRect(x: 30, y: 60, width: 40, height: 20)
    private static let brows = CGRect(x: 20, y: 170, width: 60, height: 10)
    private static let fringe = CGRect(x: 0, y: 180, width: 100, height: 20)

    /// nicotalk の「キャラ素材」の形のフォルダを作る。体は赤（01 は紫）、目は白→灰→黒、口は黄→水色→緑
    private func makeNicotalkCharacter(at dir: URL) throws {
        func part(_ path: String, _ rect: CGRect, _ color: NSColor) throws { try writePart(dir.appendingPathComponent(path), rect, color) }
        try part("体/00.png", Self.whole, rgb(1, 0, 0))
        try part("体/01.png", Self.whole, rgb(1, 0, 1))
        try part("目/00.png", Self.eyes, rgb(1, 1, 1))
        try part("目/00a.png", Self.eyes, rgb(0.5, 0.5, 0.5))
        try part("目/00b.png", Self.eyes, rgb(0, 0, 0))
        try part("目/00k.png", Self.eyes, rgb(0, 1, 0))
        try part("目/01.png", Self.eyes, rgb(0, 0, 1))
        try part("目/02z.png", Self.eyes, rgb(0, 1, 1))
        try part("口/00.png", Self.lips, rgb(1, 1, 0))
        try part("口/00a.png", Self.lips, rgb(0, 1, 1))
        try part("口/00b.png", Self.lips, rgb(0, 1, 0))
        try part("口/05.png", Self.lips, rgb(1, 1, 1))
        try part("眉/00.png", Self.brows, rgb(0, 0, 1))
        try part("髪/00.png", Self.fringe, rgb(1, 0.5, 0))
        try part("髪/01.png", Self.fringe, rgb(1, 1, 1, 0.5))
        try part("顔/00.png", CGRect(x: 0, y: 100, width: 20, height: 20), rgb(1, 0.5, 0.5))
        try part("顔/02b.png", CGRect(x: 0, y: 0, width: 100, height: 40), rgb(0.5, 0.5, 0.5))
        try part("後/01.png", Self.whole, rgb(0.3, 0.3, 0.3))
        try part("後/02u1.png", Self.whole, rgb(0.3, 0.3, 0.3))
        try part("後/02m1.png", CGRect(x: 0, y: 0, width: 100, height: 10), rgb(1, 1, 1))
        try part("他/01.png", CGRect(x: 80, y: 100, width: 20, height: 20), rgb(0, 0, 0))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("全"), withIntermediateDirectories: true)
        let sets = "01=顔00-眉00-目00-口00-体00-後00-他00\r\n02=顔02-眉00-目01-口05-体01-後01-他01\r\n\r\n"
        try XCTUnwrap(sets.data(using: .shiftJIS)).write(to: dir.appendingPathComponent("全/セット.txt"))
        try Data("terms".utf8).write(to: dir.appendingPathComponent("readme.txt"))
        try Data("psd".utf8).write(to: dir.appendingPathComponent("元データ.psd"))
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
        // 目の閉じ具合：すばやく閉じて（0.05 秒で閉じきる）、開いて戻る
        XCTAssertEqual(track.blinkAmount(at: first - 0.01), 0)
        XCTAssertEqual(track.blinkAmount(at: first + 0.048), 1, accuracy: 0.01)
        XCTAssertEqual(track.blinkAmount(at: first + 0.084), 0.5, accuracy: 0.01)
        XCTAssertEqual(track.blinkAmount(at: first + 0.2), 0)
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
        let source = try folder("material/テスト式キャラ")
        try makeNicotalkCharacter(at: source)
        let character = try XCTUnwrap(AvatarCharacter.scan(directory: source))

        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 6
        manifest.canvas.background = .solid
        manifest.canvas.colorA = RGBA(0, 0, 1)
        manifest.avatar.enabled = true
        // 置く場所と大きさは、決め打ちにする（高さ 34%、左右 3%、上下 2%）
        manifest.avatar.characterPlacement = .former
        // 絵を動かさない（カメラ映像から動かす設定で、感度を 0 に。カメラ映像は無い）
        manifest.avatar.motionMode = .camera
        manifest.avatar.motion = 0
        manifest.avatar.marginY = 0
        XCTAssertEqual(manifest.avatar.kind, .character)
        XCTAssertEqual(manifest.avatar.anchor, .bottomRight)
        manifest.avatar.kind = .character
        manifest.avatar.character = character.name
        manifest.avatar.parts = ["body": "00", "eye": "00", "mouth": "00"]

        let voice = levels(seconds: 6, voices: [(4.0...5.5, 0.2)])
        let renderer = FrameRenderer()
        func frame(_ time: Double, _ manifest: ProjectManifest, camera: CIImage? = nil, directory: URL? = nil, character: AvatarCharacter? = character) -> CIImage {
            renderer.render(screen: nil, camera: camera, time: time, state: RenderState(manifest: manifest, events: RecordedEvents(), directory: directory, voice: voice, character: character), canvas: canvas)
        }

        // 高さは 720 × 0.34 = 245、幅は 100 × 245 / 200 = 123。右下の角から 22 の位置に、下端を画面の下に付けて置く
        let size = CGSize(width: 123, height: 245)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: size, unit: 720, canvas: canvas)
        XCTAssertEqual(origin.x, 1280 - 22 - size.width)
        XCTAssertEqual(origin.y, 0)
        /// 素材の絵（幅 100・高さ 200）の位置の色
        func at(_ image: CIImage, _ ux: CGFloat, _ uy: CGFloat) -> (r: Int, g: Int, b: Int) {
            color(image, canvas: canvas, x: origin.x + ux / 100 * size.width, y: origin.y + uy / 200 * size.height)
        }
        let body = (x: CGFloat(50), y: CGFloat(110)), eye = (x: CGFloat(50), y: CGFloat(150)), mouth = (x: CGFloat(50), y: CGFloat(70))

        // 黙っているとき：体が見え、口は閉じた絵（黄）、目は開いた絵（白）
        let state = RenderState(manifest: manifest, events: RecordedEvents(), voice: voice, character: character)
        XCTAssertNotNil(state.avatarLook)
        let blinkAt = try XCTUnwrap(state.avatar.blinks.first)
        XCTAssertLessThan(blinkAt, 3.5)
        let quiet = frame(blinkAt - 0.5, manifest)
        var c = at(quiet, body.x, body.y)
        XCTAssertGreaterThan(c.r, 240, "体")
        XCTAssertLessThan(c.b, 20)
        c = at(quiet, mouth.x, mouth.y)
        XCTAssertGreaterThan(c.r, 240, "口は閉じている")
        XCTAssertGreaterThan(c.g, 240)
        XCTAssertLessThan(c.b, 20)
        c = at(quiet, eye.x, eye.y)
        XCTAssertGreaterThan(min(c.r, c.g, c.b), 240, "目は開いている")
        // キャラクターの外は背景のまま
        c = color(quiet, canvas: canvas, x: origin.x - 30, y: 100)
        XCTAssertGreaterThan(c.b, 240)
        XCTAssertLessThan(c.r, 20)

        // まばたき：目を閉じた絵（黒）
        c = at(frame(blinkAt + 0.05, manifest), eye.x, eye.y)
        XCTAssertLessThan(max(c.r, c.g, c.b), 20, "目を閉じている")

        // 話しているとき：口を開いた絵（緑）
        c = at(frame(5.0, manifest), mouth.x, mouth.y)
        XCTAssertLessThan(c.r, 20, "口が開いている")
        XCTAssertGreaterThan(c.g, 240)
        XCTAssertLessThan(c.b, 20)

        // 声の音量を 0 にしたときと、速度を変えたクリップ（音を消す）では、口を動かさない
        var muted = manifest
        muted.audio.micVolume = 0
        XCTAssertGreaterThan(at(frame(5.0, muted), mouth.x, mouth.y).r, 240)
        var fast = manifest
        fast.setTimelineRate(2, for: try XCTUnwrap(fast.timelineItem(at: 1)).item.id)
        XCTAssertGreaterThan(at(frame(5.0, fast), mouth.x, mouth.y).r, 240)

        // 話しているあいだだけ、体の絵を差し替える（紫）。黙っているあいだは、もとの体
        var gesturing = manifest
        gesturing.avatar.talkingBody = "01"
        XCTAssertGreaterThan(at(frame(5.0, gesturing), body.x, body.y).b, 240, "話しているときの体")
        XCTAssertLessThan(at(frame(blinkAt - 0.5, gesturing), body.x, body.y).b, 20)
        XCTAssertLessThan(at(frame(5.0, manifest), body.x, body.y).b, 20, "差し替えなければ、そのまま")

        // 位置と大きさ
        var moved = manifest
        moved.avatar.anchor = .topLeft
        moved.avatar.marginY = 0.1
        let movedOrigin = FrameRenderer.avatarOrigin(settings: moved.avatar, size: size, unit: 720, canvas: canvas)
        XCTAssertEqual(movedOrigin.x, 22)
        XCTAssertEqual(movedOrigin.y, 720 - 72 - 245)
        let movedFrame = frame(blinkAt - 0.5, moved)
        XCTAssertGreaterThan(color(movedFrame, canvas: canvas, x: movedOrigin.x + size.width / 2, y: movedOrigin.y + 40).r, 240)
        XCTAssertGreaterThan(at(movedFrame, body.x, body.y).b, 240, "元の場所には出ない")
        var flipped = manifest
        flipped.avatar.parts["other"] = "01"
        XCTAssertLessThan(at(frame(blinkAt - 0.5, flipped), 90, 110).r, 20, "その他の部品は右")
        flipped.avatar.mirrored = true
        XCTAssertLessThan(at(frame(blinkAt - 0.5, flipped), 10, 110).r, 20, "左右反転")

        // 話し始めに弾む（動きを入れたとき）。足もとの少し下が、持ち上がったぶん背景になる
        var lively = manifest
        lively.avatar.motion = 1
        lively.avatar.marginY = 0.05
        let onset = try XCTUnwrap(state.avatar.onsets.first)
        let foot = (x: origin.x + size.width / 2, y: CGFloat(36 + 8))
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
        XCTAssertLessThan(at(frame(1, withCamera, camera: camera), body.x, body.y).r, 20, "アバターは出ない")

        // 素材がこの Mac に無い（または別の素材の）ときと、部品を選んでいないときは、何も出さない
        XCTAssertGreaterThan(at(frame(1, manifest, character: nil), body.x, body.y).b, 240)
        var other = manifest
        other.avatar.character = "べつの素材"
        XCTAssertNil(RenderState(manifest: other, events: RecordedEvents(), character: character).avatarLook)
        XCTAssertGreaterThan(at(frame(1, other), body.x, body.y).b, 240)
        var empty = manifest
        empty.avatar.parts = [:]
        XCTAssertGreaterThan(at(frame(1, empty), body.x, body.y).b, 240)

        if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
            var shown = manifest
            shown.canvas.background = .gradient
            shown.avatar.parts = character.defaultParts
            try writePNG(frame(5.0, shown), size: canvas, to: URL(fileURLWithPath: out).appendingPathComponent("avatar-frame.png"))
        }
    }

    // MARK: - キャラ素材

    /// nicotalk の「キャラ素材」の形のフォルダを調べる
    func testNicotalkCharacter() throws {
        let source = try folder("material/テスト式キャラ")
        try makeNicotalkCharacter(at: source)
        let character = try XCTUnwrap(AvatarCharacter.scan(directory: source))
        XCTAssertEqual(character.format, .nicotalk)
        XCTAssertEqual(character.name, "テスト式キャラ")
        XCTAssertEqual(character.size, CGSize(width: 100, height: 200))
        func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }

        // 目は開→閉、口は閉→開の順。a〜j ではない絵（k など）はコマにしない
        XCTAssertEqual(character.items(.eye).map(\.id), ["00", "01", "02"])
        XCTAssertEqual(names(try XCTUnwrap(character.item(.eye, "00")).files), ["00.png", "00a.png", "00b.png"])
        XCTAssertTrue(try XCTUnwrap(character.item(.eye, "00")).isAnimated)
        XCTAssertFalse(try XCTUnwrap(character.item(.eye, "01")).isAnimated)
        XCTAssertTrue(try XCTUnwrap(character.item(.eye, "02")).includesBrow, "z の付く目は、眉も描いてある")
        XCTAssertEqual(names(try XCTUnwrap(character.item(.mouth, "00")).files), ["00.png", "00a.png", "00b.png"])
        // 髪は 2 枚で 1 組。顔の b は、乗算で手前に重ねる。後ろの m は、いちばん手前
        XCTAssertEqual(character.items(.hair).count, 1)
        XCTAssertEqual(names(try XCTUnwrap(character.items(.hair).first).front), ["01.png"])
        XCTAssertNil(try XCTUnwrap(character.item(.face, "00")).blend)
        XCTAssertEqual(try XCTUnwrap(character.item(.face, "02")).blend, "CIMultiplyBlendMode")
        XCTAssertEqual(names(try XCTUnwrap(character.item(.back, "02")).files), ["02u1.png"])
        XCTAssertEqual(names(try XCTUnwrap(character.item(.back, "02")).front), ["02m1.png"])
        XCTAssertEqual(names(character.documents), ["readme.txt"])

        // セット（Shift_JIS）。素材に無い番号（後00・他00）は「なし」
        XCTAssertEqual(character.presets.map(\.id), ["01", "02"])
        XCTAssertEqual(character.presets[0].parts, ["face": "00", "brow": "00", "eye": "00", "mouth": "00", "body": "00"])
        XCTAssertEqual(character.presets[1].parts["back"], "01")
        XCTAssertEqual(character.defaultParts, ["face": "00", "brow": "00", "eye": "00", "mouth": "00", "body": "00", "hair": "00"])
        let second = character.applying(character.presets[1], to: character.defaultParts)
        XCTAssertEqual(second["hair"], "00", "セットに書かれない髪は、そのまま")
        XCTAssertEqual(second["other"], "01")

        // 重ねる順：後ろ→体→顔→髪→眉→目→口→半透明の前髪→乗算の顔→その他→手前の後ろ
        var settings = AvatarSettings()
        settings.parts = character.defaultParts
        var look = try XCTUnwrap(character.look(for: settings))
        func path(_ layers: [AvatarCharacterLook.Layer]) -> [String] {
            layers.map { "\($0.url.deletingLastPathComponent().lastPathComponent)/\($0.url.lastPathComponent)" }
        }
        XCTAssertEqual(path(look.layers(mouth: 0, blink: 0, talking: false)), ["体/00.png", "顔/00.png", "髪/00.png", "眉/00.png", "目/00.png", "口/00.png", "髪/01.png"])
        XCTAssertEqual(path(look.layers(mouth: 1, blink: 1, talking: false)).suffix(3), ["目/00b.png", "口/00b.png", "髪/01.png"])
        XCTAssertEqual(path(look.layers(mouth: 0.5, blink: 0.4, talking: false))[4...5], ["目/00a.png", "口/00a.png"])
        XCTAssertEqual(path(look.layers(mouth: .nan, blink: -3, talking: true))[4...5], ["目/00.png", "口/00.png"])
        settings.parts = ["body": "00", "face": "02", "eye": "02", "brow": "00", "mouth": "05", "back": "02", "other": "01", "hair": "00"]
        settings.talkingBody = "01"
        look = try XCTUnwrap(character.look(for: settings))
        XCTAssertEqual(path(look.layers(mouth: 1, blink: 1, talking: false)), ["後/02u1.png", "体/00.png", "髪/00.png", "目/02z.png", "口/05.png", "髪/01.png", "顔/02b.png", "他/01.png", "後/02m1.png"])
        XCTAssertEqual(look.layers(mouth: 0, blink: 0, talking: false)[6].blend, "CIMultiplyBlendMode")
        XCTAssertEqual(path(look.layers(mouth: 0, blink: 0, talking: true))[1], "体/01.png")
        settings.parts = ["body": "77"]
        XCTAssertNil(character.look(for: settings), "無い番号だけなら、重ねる絵が無い")

        // 乗算の絵は、下の絵がある所にだけ効く。体（赤）の下のほうが暗くなり、透明な所には色が付かない
        var manifest = ProjectManifest()
        manifest.media.width = 400
        manifest.media.height = 400
        manifest.canvas.background = .solid
        manifest.canvas.colorA = RGBA(0, 0, 1)
        manifest.avatar.enabled = true
        manifest.avatar.kind = .character
        manifest.avatar.character = character.name
        manifest.avatar.parts = ["body": "00", "face": "02", "hair": "00"]
        manifest.avatar.size = 0.5
        // 絵を動かさない（カメラ映像から動かす設定で、感度を 0 に。カメラ映像は無い）
        manifest.avatar.motionMode = .camera
        manifest.avatar.motion = 0
        manifest.avatar.marginX = 0
        manifest.avatar.marginY = 0
        let canvas = CGSize(width: 400, height: 400)
        let image = FrameRenderer().render(screen: nil, camera: nil, time: 0, state: RenderState(manifest: manifest, events: RecordedEvents(), character: character), canvas: canvas)
        var c = color(image, canvas: canvas, x: 350, y: 20)
        XCTAssertGreaterThan(c.r, 100, "乗算で暗くなった体")
        XCTAssertLessThan(c.r, 160)
        XCTAssertLessThan(c.b, 20)
        c = color(image, canvas: canvas, x: 350, y: 100)
        XCTAssertGreaterThan(c.r, 240, "乗算の絵の外は、もとの体の色")
        // 半透明の前髪は、奥の前髪（オレンジ）の上に白が半分かかる
        c = color(image, canvas: canvas, x: 350, y: 190)
        XCTAssertGreaterThan(c.g, 170)
        XCTAssertLessThan(c.g, 215)

        // 素材置き場へ読み込む。絵と設定と文書だけをコピーする。プロジェクトの外を指す名前は受け付けない
        let root = try folder("library")
        XCTAssertTrue(AvatarCharacterLibrary.names(in: root).isEmpty)
        XCTAssertEqual(try AvatarCharacterLibrary.importFolder(source, into: root), "テスト式キャラ")
        XCTAssertEqual(AvatarCharacterLibrary.names(in: root), ["テスト式キャラ"])
        let imported = try XCTUnwrap(AvatarCharacterLibrary.character(named: "テスト式キャラ", in: root))
        XCTAssertEqual(imported.items(.eye).map(\.id), character.items(.eye).map(\.id))
        XCTAssertEqual(imported.presets, character.presets)
        XCTAssertEqual(names(imported.documents), ["readme.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: imported.directory.appendingPathComponent("元データ.psd").path))
        // もう一度読み込むと、置き換える
        try FileManager.default.removeItem(at: source.appendingPathComponent("目/01.png"))
        try AvatarCharacterLibrary.importFolder(source, into: root)
        XCTAssertEqual(AvatarCharacterLibrary.character(named: "テスト式キャラ", in: root)?.items(.eye).map(\.id), ["00", "02"])
        XCTAssertNil(AvatarCharacterLibrary.character(named: "../material/テスト式キャラ", in: root))
        XCTAssertNil(AvatarCharacterLibrary.character(named: "", in: root))
        XCTAssertNil(AvatarCharacterLibrary.character(named: "無い素材", in: root))
        let notMaterial = try folder("not-material")
        XCTAssertThrowsError(try AvatarCharacterLibrary.importFolder(notMaterial, into: root))

        // 素材は人から受け取ることがある。リンクや、文書の名前をしたフォルダは読まない（素材の外のファイルを取り込まない）
        let outside = try folder("outside")
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        try writePart(outside.appendingPathComponent("photo.png"), Self.eyes, rgb(1, 0, 1))
        let files = FileManager.default
        try files.createSymbolicLink(at: source.appendingPathComponent("linked.txt"), withDestinationURL: outside.appendingPathComponent("secret.txt"))
        try files.createSymbolicLink(at: source.appendingPathComponent("目/09.png"), withDestinationURL: outside.appendingPathComponent("photo.png"))
        try files.createDirectory(at: source.appendingPathComponent("folder.txt/deep"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: source.appendingPathComponent("folder.txt/deep/file.bin"))
        try files.removeItem(at: source.appendingPathComponent("後"))
        try files.createSymbolicLink(at: source.appendingPathComponent("後"), withDestinationURL: outside)
        let risky = try XCTUnwrap(AvatarCharacter.scan(directory: source))
        XCTAssertEqual(names(risky.documents), ["readme.txt"])
        XCTAssertEqual(risky.items(.eye).map(\.id), ["00", "02"])
        XCTAssertTrue(risky.items(.back).isEmpty, "リンクのフォルダは読まない")
        XCTAssertTrue(risky.canOpen(try XCTUnwrap(risky.documents.first)))
        XCTAssertFalse(risky.canOpen(source.appendingPathComponent("linked.txt")))
        XCTAssertFalse(risky.canOpen(outside.appendingPathComponent("secret.txt")))
        try AvatarCharacterLibrary.importFolder(source, into: root)
        let kept = root.appendingPathComponent("テスト式キャラ")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: kept.path).filter { $0.hasSuffix(".txt") }, ["readme.txt"])
        XCTAssertFalse(files.fileExists(atPath: kept.appendingPathComponent("目/09.png").path))
        XCTAssertFalse(files.fileExists(atPath: kept.appendingPathComponent("後").path))
    }

    /// YMM4 の「動く立ち絵」の形のフォルダを調べる
    func testYMM4Character() throws {
        let source = try folder("material/ymm4キャラ")
        func part(_ path: String, _ rect: CGRect, _ color: NSColor) throws { try writePart(source.appendingPathComponent(path), rect, color) }
        try part("体/ふつう.png", Self.whole, rgb(1, 0, 0))
        try part("目/ふつう.png", Self.eyes, rgb(1, 1, 1))
        try part("目/ふつう.0.png", Self.eyes, rgb(0, 0, 0))
        try part("目/ふつう.1.png", Self.eyes, rgb(0.5, 0.5, 0.5))
        try part("目/ジト目.png", Self.eyes, rgb(0, 0, 1))
        try part("口/笑い.png", Self.lips, rgb(0, 1, 0))
        try part("口/笑い.0.png", Self.lips, rgb(1, 1, 0))
        try part("口/笑い.1.png", Self.lips, rgb(0, 1, 1))
        try part("口/笑い.a.png", Self.lips, rgb(1, 1, 1))
        try part("眉/ふつう.png", Self.brows, rgb(0, 0, 1))
        try part("髪/前髪.png", Self.fringe, rgb(1, 0.5, 0))
        try Data("opacity=0.5\n".utf8).write(to: source.appendingPathComponent("髪/前髪.ini"))
        try part("顔色/青ざめ.png", CGRect(x: 0, y: 0, width: 100, height: 40), rgb(0.5, 0.5, 0.5))
        try Data("blend=3\n".utf8).write(to: source.appendingPathComponent("顔色/青ざめ.ini"))
        try part("顔色/赤面.png", CGRect(x: 0, y: 100, width: 20, height: 20), rgb(1, 0.5, 0.5))
        try part("他/汗.png", CGRect(x: 80, y: 100, width: 20, height: 20), rgb(0, 0, 0))

        let character = try XCTUnwrap(AvatarCharacter.scan(directory: source))
        XCTAssertEqual(character.format, .ymm4)
        XCTAssertTrue(character.presets.isEmpty)
        func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }
        // 「名前.0.png」が閉じた絵。目は開→閉、口は閉→開の順に並べる。あいうえおの絵は使わない
        XCTAssertEqual(character.items(.eye).map(\.id).sorted(), ["ふつう", "ジト目"].sorted())
        XCTAssertEqual(names(try XCTUnwrap(character.item(.eye, "ふつう")).files), ["ふつう.png", "ふつう.1.png", "ふつう.0.png"])
        XCTAssertEqual(names(try XCTUnwrap(character.item(.mouth, "笑い")).files), ["笑い.0.png", "笑い.1.png", "笑い.png"])
        XCTAssertEqual(try XCTUnwrap(character.item(.hair, "前髪")).frontOpacity, 0.5)
        XCTAssertEqual(try XCTUnwrap(character.item(.face, "青ざめ")).blend, "CIMultiplyBlendMode")
        XCTAssertNil(try XCTUnwrap(character.item(.face, "赤面")).blend)
        // はじめは、顔色を重ねない
        XCTAssertEqual(character.defaultParts, ["body": "ふつう", "hair": "前髪", "brow": "ふつう", "eye": "ふつう", "mouth": "笑い"])

        // 重ねる順：後ろ→体→顔色→髪→口→目→眉→半透明の髪→重ね方を指定した顔色→その他
        var settings = AvatarSettings()
        settings.parts = character.defaultParts
        settings.parts["face"] = "青ざめ"
        settings.parts["other"] = "汗"
        let look = try XCTUnwrap(character.look(for: settings))
        let layers = look.layers(mouth: 1, blink: 1, talking: false)
        XCTAssertEqual(layers.map { "\($0.url.deletingLastPathComponent().lastPathComponent)/\($0.url.lastPathComponent)" },
                       ["体/ふつう.png", "髪/前髪.png", "口/笑い.png", "目/ふつう.0.png", "眉/ふつう.png", "髪/前髪.png", "顔色/青ざめ.png", "他/汗.png"])
        XCTAssertEqual(layers[5].opacity, 0.5)
        XCTAssertEqual(layers[6].blend, "CIMultiplyBlendMode")

        // 読み込むと、設定のファイル（.ini）も一緒にコピーする
        let root = try folder("library-ymm4")
        try AvatarCharacterLibrary.importFolder(source, into: root)
        let imported = try XCTUnwrap(AvatarCharacterLibrary.character(named: "ymm4キャラ", in: root))
        XCTAssertEqual(imported.format, .ymm4)
        XCTAssertEqual(try XCTUnwrap(imported.item(.hair, "前髪")).frontOpacity, 0.5)

        // 番号だけの名前でも、「顔」も「全」も無く、コマが「.0」の形なら YMM4
        let numbered = try folder("material/numbered")
        try writePart(numbered.appendingPathComponent("目/00.png"), Self.eyes, rgb(1, 1, 1))
        try writePart(numbered.appendingPathComponent("目/00.0.png"), Self.eyes, rgb(0, 0, 0))
        try writePart(numbered.appendingPathComponent("体/00.png"), Self.whole, rgb(1, 0, 0))
        XCTAssertEqual(AvatarCharacter.scan(directory: numbered)?.format, .ymm4)
        try FileManager.default.removeItem(at: numbered.appendingPathComponent("目/00.0.png"))
        try writePart(numbered.appendingPathComponent("目/00a.png"), Self.eyes, rgb(0, 0, 0))
        XCTAssertEqual(AvatarCharacter.scan(directory: numbered)?.format, .nicotalk)
    }

    /// 手元にある実物の素材で、絵を確かめる（KATSUBEN_TEST_CHARACTER に素材のフォルダ、KATSUBEN_TEST_OUT に出力先）
    func testRealCharacter() throws {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_CHARACTER"],
              let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"]
        else { throw XCTSkip("実物の素材は、指定したときだけ確かめる") }
        let character = try XCTUnwrap(AvatarCharacter.scan(directory: URL(fileURLWithPath: path)))
        print("CHARACTER: \(character.name) \(character.format) \(character.size) " + AvatarPart.menuOrder.map { "\($0.folder)=\(character.items($0).count)" }.joined(separator: " ") + " sets=\(character.presets.count)")
        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 8
        manifest.avatar.enabled = true
        manifest.avatar.kind = .character
        manifest.avatar.character = character.name
        manifest.avatar.parts = character.defaultParts
        manifest.avatar.talkingBody = character.items(.body).dropFirst().first?.id
        manifest.avatar.size = 0.9
        manifest.avatar.anchor = .bottomCenter
        let voice = levels(seconds: 8, voices: [(4.0...6.5, 0.2)])
        let canvas = CGSize(width: 1280, height: 720)
        let renderer = FrameRenderer()
        let state = RenderState(manifest: manifest, events: RecordedEvents(), voice: voice, character: character)
        let blinkAt = try XCTUnwrap(state.avatar.blinks.first)
        // 黙っている・まばたきの途中・話している（口の開きが違う 3 つの時刻）を横に並べる
        let times = [blinkAt - 0.4, blinkAt + 0.03, blinkAt + 0.06, 4.03, 4.06, 5.0, 5.4]
        var sheet = CIImage(color: CIColor(red: 0.16, green: 0.18, blue: 0.24)).cropped(to: CGRect(x: 0, y: 0, width: 440 * CGFloat(times.count), height: 720))
        for (i, time) in times.enumerated() {
            let image = renderer.render(screen: nil, camera: nil, time: time, state: state, canvas: canvas)
                .cropped(to: CGRect(x: 420, y: 0, width: 440, height: 720))
            sheet = image.transformed(by: CGAffineTransform(translationX: 440 * CGFloat(i) - 420, y: 0)).composited(over: sheet)
        }
        try writePNG(sheet, size: sheet.extent.size, to: URL(fileURLWithPath: out).appendingPathComponent("character-\(character.name).png"))
    }

    // MARK: - 保存

    /// 3D モデルの絵（別に描いたもの）を、決まった場所と大きさで置く
    func testAvatarModelPlacement() throws {
        let canvas = CGSize(width: 1280, height: 720)
        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 6
        manifest.canvas.background = .solid
        manifest.canvas.colorA = RGBA(0, 0, 1)
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        // 置く場所と大きさは、決め打ちにする（高さ 34%、左右 3%、上下 2%）
        manifest.avatar.vrmPlacement = .former
        manifest.avatar.zoom = 0
        manifest.avatar.marginY = 0
        let renderer = FrameRenderer()
        func frame(_ manifest: ProjectManifest, model: CIImage?) -> CIImage {
            renderer.render(screen: nil, camera: nil, time: 1, state: RenderState(manifest: manifest, events: RecordedEvents()), canvas: canvas, model: model)
        }

        // 描く大きさ：高さは 720 × 0.34 = 245、幅は寄り具合で決まる（全身は細く、寄るほど正方形に近づく）
        XCTAssertEqual(AvatarSettings.aspect(zoom: 0), 0.55)
        XCTAssertEqual(AvatarSettings.aspect(zoom: 0.5), 0.9)
        XCTAssertEqual(AvatarSettings.aspect(zoom: 0.75), 1)
        XCTAssertEqual(AvatarSettings.aspect(zoom: 1), 1)
        XCTAssertEqual(AvatarSettings.aspect(zoom: 0.25), 0.725, accuracy: 1e-9)
        XCTAssertEqual(AvatarSettings.aspect(zoom: -3), 0.55)
        XCTAssertEqual(AvatarSettings.aspect(zoom: 9), 1)
        let full = try XCTUnwrap(FrameRenderer.avatarModelSize(settings: manifest.avatar, canvas: canvas))
        XCTAssertEqual(full.height, 245)
        XCTAssertEqual(full.width, 135)
        manifest.avatar.size = 1e9
        XCTAssertNil(FrameRenderer.avatarModelSize(settings: manifest.avatar, canvas: canvas))
        manifest.avatar.size = 0.34

        // 緑一色の絵を 3D モデルの絵として渡す。右下に、その大きさで置かれる
        let green = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: full.width, height: full.height))
        let size = CGSize(width: full.width, height: full.height)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: size, unit: 720, canvas: canvas)
        var image = frame(manifest, model: green)
        var c = color(image, canvas: canvas, x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        XCTAssertGreaterThan(c.g, 240, "3D モデルの絵が出る")
        XCTAssertLessThan(c.b, 20)
        c = color(image, canvas: canvas, x: origin.x + size.width / 2, y: origin.y + 3)
        XCTAssertGreaterThan(c.g, 240, "全身は、下の端まで出す")
        // 絵には、表示範囲の外の余白が付いている（腕を広げたり上げたりしても切れないように）。置く場所は表示範囲で決まる
        let padding = FrameRenderer.avatarModelPadding(zoom: 0, width: full.width, height: full.height)
        XCTAssertEqual(padding.side, 50)
        XCTAssertEqual(padding.top, 41)
        c = color(image, canvas: canvas, x: origin.x - 6, y: origin.y + size.height / 2)
        XCTAssertGreaterThan(c.g, 240, "表示範囲の外の余白にも、絵が出る")
        c = color(image, canvas: canvas, x: origin.x - CGFloat(padding.side) - 6, y: origin.y + size.height / 2)
        XCTAssertGreaterThan(c.b, 240, "余白の外は背景のまま")
        c = color(image, canvas: canvas, x: origin.x + size.width / 2, y: origin.y + size.height + CGFloat(padding.top) - 4)
        XCTAssertGreaterThan(c.g, 240, "上の余白にも、絵が出る")
        c = color(image, canvas: canvas, x: origin.x + size.width / 2, y: origin.y + size.height + CGFloat(padding.top) + 6)
        XCTAssertGreaterThan(c.b, 240)
        // 寄るほど、体に対する余白は大きくなる。顔に寄った範囲では頭打ち
        let half = FrameRenderer.avatarModelPadding(zoom: 0.5, width: 220, height: 245)
        XCTAssertGreaterThan(half.side, padding.side)
        XCTAssertGreaterThan(half.top, padding.top)
        let face = FrameRenderer.avatarModelPadding(zoom: 1, width: 245, height: 245)
        XCTAssertEqual(face.side, 294)
        XCTAssertEqual(face.top, 196)
        XCTAssertEqual(FrameRenderer.avatarModelPadding(zoom: 0, width: 0, height: 0).side, 0)

        // 体の途中で切れる範囲では、下の端をぼかして消す
        manifest.avatar.zoom = 0.5
        let upper = try XCTUnwrap(FrameRenderer.avatarModelSize(settings: manifest.avatar, canvas: canvas))
        let upperSize = CGSize(width: upper.width, height: upper.height)
        let upperOrigin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: upperSize, unit: 720, canvas: canvas)
        image = frame(manifest, model: green.transformed(by: CGAffineTransform(scaleX: 2, y: 2)))
        c = color(image, canvas: canvas, x: upperOrigin.x + upperSize.width / 2, y: upperOrigin.y + 1)
        XCTAssertGreaterThan(c.b, 200, "下の端は背景が見える")
        c = color(image, canvas: canvas, x: upperOrigin.x + upperSize.width / 2, y: upperOrigin.y + upperSize.height * 0.5)
        XCTAssertGreaterThan(c.g, 240, "大きさが違う絵は、合わせて置く")
        if let out = ProcessInfo.processInfo.environment["KATSUBEN_TEST_OUT"] {
            try writePNG(image, size: canvas, to: URL(fileURLWithPath: out).appendingPathComponent("avatar-model-placement.png"))
        }

        // 3D モデルの絵がまだ無い（読み込み中など）あいだは、何も出さない
        image = frame(manifest, model: nil)
        c = color(image, canvas: canvas, x: upperOrigin.x + upperSize.width / 2, y: upperOrigin.y + upperSize.height * 0.5)
        XCTAssertGreaterThan(c.b, 240)
        XCTAssertLessThan(c.g, 20)
    }

    /// 動かし方（自動・カメラ映像・顔のみ）と、気分に合わせた目の差し替え
    func testCharacterMotionModes() throws {
        let canvas = CGSize(width: 1280, height: 720)
        let source = try folder("material/テスト式キャラ")
        try makeNicotalkCharacter(at: source)
        let character = try XCTUnwrap(AvatarCharacter.scan(directory: source))

        var manifest = ProjectManifest()
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 6
        manifest.canvas.background = .solid
        manifest.canvas.colorA = RGBA(0, 0, 1)
        manifest.avatar.enabled = true
        manifest.avatar.characterPlacement = .former
        manifest.avatar.marginY = 0
        manifest.avatar.motion = 1
        manifest.avatar.kind = .character
        manifest.avatar.character = character.name
        manifest.avatar.parts = ["body": "00", "eye": "00", "mouth": "00"]
        // 喜んでいるあいだは、目を 01（青）に差し替える
        manifest.avatar.moodParts = ["joy": ["eye": "01"], "anger": [:]]
        manifest.captions.segments = [CaptionSegment(start: 1, end: 3, text: "やった、最高です！"), CaptionSegment(start: 4, end: 5.5, text: "次へ進みます。")]
        XCTAssertEqual(manifest.avatar.motionMode, .auto)

        let voice = levels(seconds: 6, voices: [(1.0...3.0, 0.2), (4.0...5.5, 0.2)])
        let renderer = FrameRenderer()
        func frame(_ time: Double, _ manifest: ProjectManifest, body: AvatarBodyTrack? = nil) -> CIImage {
            renderer.render(screen: nil, camera: nil, time: time, state: RenderState(manifest: manifest, events: RecordedEvents(), voice: voice, character: character, body: body), canvas: canvas)
        }
        let size = CGSize(width: 123, height: 245)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: size, unit: 720, canvas: canvas)
        func at(_ image: CIImage, _ ux: CGFloat, _ uy: CGFloat) -> (r: Int, g: Int, b: Int) {
            color(image, canvas: canvas, x: origin.x + ux / 100 * size.width, y: origin.y + uy / 200 * size.height)
        }

        let state = RenderState(manifest: manifest, events: RecordedEvents(), voice: voice, character: character)
        XCTAssertEqual(Array(state.avatarMoodLooks.keys), [.joy], "差し替えを設定した気分だけ")
        XCTAssertEqual(state.avatar.mood(at: 2).dominant, .joy)
        XCTAssertNil(state.avatar.mood(at: 4.5).dominant)

        // キャラ素材は、自動で動かすときも、体の動きの感度が効く。3D モデルを自動で動かすときは、決まった大きさ
        XCTAssertTrue(manifest.avatar.usesMotionSetting)
        XCTAssertEqual(manifest.avatar.motionAmount, 1)
        var solid = manifest
        solid.avatar.kind = .vrm
        XCTAssertFalse(solid.avatar.usesMotionSetting)
        XCTAssertEqual(solid.avatar.motionAmount, AvatarSettings.automaticMotion)
        solid.avatar.motionMode = .camera
        XCTAssertEqual(solid.avatar.motionAmount, 1)
        XCTAssertEqual(AvatarSettings().motion, AvatarSettings.automaticMotion, "はじめの値では、前と同じ動き")
        // 絵を動かさない設定（カメラ映像から、感度 0）。喜びの字幕のあいだだけ、目が差し替わる
        var still = manifest
        still.avatar.motionMode = .camera
        still.avatar.motion = 0
        XCTAssertEqual(still.avatar.motionAmount, 0)
        let face = still
        let time = try XCTUnwrap((0..<60).map { 1.5 + Double($0) / 60 }.first { !state.avatar.isBlinking(at: $0) && !state.avatar.isBlinking(at: $0 + 3) })
        var c = at(frame(time, face), 50, 150)
        XCTAssertGreaterThan(c.b, 240, "喜びの目（青）")
        XCTAssertLessThan(c.r, 20)
        c = at(frame(time + 3, face), 50, 150)
        XCTAssertGreaterThan(c.r, 240, "ふだんの目（白）")
        // 絵の左上の角は、動きを付けると背景が見える。動かさない設定では、体のまま
        for t in stride(from: 1.0, to: 3.0, by: 0.11) {
            let a = at(frame(t, still), 1, 198)
            XCTAssertGreaterThan(a.r, 100, "t=\(t)")
        }
        // 速度を変えたクリップ（音を消している）では、気分も出さない
        var fast = still
        XCTAssertTrue(fast.splitTimeline(at: 0.5))
        fast.setTimelineRate(4, for: try XCTUnwrap(fast.timelineItem(at: time)).item.id)
        c = at(frame(time, fast), 50, 150)
        XCTAssertGreaterThan(c.r, 240, "音を消した区間は、ふだんの目")

        // 自動：話しているあいだは、ゆれて角が動く（どこかの時刻で、角に背景が見える）
        let corner = stride(from: 1.0, to: 3.0, by: 0.11).map { at(frame($0, manifest), 1, 198) }
        XCTAssertTrue(corner.contains { $0.r < 100 && $0.b > 150 }, "自動ではゆれる")

        // カメラ映像：映っている人が画面の右へ動いて傾くと、絵も右へ動く
        var camera = manifest
        camera.avatar.motionMode = .camera
        camera.avatar.motion = 0.6
        var pose = AvatarBodyPose()
        pose.torso = 1
        pose.shiftX = 0.5
        let track = AvatarBodyTrack(key: "test", poses: [AvatarBodyPose](repeating: pose, count: 6 * Int(AvatarBodyTrack.rate) + 1))
        XCTAssertNotNil(RenderState(manifest: camera, events: RecordedEvents(), body: track).avatarBody)
        XCTAssertNil(RenderState(manifest: manifest, events: RecordedEvents(), body: track).avatarBody, "自動のときは使わない")
        // 幅 123 の 3 割 × 0.5 = 18 ピクセル右へ。もとの右端の外（+10）に体が来る
        let moved = frame(0.5, camera, body: track)
        c = color(moved, canvas: canvas, x: origin.x + size.width + 10, y: 100)
        XCTAssertGreaterThan(c.r, 240, "右へ動いた")
        c = color(frame(0.5, camera), canvas: canvas, x: origin.x + size.width + 10, y: 100)
        XCTAssertLessThan(c.r, 20, "調べ終えるまでは、動かない（自動の動き）")
        // 左右反転していたら、逆へ動く
        camera.avatar.mirrored = true
        c = color(frame(0.5, camera, body: track), canvas: canvas, x: origin.x - 10, y: 100)
        XCTAssertGreaterThan(c.r, 240, "反転では左へ")
    }

    /// はじめの値は、種類ごとに決まっている。置く場所と大きさは、種類ごとに別々に覚える
    func testAvatarPlacementByKind() throws {
        var settings = AvatarSettings()
        // キャラ素材：右下、大きさ 40%、左右マージン -1%、上下マージン -5%
        XCTAssertEqual(settings.kind, .character)
        XCTAssertEqual(settings.placement, AvatarPlacement(anchor: .bottomRight, size: 0.40, marginX: -0.01, marginY: -0.05, mirrored: false))
        // 3D モデル：右下、大きさ 38%、左右マージン -3%、上下マージン -1%。
        // 表示範囲 34%、向きは左右 -23°・上下 +4°、ライトの明るさ 80%
        settings.kind = .vrm
        XCTAssertEqual(settings.placement, AvatarPlacement(anchor: .bottomRight, size: 0.38, marginX: -0.03, marginY: -0.01, mirrored: false))
        XCTAssertEqual(settings.size, 0.38)
        XCTAssertEqual(settings.marginX, -0.03)
        XCTAssertEqual(settings.marginY, -0.01)
        XCTAssertEqual(settings.zoom, 0.34)
        XCTAssertEqual((settings.yaw * 180 / .pi).rounded(), -23)
        XCTAssertEqual((settings.pitch * 180 / .pi).rounded(), 4)
        XCTAssertEqual(settings.light, 0.8)

        // 片方の種類で変えた値は、もう片方に移らない。種類を戻すと、変えた値が残っている
        settings.size = 0.6
        settings.anchor = .topLeft
        settings.mirrored = true
        settings.kind = .character
        XCTAssertEqual(settings.size, 0.40)
        XCTAssertEqual(settings.anchor, .bottomRight)
        XCTAssertFalse(settings.mirrored)
        settings.marginX = 0.1
        settings.kind = .vrm
        XCTAssertEqual(settings.size, 0.6)
        XCTAssertEqual(settings.anchor, .topLeft)
        XCTAssertTrue(settings.mirrored)
        XCTAssertEqual(settings.marginX, -0.03)
        XCTAssertEqual(settings.characterPlacement.marginX, 0.1)
        // 保存して読み直せる
        XCTAssertEqual(try JSONDecoder().decode(AvatarSettings.self, from: JSONEncoder().encode(settings)), settings)

        func decoded(_ json: String) throws -> AvatarSettings { try JSONDecoder().decode(AvatarSettings.self, from: Data(json.utf8)) }
        // いまの形式で、片方の種類の値しか無くても読める。無い項目は、その種類のはじめの値
        let half = try decoded(#"{"kind":"vrm","vrmPlacement":{"size":0.5,"marginY":1e300}}"#)
        XCTAssertEqual(half.size, 0.5)
        XCTAssertEqual(half.marginX, -0.03)
        XCTAssertEqual(half.marginY, 2, "極端な値は範囲に収める")
        XCTAssertEqual(half.characterPlacement, .initial(for: .character))
        XCTAssertEqual(half.zoom, 0.34)

        // 以前のプロジェクト（置く場所と大きさが 1 組）。そのころのはじめの値は、高さ 34%、左右 3%、上下 2%、腰から上、正面、ライト 100%
        let former = #""zoom":0.5,"yaw":0,"pitch":0,"light":1,"anchor":"bottomRight","size":0.34,"marginX":0.03,"marginY":0.02,"mirrored":false"#
        // アバターを出しているもの：見え方を変えない。選んでいない種類は、いまのはじめの値
        let shown = try decoded("{\"enabled\":true,\"kind\":\"vrm\",\(former)}")
        XCTAssertEqual(shown.vrmPlacement, .former)
        XCTAssertEqual(shown.zoom, 0.5)
        XCTAssertEqual(shown.yaw, 0)
        XCTAssertEqual(shown.pitch, 0)
        XCTAssertEqual(shown.light, 1)
        XCTAssertEqual(shown.characterPlacement, .initial(for: .character))
        // アバターを出していて、項目が無いもの：そのころのはじめの値として読む
        let sparse = try decoded(#"{"enabled":true,"kind":"character"}"#)
        XCTAssertEqual(sparse.characterPlacement, .former)
        XCTAssertEqual(sparse.light, 1)
        // アバターを出しておらず、値もそのころのはじめの値のまま：手を付けていないので、いまのはじめの値にする
        XCTAssertEqual(try decoded("{\"enabled\":false,\"kind\":\"character\",\(former)}"), AvatarSettings())
        XCTAssertEqual(try decoded("{}"), AvatarSettings())
        // アバターを出していなくても、値を変えてあれば、保存してある値をそのまま使う
        let adjusted = try decoded("{\"enabled\":false,\"kind\":\"character\",\(former.replacingOccurrences(of: "0.34", with: "0.5"))}")
        XCTAssertEqual(adjusted.characterPlacement, AvatarPlacement(anchor: .bottomRight, size: 0.5, marginX: 0.03, marginY: 0.02))
        XCTAssertEqual(adjusted.zoom, 0.5)
        XCTAssertEqual(adjusted.light, 1)
        XCTAssertEqual(adjusted.vrmPlacement, .initial(for: .vrm))
    }

    func testAvatarSettingsStorage() throws {
        // 既定では出さない
        XCTAssertFalse(ProjectManifest().avatar.enabled)

        // 保存して読み直せる
        var manifest = ProjectManifest()
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        manifest.avatar.stamp = 12
        manifest.avatar.anchor = .topLeft
        manifest.avatar.sensitivity = 0.8
        manifest.avatar.character = "テスト式キャラ"
        manifest.avatar.parts = ["body": "00", "eye": "01"]
        manifest.avatar.talkingBody = "03"
        manifest.avatar.motionMode = .camera
        manifest.avatar.moodParts = ["joy": ["eye": "02", "brow": "01"]]
        manifest.avatar.sample = "constraint-twist-sample"
        manifest.avatar.credit = "Sample by Someone"
        manifest.avatar.zoom = 0.85
        manifest.avatar.yaw = -0.7
        manifest.avatar.pitch = 0.25
        let data = try JSONEncoder().encode(manifest)
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: data).avatar, manifest.avatar)

        // アバターの設定が無い、以前のプロジェクトも読める
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let stored = try XCTUnwrap(object["avatar"] as? [String: Any])
        XCTAssertEqual(stored["zoom"] as? Double, 0.85)
        XCTAssertNil(stored["framing"], "以前の選び方は書き出さない")
        object["avatar"] = nil
        XCTAssertEqual(try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object)).avatar, AvatarSettings())
        func decoded(_ avatar: [String: Any]) throws -> AvatarSettings {
            object["avatar"] = avatar
            return try JSONDecoder().decode(ProjectManifest.self, from: JSONSerialization.data(withJSONObject: object)).avatar
        }
        // 項目が足りなくても、あるものは生かす。
        // 知らない種類（無くなった標準キャラクター・画像も）は、キャラ素材にする。素材を選ぶまで、何も出ない
        let partial = try decoded(["enabled": true, "kind": "hologram", "framing": "feet", "size": 0.5, "motionMode": "dance"])
        XCTAssertTrue(partial.enabled)
        XCTAssertEqual(partial.kind, .character)
        XCTAssertEqual(try decoded(["enabled": true, "kind": "builtin", "color": ["r": 1, "g": 0, "b": 0, "a": 1]]).kind, .character)
        let pictures = try decoded(["enabled": true, "kind": "images", "files": ["idle": "idle.png"]])
        XCTAssertEqual(pictures.kind, .character)
        XCTAssertNil(pictures.character)
        var old = ProjectManifest()
        old.avatar = pictures
        XCTAssertNil(RenderState(manifest: old, events: RecordedEvents()).avatarLook)
        XCTAssertEqual(partial.zoom, 0.5, "知らない範囲は、腰から上")
        XCTAssertEqual(partial.motionMode, .auto, "知らない動かし方は、自動")
        XCTAssertEqual(try decoded(["motionMode": "face"]).motionMode, .auto, "以前あった「顔のみ」は、自動")
        XCTAssertEqual(try decoded(["motionMode": "camera"]).motionMode, .camera)
        XCTAssertTrue(partial.moodParts.isEmpty)
        XCTAssertEqual(partial.size, 0.5)
        XCTAssertEqual(partial.motion, AvatarSettings().motion)
        // 以前の選び方（胸から上・腰から上・全身）は、寄り具合に読み替える。寄り具合があれば、そちらを使う
        XCTAssertEqual(try decoded(["kind": "vrm", "framing": "fullBody"]).zoom, 0)
        XCTAssertEqual(try decoded(["kind": "vrm", "framing": "upperBody"]).zoom, 0.5)
        XCTAssertEqual(try decoded(["kind": "vrm", "framing": "bust"]).zoom, 0.75)
        XCTAssertEqual(try decoded(["kind": "vrm", "framing": "fullBody", "zoom": 0.9]).zoom, 0.9)
        XCTAssertEqual(try decoded(["enabled": true, "kind": "vrm"]).zoom, 0.5)
        // 極端な値は範囲に収める（手で書き換えたファイルで、描画が壊れないように）
        let extreme = try decoded(["enabled": true, "size": 1e300, "marginX": -1e300, "motion": 50, "zoom": 7, "yaw": 100, "pitch": -100])
        XCTAssertEqual(extreme.size, 2)
        XCTAssertEqual(extreme.marginX, -2)
        XCTAssertEqual(extreme.motion, 1)
        XCTAssertEqual(extreme.zoom, 1)
        XCTAssertEqual(extreme.yaw, .pi)
        XCTAssertEqual(extreme.pitch, -AvatarSettings.pitchLimit)
        // 長さが壊れていても、止まらずに終わる
        XCTAssertTrue(AvatarTrack(levels: nil, duration: .infinity, sensitivity: 0.5).blinks.isEmpty)
        XCTAssertLessThan(AvatarTrack(levels: nil, duration: 1e300, sensitivity: 0.5).blinks.count, 60000)

        // 3D モデル：フォルダの中にあるファイルだけを使う。外を指す名前は捨てる
        let dir = try folder("storage.katsuben")
        try Data().write(to: dir.appendingPathComponent("screen.mov"))
        try FileManager.default.createDirectory(at: Project.avatarDirectory(in: dir), withIntermediateDirectories: true)
        manifest.avatar.model = Project.avatarModelFileName
        manifest.avatar.sample = nil
        manifest.avatar.zoom = 0
        try ProjectStore.saveManifest(manifest, to: dir)
        XCTAssertNil(try ProjectStore.load(dir).manifest.avatarModelURL(in: dir))
        try Data().write(to: Project.avatarDirectory(in: dir).appendingPathComponent(Project.avatarModelFileName))
        let loaded = try ProjectStore.load(dir).manifest
        XCTAssertEqual(loaded.avatar.zoom, 0)
        XCTAssertEqual(loaded.avatar.yaw, -0.7)
        XCTAssertEqual(loaded.avatarModelURL(in: dir)?.lastPathComponent, Project.avatarModelFileName)
        manifest.avatar.model = "../../secret.vrm"
        try ProjectStore.saveManifest(manifest, to: dir)
        XCTAssertNil(try ProjectStore.load(dir).manifest.avatar.model)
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
        let source = try folder("material/テスト式キャラ")
        try makeNicotalkCharacter(at: source)
        let character = try XCTUnwrap(AvatarCharacter.scan(directory: source))
        manifest.avatar.enabled = true
        manifest.avatar.kind = .character
        manifest.avatar.character = character.name
        manifest.avatar.parts = ["body": "00", "eye": "00", "mouth": "00"]
        manifest.avatar.size = 0.8
        // 絵を動かさない（カメラ映像から動かす設定で、感度を 0 に。カメラ映像は無い）
        manifest.avatar.motionMode = .camera
        manifest.avatar.motion = 0
        manifest.avatar.marginY = 0
        try ProjectStore.saveManifest(manifest, to: dir)
        try ProjectStore.saveEvents(RecordedEvents(), to: dir)
        let project = try ProjectStore.load(dir)
        XCTAssertNil(project.cameraURL)
        XCTAssertEqual(project.manifest.avatar.parts, manifest.avatar.parts)
        // 素材は、プロジェクトの中には入れない
        XCTAssertFalse(FileManager.default.fileExists(atPath: Project.avatarDirectory(in: dir).path))

        let out = dir.deletingLastPathComponent().appendingPathComponent("avatar-export.mp4")
        try await Exporter().export(project: project, to: out, character: character) { _ in }

        let asset = AVURLAsset(url: out)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let canvas = CGSize(width: 640, height: 360)
        // 高さ 360 × 0.8 = 288、幅 144。右下の角から 11 の位置
        let size = CGSize(width: 144, height: 288)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: size, unit: 360, canvas: canvas)
        func mouth(at time: Double) async throws -> (r: Int, g: Int, b: Int) {
            let cg = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            XCTAssertEqual(cg.width, 640)
            return color(CIImage(cgImage: cg), canvas: canvas, x: origin.x + 0.5 * size.width, y: origin.y + 0.35 * size.height)
        }
        // まばたきの時刻と重ならない位置で比べる（口の位置は、まばたきに関係しない）
        let quiet = try await mouth(at: 0.8)
        XCTAssertGreaterThan(quiet.r, 190, "黙っているあいだは口を閉じている（黄）")
        let talking = try await mouth(at: 2.3)
        XCTAssertLessThan(talking.r, 90, "音が鳴っているあいだは口が開いている（緑）")
        XCTAssertGreaterThan(talking.g, 170)
        print("EXPORTED: \(out.path)")
    }

    /// 3D モデルの絵を描くものの代わり。注文を覚えて、少し遅れてメインスレッドから緑の絵を返す
    private final class FakeModel: AvatarModelSource, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [AvatarModelRequest] = []
        var requests: [AvatarModelRequest] {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }

        func render(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void) {
            lock.lock()
            stored.append(request)
            lock.unlock()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.002) {
                // 口の開きを、青の濃さに入れて返す
                let color = CIColor(red: 0, green: 1, blue: CGFloat(request.mouth))
                completion(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: request.width + request.side * 2, height: request.height + request.top)))
            }
        }
    }

    /// 手もとの動きのモード：保存して開き直しても残り、書き出しの全フレームに、手もとの姿勢が入る
    func testExportWithHandActivity() async throws {
        let dir = try folder("export-hands.katsuben")
        try await makeScreen(url: dir.appendingPathComponent("screen.mov"), width: 640, height: 360, seconds: 3, fps: 30)
        try writeWAV(to: dir.appendingPathComponent("mic.wav"), silence: 1.5, tone: 1.5)

        var manifest = ProjectManifest()
        manifest.name = "hands"
        manifest.media.width = 640
        manifest.media.height = 360
        manifest.media.duration = 3
        manifest.media.fps = 30
        manifest.media.micFile = "mic.wav"
        manifest.canvas.padding = 0
        manifest.export.fps = 30
        manifest.export.resolution = .source
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        manifest.avatar.activity = .keyboard
        try ProjectStore.saveManifest(manifest, to: dir)
        // 1 秒の所で、F（左の人差し指）を打った記録
        try ProjectStore.saveEvents(RecordedEvents(keys: [KeyEvent(t: 1, key: "F", modifiers: [], special: false)]), to: dir)
        let project = try ProjectStore.load(dir)
        XCTAssertEqual(project.manifest.avatar.activity, .keyboard)
        XCTAssertEqual(project.manifest.avatar, manifest.avatar)

        func bend(_ pose: AvatarMotionPose?, _ bone: AvatarMotionBone) -> Float {
            2 * acos(min(abs(pose?.rotation(bone).real ?? 1), 1)) * 180 / .pi
        }
        let fake = FakeModel()
        let out = dir.deletingLastPathComponent().appendingPathComponent("avatar-hands-export.mp4")
        try await Exporter().export(project: project, to: out, model: fake) { _ in }
        let requests = fake.requests
        XCTAssertGreaterThanOrEqual(requests.count, 85)
        XCTAssertTrue(requests.allSatisfy { $0.hands?.prop.activity == .keyboard }, "全フレームに、手もとの姿勢が入る")
        // 記録の時刻に、その指で打つ。ほかの時刻は、手を置いて待つ
        let struck = try XCTUnwrap(requests.min { abs($0.time - 1) < abs($1.time - 1) })
        let waiting = try XCTUnwrap(requests.min { abs($0.time - 2.2) < abs($1.time - 2.2) })
        XCTAssertGreaterThan(bend(struck.hands?.pose, .leftIndexProximal), bend(waiting.hands?.pose, .leftIndexProximal) + 12)
        // 体のアニメーションは、腕を使わないものだけ（待機と、話しているあいだのうなずき・かしげ・手もとを見る）
        XCTAssertTrue(requests.allSatisfy { $0.gesture != nil })
        XCTAssertTrue(requests.allSatisfy { request in
            // 体のアニメーションの腕は、下ろしたまま（腕と手は、手もとの姿勢で別に付ける）
            (request.gesture?.worldRotation(.leftUpperArm).act(SIMD3(1, 0, 0)).y ?? 0) < -0.9
                && (request.gesture?.worldRotation(.rightUpperArm).act(SIMD3(-1, 0, 0)).y ?? 0) < -0.9
        })

        // ゲームコントローラーに変えて、カメラ映像から動かす設定にしても、手もとの姿勢は入る（カメラ映像は無い）
        manifest.avatar.activity = .controller
        manifest.avatar.motionMode = .camera
        try ProjectStore.saveManifest(manifest, to: dir)
        let changed = try ProjectStore.load(dir)
        XCTAssertEqual(changed.manifest.avatar.activity, .controller)
        let other = FakeModel()
        try await Exporter().export(project: changed, to: out, model: other) { _ in }
        XCTAssertGreaterThanOrEqual(other.requests.count, 85)
        XCTAssertTrue(other.requests.allSatisfy { $0.hands?.prop.activity == .controller && $0.mode == .camera })
        XCTAssertGreaterThan(Set(other.requests.compactMap { $0.hands?.prop.rotation.vector.x }).count, 40, "時間で動く")

        // 標準に戻すと、入らない
        manifest.avatar.activity = .standard
        try ProjectStore.saveManifest(manifest, to: dir)
        let plain = FakeModel()
        try await Exporter().export(project: try ProjectStore.load(dir), to: out, model: plain) { _ in }
        XCTAssertTrue(plain.requests.allSatisfy { $0.hands == nil })
        try? FileManager.default.removeItem(at: out)
    }

    /// 3D モデルのアバター：合成は、絵が届くのを待ってから仕上げる（書き出しまで通す）
    func testExportWithModelSource() async throws {
        let dir = try folder("export-model.katsuben")
        try await makeScreen(url: dir.appendingPathComponent("screen.mov"), width: 640, height: 360, seconds: 3, fps: 30)
        try writeWAV(to: dir.appendingPathComponent("mic.wav"), silence: 1.5, tone: 1.5)

        var manifest = ProjectManifest()
        manifest.name = "model"
        manifest.media.width = 640
        manifest.media.height = 360
        manifest.media.duration = 3
        manifest.media.fps = 30
        manifest.media.micFile = "mic.wav"
        manifest.canvas.padding = 0
        manifest.export.fps = 30
        manifest.export.resolution = .source
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        manifest.avatar.zoom = 0
        manifest.avatar.yaw = 0.4
        manifest.avatar.pitch = -0.2
        manifest.avatar.size = 0.8
        manifest.avatar.marginY = 0
        try ProjectStore.saveManifest(manifest, to: dir)
        try ProjectStore.saveEvents(RecordedEvents(), to: dir)
        let project = try ProjectStore.load(dir)

        // 描くものが無ければ、注文は作らない
        XCTAssertNil(FrameRenderer.avatarModelRequest(time: 1, state: RenderState(manifest: manifest, events: RecordedEvents()), canvas: CGSize(width: 640, height: 360)))

        let fake = FakeModel()
        let out = dir.deletingLastPathComponent().appendingPathComponent("avatar-model-export.mp4")
        // 体のアニメーション（腕を上げたままの 4 秒）を 1 本渡す
        var raised = AvatarMotionPose()
        raised.rotations[AvatarMotionBone.leftUpperArm.index] = simd_quatf(angle: 1, axis: SIMD3(0, 0, 1))
        let clip = AvatarMotionClip(name: "Talking", poses: [AvatarMotionPose](repeating: raised, count: 121))
        try await Exporter().export(project: project, to: out, model: fake, motions: [clip]) { _ in }

        // 全フレームぶんの注文が、決まった大きさで届く
        let requests = fake.requests
        XCTAssertGreaterThanOrEqual(requests.count, 85)
        XCTAssertTrue(requests.allSatisfy { $0.height == 288 && $0.width == 158 && $0.zoom == 0 && $0.yaw == 0.4 && $0.pitch == -0.2 })
        XCTAssertTrue(requests.filter { $0.time < 1.2 }.allSatisfy { $0.mouth == 0 }, "黙っているあいだは口を閉じる")
        XCTAssertTrue(requests.contains { $0.time > 2 && $0.mouth > 0.5 }, "音が鳴っているあいだは口を開く")
        XCTAssertTrue(requests.contains { $0.blink > 0.3 }, "まばたきをする")
        // 体のアニメーションは、話しているあいだだけ付く
        XCTAssertTrue(requests.filter { $0.time < 1.0 }.allSatisfy { $0.gesture == nil }, "黙っているあいだは付けない")
        let gestured = requests.filter { $0.time > 2.4 && $0.time < 2.9 }
        XCTAssertFalse(gestured.isEmpty)
        XCTAssertTrue(gestured.allSatisfy { ($0.gesture?.weight ?? 0) > 0.9 && $0.gesture?.rotation(.leftUpperArm) == raised.rotation(.leftUpperArm) }, "話しているあいだは付ける")

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let canvas = CGSize(width: 640, height: 360)
        let size = CGSize(width: 158, height: 288)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: size, unit: 360, canvas: canvas)
        func center(at time: Double) async throws -> (r: Int, g: Int, b: Int) {
            let cg = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            return color(CIImage(cgImage: cg), canvas: canvas, x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        }
        let quiet = try await center(at: 0.8)
        XCTAssertGreaterThan(quiet.g, 200, "届いた絵が、書き出した動画に入る")
        XCTAssertLessThan(quiet.b, 60)
        let talking = try await center(at: 2.3)
        XCTAssertGreaterThan(talking.g, 200)
        XCTAssertGreaterThan(talking.b, 110, "その時刻の絵が、その時刻のフレームに入る")
    }

    /// 実物の 3D モデル（VRM）で、書き出しまで通す。KATSUBEN_TEST_VRM（ファイルの場所）を入れたときだけ動く
    func testExportWithRealModel() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["KATSUBEN_TEST_VRM"] else { throw XCTSkip("KATSUBEN_TEST_VRM が無い") }
        let dir = try folder("export-vrm.katsuben")
        try await makeScreen(url: dir.appendingPathComponent("screen.mov"), width: 1280, height: 720, seconds: 3, fps: 30)
        try writeWAV(to: dir.appendingPathComponent("mic.wav"), silence: 1.5, tone: 1.5)
        try FileManager.default.createDirectory(at: Project.avatarDirectory(in: dir), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: Project.avatarDirectory(in: dir).appendingPathComponent(Project.avatarModelFileName))

        var manifest = ProjectManifest()
        manifest.name = "vrm"
        manifest.media.width = 1280
        manifest.media.height = 720
        manifest.media.duration = 3
        manifest.media.fps = 30
        manifest.media.micFile = "mic.wav"
        manifest.canvas.padding = 0
        manifest.export.fps = 30
        manifest.export.resolution = .source
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        manifest.avatar.model = Project.avatarModelFileName
        manifest.avatar.size = 0.6
        try ProjectStore.saveManifest(manifest, to: dir)
        try ProjectStore.saveEvents(RecordedEvents(), to: dir)
        let project = try ProjectStore.load(dir)
        XCTAssertNotNil(project.manifest.avatarModelURL(in: dir))

        let out = dir.deletingLastPathComponent().appendingPathComponent("avatar-vrm-export.mp4")
        let start = Date()
        try await Exporter().export(project: project, to: out) { _ in }
        print("EXPORT SECONDS", Date().timeIntervalSince(start))

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: out))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let canvas = CGSize(width: 1280, height: 720)
        let size = try XCTUnwrap(FrameRenderer.avatarModelSize(settings: manifest.avatar, canvas: canvas))
        let box = CGSize(width: size.width, height: size.height)
        let origin = FrameRenderer.avatarOrigin(settings: manifest.avatar, size: box, unit: 720, canvas: canvas)
        for (name, time) in [("quiet", 0.8), ("talking", 2.3)] {
            let cg = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            let image = CIImage(cgImage: cg)
            // 画面の地（makeScreen の色）と違う色が、アバターの場所に出ている
            let corner = color(image, canvas: canvas, x: 40, y: 40)
            let body = color(image, canvas: canvas, x: origin.x + box.width / 2, y: origin.y + box.height * 0.45)
            XCTAssertGreaterThan(abs(body.r - corner.r) + abs(body.g - corner.g) + abs(body.b - corner.b), 40, "3D モデルが映る")
            if let outPath = env["KATSUBEN_TEST_OUT"] {
                try writePNG(image, size: canvas, to: URL(fileURLWithPath: outPath).appendingPathComponent("avatar-vrm-\(name).png"))
            }
        }
    }

    /// モデル置き場：読み込んだ VRM は置き場にコピーされ、元のファイルを消しても一覧に残る
    func testModelLibrary() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent("katsuben-models-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("library", isDirectory: true)
        try files.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: base) }
        let source = base.appendingPathComponent("わたしのモデル.vrm")
        try Data([1, 2, 3, 4]).write(to: source)

        XCTAssertEqual(AvatarModelLibrary.names(in: root), [])
        XCTAssertEqual(try AvatarModelLibrary.importFile(source, into: root), "わたしのモデル")
        try files.removeItem(at: source)
        XCTAssertEqual(AvatarModelLibrary.names(in: root), ["わたしのモデル"])
        let stored = try XCTUnwrap(AvatarModelLibrary.url(named: "わたしのモデル", in: root))
        XCTAssertEqual(try Data(contentsOf: stored), Data([1, 2, 3, 4]))
        // 同じ名前のものは、置き換える。置き場の中のファイルを選び直しても、そのまま
        try Data([9, 9]).write(to: source)
        try AvatarModelLibrary.importFile(source, into: root)
        XCTAssertEqual(try Data(contentsOf: stored), Data([9, 9]))
        XCTAssertEqual(try AvatarModelLibrary.importFile(stored, into: root), "わたしのモデル")
        XCTAssertEqual(AvatarModelLibrary.names(in: root).count, 1)

        // VRM でないもの、空のもの、リンクは受け付けない
        let text = base.appendingPathComponent("memo.txt")
        try Data([1]).write(to: text)
        XCTAssertThrowsError(try AvatarModelLibrary.importFile(text, into: root))
        let empty = base.appendingPathComponent("empty.vrm")
        try Data().write(to: empty)
        XCTAssertThrowsError(try AvatarModelLibrary.importFile(empty, into: root))
        let link = base.appendingPathComponent("link.vrm")
        try files.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try AvatarModelLibrary.importFile(link, into: root))
        try files.createSymbolicLink(at: root.appendingPathComponent("outside.vrm"), withDestinationURL: source)
        XCTAssertEqual(AvatarModelLibrary.names(in: root), ["わたしのモデル"])
        XCTAssertNil(AvatarModelLibrary.url(named: "outside", in: root))
        XCTAssertNil(AvatarModelLibrary.url(named: "../わたしのモデル", in: root))
    }
}

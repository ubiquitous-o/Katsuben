import AVFoundation
import CoreImage
import simd
@testable import KatsubenKit
import XCTest

/// アバターの動かし方（声の抑揚・強調・言葉の気分、カメラ映像の姿勢）
final class AvatarMotionTests: XCTestCase {
    // MARK: 声の高さ

    func testPitchFinder() {
        func tone(_ hz: Double, noise: Float = 0) -> [Float] {
            var seed: UInt32 = 7
            return (0..<PitchFinder.span).map { n in
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let random = Float(seed >> 8) / Float(1 << 24) - 0.5
                // 声に近い波形（倍音を含む）
                let t = Double(n) / 24_000
                return Float(0.4 * sin(t * hz * 2 * .pi) + 0.2 * sin(t * hz * 4 * .pi) + 0.1 * sin(t * hz * 6 * .pi)) + noise * random
            }
        }
        for hz in [90.0, 120, 180, 240, 330] {
            XCTAssertEqual(Double(PitchFinder.pitch(of: tone(hz), sampleRate: 24_000)), hz, accuracy: hz * 0.03, "\(hz) Hz")
        }
        XCTAssertEqual(Double(PitchFinder.pitch(of: tone(150, noise: 0.1), sampleRate: 24_000)), 150, accuracy: 5)
        // 雑音だけ、無音、短すぎる波形では、高さなし
        XCTAssertEqual(PitchFinder.pitch(of: tone(0, noise: 1).map { $0 }, sampleRate: 24_000), 0)
        XCTAssertEqual(PitchFinder.pitch(of: [Float](repeating: 0, count: PitchFinder.span), sampleRate: 24_000), 0)
        XCTAssertEqual(PitchFinder.pitch(of: [0.1, 0.2], sampleRate: 24_000), 0)
    }

    // MARK: 抑揚・強調

    private func voice(seconds: Double, level: (Double) -> Float, pitch: (Double) -> Float) -> VoiceLevels {
        let count = Int(seconds * VoiceLevels.rate)
        let times = (0..<count).map { Double($0) / VoiceLevels.rate }
        return VoiceLevels(values: times.map(level), pitch: times.map(pitch))
    }

    func testIntonationAndEmphasis() {
        // 1〜5 秒に話す。はじめは低い声（150 Hz）、まんなかはふだんの声（180 Hz）、終わりは高い声（220 Hz）。2 秒と 3.5 秒で強く言う
        let levels = voice(seconds: 6, level: { t in
            guard (1.0...5.0).contains(t) else { return 0.001 }
            return abs(t - 2) < 0.08 || abs(t - 3.5) < 0.08 ? 0.5 : 0.06
        }, pitch: { t in
            guard (1.0...5.0).contains(t) else { return 0 }
            return t < 2.3 ? 150 : t < 3.7 ? 180 : 220
        })
        let track = AvatarTrack(levels: levels, duration: 6, sensitivity: 0.5)

        XCTAssertLessThan(track.intonation(at: 2.0), -0.5, "低い声")
        XCTAssertEqual(track.intonation(at: 3.4), 0, accuracy: 0.1, "ふだんの声")
        XCTAssertGreaterThan(track.intonation(at: 4.5), 0.5, "高い声")
        XCTAssertEqual(track.intonation(at: 0.5), 0, accuracy: 0.01, "黙っているあいだ")
        XCTAssertEqual(track.intonation(at: 5.9), 0, accuracy: 0.25, "黙ると戻る")
        XCTAssertEqual(track.intonation(at: -1), 0)
        XCTAssertEqual(track.intonation(at: 100), 0)

        XCTAssertEqual(track.beats.count, 2, "\(track.beats)")
        XCTAssertEqual(track.beats[0], 2, accuracy: 0.12)
        XCTAssertEqual(track.beats[1], 3.5, accuracy: 0.12)
        XCTAssertGreaterThan(track.emphasis(at: track.beats[0]), 0.6)
        XCTAssertEqual(track.emphasis(at: 1.5), 0, accuracy: 0.01)
        XCTAssertEqual(track.emphasis(at: 2.8), 0, accuracy: 0.01, "すぐ戻る")
        // 強調の回数は、左右の手をかわるがわる使うのに使う
        XCTAssertEqual(track.cue(at: 1.5).beat, 0)
        XCTAssertEqual(track.cue(at: 2.5).beat, 1)
        XCTAssertEqual(track.cue(at: 4).beat, 2)

        // 声の高さを調べていない記録でも動く（抑揚なし）
        let plain = AvatarTrack(levels: VoiceLevels(values: levels.values), duration: 6, sensitivity: 0.5)
        XCTAssertEqual(plain.intonation(at: 4.5), 0)
        XCTAssertEqual(plain.beats.count, 2)
        XCTAssertEqual(AvatarTrack.still.cue(at: 1), .none)
    }

    // MARK: 言葉の気分

    func testMoodFromWords() {
        XCTAssertEqual(AvatarMood.estimate(text: ""), .neutral)
        XCTAssertEqual(AvatarMood.estimate(text: "次に、設定画面を開きます。"), .neutral)
        XCTAssertEqual(AvatarMood.estimate(text: "やった、できました！").dominant, .joy)
        XCTAssertEqual(AvatarMood.estimate(text: "This is awesome").dominant, .joy)
        XCTAssertEqual(AvatarMood.estimate(text: "それはひどい。最悪だ").dominant, .anger)
        XCTAssertEqual(AvatarMood.estimate(text: "残念ですが、失敗しました").dominant, .sorrow)
        XCTAssertEqual(AvatarMood.estimate(text: "えっ、まさか！？").dominant, .surprise)
        XCTAssertEqual(AvatarMood.estimate(text: "これは何でしょうか").question, 0.7)
        XCTAssertEqual(AvatarMood.estimate(text: "Is this right?").question, 1)
        XCTAssertNil(AvatarMood.estimate(text: "Is this right?").dominant)
        // 語は無くても「！」で少し元気になる（表情を変えるほどではない）
        let lively = AvatarMood.estimate(text: "始めます！")
        XCTAssertGreaterThan(lively.joy, 0.2)
        XCTAssertNil(lively.dominant)
        XCTAssertGreaterThan(AvatarMood(joy: 1).energy, 0)
        XCTAssertLessThan(AvatarMood(sorrow: 1).energy, 0)

        let captions = [
            CaptionSegment(start: 1, end: 2, text: "やった、最高です！"),
            CaptionSegment(start: 2, end: 3, text: "次に進みます。"),
            CaptionSegment(start: 4, end: 6, text: "これで合っていますか？"),
            CaptionSegment(start: .nan, end: 2, text: "嬉しい"),
        ]
        let track = AvatarTrack(levels: nil, duration: 8, sensitivity: 0.5, captions: captions)
        XCTAssertEqual(track.mood(at: 0.5), .neutral)
        XCTAssertGreaterThan(track.mood(at: 1.5).joy, 0.8)
        XCTAssertEqual(track.mood(at: 1.5).dominant, .joy)
        // 字幕が終わると、ゆっくり消える
        XCTAssertEqual(track.mood(at: 2.25).joy, track.mood(at: 1.5).joy / 2, accuracy: 0.05)
        XCTAssertEqual(track.mood(at: 2.6).joy, 0)
        // 問いかけは、文の終わりに向けて強くなる
        XCTAssertEqual(track.mood(at: 4.2).question, 0)
        XCTAssertEqual(track.mood(at: 5.8).question, 1, accuracy: 0.01)
        XCTAssertEqual(track.mood(at: 7).question, 0)
        XCTAssertEqual(track.mood(at: -5), .neutral)
        XCTAssertEqual(track.mood(at: .infinity), .neutral)
    }

    // MARK: カメラ映像の姿勢

    /// カメラに向かって座っている人の関節。lean は肩の傾き、turn は顔の横向き（鼻の横ずれ）、raise は画面右側の腕の上げ具合
    private func person(lean: Float = 0, turn: Float = 0, nod: Float = 0, shift: Float = 0, arm: SIMD2<Float>? = nil, wrist: SIMD2<Float>? = nil) -> CameraMotionAnalyzer.Frame {
        let center = SIMD2<Float>(0.9 + shift, 0.45)
        let half: Float = 0.15
        let across = SIMD2<Float>(cos(lean), sin(lean))
        // Vision は、体の左側を「左」と呼ぶ。カメラに向かっている人の左肩は、画面の右側に映る
        let leftShoulder = center + across * half
        let rightShoulder = center - across * half
        let eyes = center + SIMD2<Float>(0, 0.25)
        var frame = CameraMotionAnalyzer.Frame()
        frame.nose = eyes + SIMD2<Float>(turn, -0.03 - nod)
        frame.left = .init(eye: eyes + SIMD2<Float>(0.03, 0), shoulder: leftShoulder)
        frame.right = .init(eye: eyes - SIMD2<Float>(0.03, 0), shoulder: rightShoulder)
        if let arm {
            frame.left.elbow = leftShoulder + arm
            if let wrist { frame.left.wrist = leftShoulder + arm + wrist }
        }
        return frame
    }

    func testPosesFromJoints() {
        // 0〜2 秒はまっすぐ、2〜4 秒は体を傾けて顔を横へ向け、うつむく。4〜6 秒は画面右側の腕を横へ上げる。6〜7 秒は人がいない
        let rate = Int(AvatarBodyTrack.rate)
        var frames: [CameraMotionAnalyzer.Frame?] = []
        frames += (0..<2 * rate).map { _ in person() }
        frames += (0..<2 * rate).map { _ in person(lean: 0.2, turn: 0.02, nod: 0.02, shift: 0.1) }
        frames += (0..<2 * rate).map { _ in person(arm: SIMD2(0.26, 0.02), wrist: SIMD2(0.02, 0.22)) }
        frames += (0..<rate).map { _ in nil }
        frames += (0..<2 * rate).map { _ in person() }
        let poses = CameraMotionAnalyzer.poses(from: frames)
        XCTAssertEqual(poses.count, frames.count)

        let still = poses[rate]
        XCTAssertEqual(still.torso, 1, accuracy: 0.01)
        XCTAssertEqual(still.head, 1, accuracy: 0.01)
        XCTAssertEqual(still.lean, 0, accuracy: 0.01)
        XCTAssertEqual(still.headYaw, 0, accuracy: 0.01)
        XCTAssertEqual(still.screenRight.weight, 0, "腕は映っていない")

        let moved = poses[3 * rate]
        XCTAssertEqual(moved.lean, 0.2, accuracy: 0.02, "画面の右側の肩が上がる")
        XCTAssertGreaterThan(moved.headYaw, 0.4, "画面の右を向く")
        XCTAssertGreaterThan(moved.headPitch, 0.3, "うつむく")
        XCTAssertEqual(moved.shiftX, 0.1 / 0.3, accuracy: 0.03, "肩幅を 1 とした横の動き")
        // 顔の傾きは、体の傾きからの差（顔は傾けていない）
        XCTAssertEqual(moved.headRoll, -0.2, accuracy: 0.03)

        let raised = poses[5 * rate]
        XCTAssertEqual(raised.screenRight.weight, 1, accuracy: 0.01)
        XCTAssertEqual(raised.screenRight.lowerWeight, 1, accuracy: 0.01)
        XCTAssertEqual(raised.screenLeft.weight, 0)
        XCTAssertGreaterThan(raised.screenRight.upper.x, 0.9, "腕は画面の右へ")
        XCTAssertGreaterThan(raised.screenRight.lower.y, 0.8, "ひじから先は上へ")
        XCTAssertEqual(simd_length(raised.screenRight.upper), 1, accuracy: 0.001)

        // 人がいないあいだは、確かさが下がる
        XCTAssertLessThan(poses[6 * rate + rate / 2].torso, 0.5)
        XCTAssertEqual(poses[8 * rate].torso, 1, accuracy: 0.05)

        // Vision の左右の呼び方が逆でも（後ろ向きなど）、画面のどちら側かで決める
        var swapped = frames
        for i in swapped.indices {
            guard let f = swapped[i] else { continue }
            swapped[i] = CameraMotionAnalyzer.Frame(nose: f.nose, left: f.right, right: f.left)
        }
        XCTAssertEqual(CameraMotionAnalyzer.poses(from: swapped)[5 * rate].screenRight.weight, 1, accuracy: 0.01)

        // 空や、誰も映っていない映像でも落ちない
        XCTAssertTrue(CameraMotionAnalyzer.poses(from: []).isEmpty)
        XCTAssertEqual(CameraMotionAnalyzer.poses(from: [nil, nil, nil]), [.none, .none, .none])
    }

    /// 顔の形（口・目・眉）から、口の開き・目の閉じ具合・笑顔・眉の高さへ
    func testFaceFromLandmarks() {
        let rate = Int(AvatarBodyTrack.rate)
        func person(mouth: Float = 0.03, eye: Float = 0.3, width: Float = 0.8, brow: Float? = 0.3) -> CameraMotionAnalyzer.Frame {
            var frame = self.person()
            frame.face = .init(mouth: mouth, eye: eye, width: width, brow: brow)
            return frame
        }
        // 0〜4 秒は口を閉じている。4〜6 秒は口を開ける。6〜8 秒は目を閉じる。8〜10 秒は笑って眉を上げる。
        // 10〜11 秒は顔の細かい所が読み取れない。11〜13 秒は口を閉じている
        var frames: [CameraMotionAnalyzer.Frame?] = []
        frames += (0..<4 * rate).map { _ in person() }
        frames += (0..<2 * rate).map { _ in person(mouth: 0.4) }
        frames += (0..<2 * rate).map { _ in person(eye: 0.08) }
        frames += (0..<2 * rate).map { _ in person(width: 1.0, brow: 0.4) }
        frames += (0..<rate).map { _ in self.person() }
        frames += (0..<2 * rate).map { _ in person() }
        let poses = CameraMotionAnalyzer.poses(from: frames)

        let quiet = poses[2 * rate]
        XCTAssertEqual(quiet.face, 1, accuracy: 0.01)
        XCTAssertEqual(quiet.mouth, 0, accuracy: 0.01)
        XCTAssertEqual(quiet.eyes, 0, accuracy: 0.01)
        XCTAssertEqual(quiet.smile, 0, accuracy: 0.01)
        XCTAssertEqual(quiet.brow, 0, accuracy: 0.02)
        XCTAssertGreaterThan(poses[5 * rate].mouth, 0.9, "口を開ける")
        XCTAssertEqual(poses[5 * rate].eyes, 0, accuracy: 0.01)
        XCTAssertGreaterThan(poses[7 * rate].eyes, 0.9, "目を閉じる")
        XCTAssertEqual(poses[7 * rate].mouth, 0, accuracy: 0.01)
        XCTAssertGreaterThan(poses[9 * rate].smile, 0.8, "笑う")
        XCTAssertGreaterThan(poses[9 * rate].brow, 0.8, "眉を上げる")
        // 読み取れないあいだは、確かさが下がる（体は映ったまま）
        XCTAssertLessThan(poses[10 * rate + rate / 2].face, 0.5)
        XCTAssertEqual(poses[10 * rate + rate / 2].torso, 1, accuracy: 0.01)
        XCTAssertEqual(poses[12 * rate].face, 1, accuracy: 0.05)
        // 顔が 1 回も読み取れなければ、使わない
        XCTAssertEqual(CameraMotionAnalyzer.poses(from: (0..<rate).map { _ in self.person() })[rate / 2].face, 0)

        // 体が見つからず、顔だけ読み取れた映像でも使う
        var only = CameraMotionAnalyzer.Frame()
        only.face = .init(mouth: 0.5, eye: 0.3, width: 0.8)
        let alone = CameraMotionAnalyzer.poses(from: (0..<2 * rate).map { $0 < rate ? person() : only })
        XCTAssertEqual(alone[rate + rate / 2].face, 1, accuracy: 0.05)
        XCTAssertGreaterThan(alone[rate + rate / 2].mouth, 0.9)

        // 口の感度は、映像の口の開きにも掛かる（50% で、そのまま）
        var manifest = ProjectManifest()
        manifest.media.duration = 13
        manifest.avatar.enabled = true
        manifest.avatar.motionMode = .camera
        var half = AvatarBodyPose()
        half.face = 1
        half.mouth = 0.4
        let track = AvatarBodyTrack(key: "test", poses: [AvatarBodyPose](repeating: half, count: 13 * rate + 1))
        func mouth(_ sensitivity: Double) -> Float? {
            manifest.avatar.sensitivity = sensitivity
            return FrameRenderer.avatarBodyPose(time: 1, state: RenderState(manifest: manifest, events: RecordedEvents(), body: track))?.mouth
        }
        XCTAssertEqual(try XCTUnwrap(mouth(0.5)), 0.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(mouth(1)), 0.8, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(mouth(0)), 0.2, accuracy: 0.001)
        manifest.avatar.motionMode = .auto
        XCTAssertNil(mouth(0.5), "自動のときは、映像の顔を使わない")
    }

    func testBodyTrackStorage() throws {
        var a = AvatarBodyPose()
        a.torso = 1
        a.lean = 0.1
        a.face = 1
        a.mouth = 0.5
        a.eyes = 0.25
        a.smile = 0.75
        a.brow = -0.5
        a.screenRight = .init(upper: SIMD3(1, 0, 0), lower: SIMD3(0, 1, 0), weight: 1, lowerWeight: 1)
        var b = a
        b.lean = 0.3
        b.screenRight.upper = SIMD3(0, 1, 0)
        let track = AvatarBodyTrack(key: "camera.mov|1|0|2", poses: [a, b])
        XCTAssertEqual(track.count, 2)
        XCTAssertEqual(track.pose(at: 0), a)
        XCTAssertEqual(track.pose(at: 1 / AvatarBodyTrack.rate), b)
        // あいだは、なめらかにつなぐ。向きは長さ 1 のまま
        let mid = track.pose(at: 0.5 / AvatarBodyTrack.rate)
        XCTAssertEqual(mid.lean, 0.2, accuracy: 0.001)
        XCTAssertEqual(simd_length(mid.screenRight.upper), 1, accuracy: 0.001)
        XCTAssertEqual(mid.screenRight.upper.x, mid.screenRight.upper.y, accuracy: 0.001)
        // 範囲の外や、おかしな時刻でも落ちない
        XCTAssertEqual(track.pose(at: -3), a)
        XCTAssertEqual(track.pose(at: 99), b)
        XCTAssertEqual(track.pose(at: .nan), .none)
        XCTAssertEqual(AvatarBodyTrack(key: "", poses: []).pose(at: 1), .none)

        let data = try PropertyListEncoder().encode(track)
        XCTAssertEqual(try PropertyListDecoder().decode(AvatarBodyTrack.self, from: data), track)

        // カメラ映像が無いプロジェクトでは、調べない
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-body-\(UUID().uuidString).katsuben", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var manifest = ProjectManifest()
        manifest.media.duration = 2
        let project = Project(url: dir, manifest: manifest, events: RecordedEvents())
        XCTAssertNil(AvatarBodyTrack.key(for: project))
        XCTAssertNil(AvatarBodyTrack.cached(project: project))
    }

    /// 実物のカメラ映像（または人が写った絵）から読み取る。KATSUBEN_TEST_CAMERA（動画か画像の場所）を入れたときだけ動く
    func testRealCamera() async throws {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_CAMERA"] else { throw XCTSkip("KATSUBEN_TEST_CAMERA が無い") }
        let url = URL(fileURLWithPath: path)
        if ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) {
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            print("FRAME", CameraMotionAnalyzer.detect(in: image) as Any)
            return
        }
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        let start = Date()
        let read = await CameraMotionAnalyzer.read(cameraURL: url, offset: 0, duration: duration)
        let frames = try XCTUnwrap(read)
        print("READ", frames.count, "frames,", frames.compactMap { $0 }.count, "with a person, in", Date().timeIntervalSince(start), "s for", duration, "s")
        let poses = CameraMotionAnalyzer.poses(from: frames)
        for i in stride(from: 0, to: poses.count, by: max(poses.count / 12, 1)) {
            let p = poses[i]
            print(String(format: "t=%.1f head=%.2f yaw=%.2f pitch=%.2f roll=%.2f lean=%.2f x=%.2f armR=%.2f armL=%.2f", Double(i) / AvatarBodyTrack.rate, p.head, p.headYaw, p.headPitch, p.headRoll, p.lean, p.shiftX, p.screenRight.weight, p.screenLeft.weight))
        }
    }

    /// 実物の声から、高さと強調を読み取る。KATSUBEN_TEST_VOICE（音声ファイルの場所）を入れたときだけ動く
    func testRealVoice() async throws {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_VOICE"] else { throw XCTSkip("KATSUBEN_TEST_VOICE が無い") }
        let measured = try await VoiceLevels.measureVoice(url: URL(fileURLWithPath: path))
        XCTAssertEqual(measured.levels.count, measured.pitch.count)
        let voiced = measured.pitch.filter { $0 > 0 }.sorted()
        print("VOICE frames", measured.levels.count, "voiced", voiced.count, "median Hz", voiced.isEmpty ? 0 : voiced[voiced.count / 2], "range", voiced.first ?? 0, voiced.last ?? 0)
        print("QUANTILES", [0.1, 0.25, 0.5, 0.75, 0.9].map { voiced.isEmpty ? 0 : Int(voiced[Int(Double(voiced.count - 1) * $0)]) })
        XCTAssertGreaterThan(voiced.count, measured.levels.count / 10, "声の高さが測れた所がある")
        let seconds = Double(measured.levels.count) / VoiceLevels.rate
        let track = AvatarTrack(levels: VoiceLevels(values: measured.levels, pitch: measured.pitch), duration: seconds, sensitivity: 0.5)
        print("BEATS", track.beats.map { String(format: "%.2f", $0) }.joined(separator: " "))
        print("INTONATION", stride(from: 0.0, to: seconds, by: 0.25).map { String(format: "%+.1f", track.intonation(at: $0)) }.joined(separator: " "))
        XCTAssertFalse(track.beats.isEmpty)
    }
}

import XCTest
import simd
@testable import KatsubenKit

/// 体のアニメーション（FBX）の読み込み。アニメーションのファイルは再配布できないので、リポジトリには入れない。
/// KATSUBEN_TEST_FBX に、Mixamo のアニメーション（FBX）の入ったフォルダを指定したときだけ動く
final class AvatarMotionClipTests: XCTestCase {
    private func folder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_FBX"], !path.isEmpty else {
            throw XCTSkip("KATSUBEN_TEST_FBX が無い")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    func testBoneNames() {
        XCTAssertEqual(AvatarMotionBone.hips.mixamoName, "Hips")
        XCTAssertEqual(AvatarMotionBone.upperChest.mixamoName, "Spine2")
        XCTAssertEqual(AvatarMotionBone.leftUpperArm.mixamoName, "LeftArm")
        XCTAssertEqual(AvatarMotionBone.rightLowerArm.mixamoName, "RightForeArm")
        XCTAssertEqual(AvatarMotionBone.leftUpperLeg.mixamoName, "LeftUpLeg")
        XCTAssertEqual(AvatarMotionBone.rightLowerLeg.mixamoName, "RightLeg")
        XCTAssertEqual(AvatarMotionBone.leftToes.mixamoName, "LeftToeBase")
        XCTAssertEqual(AvatarMotionBone.leftThumbMetacarpal.mixamoName, "LeftHandThumb1")
        XCTAssertEqual(AvatarMotionBone.leftThumbDistal.mixamoName, "LeftHandThumb3")
        XCTAssertEqual(AvatarMotionBone.rightIndexProximal.mixamoName, "RightHandIndex1")
        XCTAssertEqual(AvatarMotionBone.rightMiddleIntermediate.mixamoName, "RightHandMiddle2")
        XCTAssertEqual(AvatarMotionBone.leftLittleDistal.mixamoName, "LeftHandPinky3")
        // 親は、必ず自分より前に並ぶ
        for bone in AvatarMotionBone.allCases {
            if let parent = bone.parent { XCTAssertLessThan(parent.index, bone.index, "\(bone)") }
        }
    }

    func testCategories() {
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Talking (2)"), .talk)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Waving"), .greeting)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Standing Greeting"), .greeting)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Agreeing"), .agree)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Thoughtful Head Nod"), .think)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Happy Hand Gesture"), .happy)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Hands Forward Gesture"), .present)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Crazy Gesture"), .surprise)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Dismissing Gesture"), .dismiss)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "なにか"), .talk)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Standing Idle"), .idle)
        XCTAssertEqual(AvatarMotionClip.Category.guess(name: "Idle Talking"), .talk)
    }

    /// 予定表：話しているあいだにだけ付け、字幕の言葉に合うものを使い、いつも同じ結果になる
    func testPlan() throws {
        func clip(_ name: String, seconds: Double) -> AvatarMotionClip {
            AvatarMotionClip(name: name, poses: [AvatarMotionPose](repeating: AvatarMotionPose(), count: Int(seconds * AvatarMotionClip.rate) + 1))
        }
        let clips = [clip("Talking", seconds: 3), clip("Talking (1)", seconds: 2.5), clip("Talking (2)", seconds: 4), clip("Waving", seconds: 4.5), clip("Crazy Gesture", seconds: 3)]
        // 1〜2.2 秒、8〜20 秒、30〜31 秒に話す
        let count = Int(40 * VoiceLevels.rate)
        let values = (0..<count).map { i -> Float in
            let t = Double(i) / VoiceLevels.rate
            return (1.0...2.2).contains(t) || (8.0...20.0).contains(t) || (30.0...31.0).contains(t) ? 0.2 : 0.001
        }
        let captions = [
            CaptionSegment(start: 1, end: 2.2, text: "こんにちは。"),
            CaptionSegment(start: 8, end: 12, text: "今日は設定の説明をします。"),
            CaptionSegment(start: 12, end: 14, text: "えっ、まさか！？"),
            CaptionSegment(start: 14, end: 20, text: "続けます。"),
            CaptionSegment(start: 30, end: 31, text: "こんにちは、また会いましたね。"),
        ]
        let track = AvatarTrack(levels: VoiceLevels(values: values), duration: 40, sensitivity: 0.5, captions: captions)
        let plan = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: track, captions: captions, duration: 40))
        print("PLAN", plan.schedule.map { "\($0.name)@\(String(format: "%.2f", $0.start))" })

        // 話していないあいだは、付けない
        XCTAssertNil(plan.pose(at: 0.2))
        XCTAssertNil(plan.pose(at: 25))
        XCTAssertNil(plan.pose(at: 39))
        // あいさつの言葉では、手を振る。話し終わっても、動きの終わりまで続ける
        XCTAssertEqual(plan.clipName(at: 1.5), "Waving")
        XCTAssertEqual(plan.clipName(at: 4), "Waving")
        XCTAssertGreaterThan(try XCTUnwrap(plan.pose(at: 1.5)).weight, 0.9)
        // ふつうの言葉では、話しているあいだの身ぶり。続けて同じものは使わない
        XCTAssertTrue(try XCTUnwrap(plan.clipName(at: 9)).hasPrefix("Talking"))
        let talks = plan.schedule.filter { $0.start >= 7 && $0.start < 20 }.map(\.name)
        XCTAssertGreaterThanOrEqual(talks.count, 3)
        XCTAssertTrue(zip(talks, talks.dropFirst()).allSatisfy { $0 != $1 }, "\(talks)")
        // 驚きの言葉が始まる所で、驚きの動きに切り替える
        XCTAssertEqual(plan.clipName(at: 13), "Crazy Gesture")
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 13)).weight, 1, accuracy: 0.001)
        // 同じ場面の動きは、間をあければまた使う
        XCTAssertEqual(plan.clipName(at: 30.5), "Waving")
        // 話し始めと話し終わりは、なめらかに出入りする
        let entering = try XCTUnwrap(plan.pose(at: 8.1)).weight
        XCTAssertGreaterThan(entering, 0)
        XCTAssertLessThan(entering, 1)
        // いつも同じ予定表になる
        let again = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: track, captions: captions, duration: 40))
        XCTAssertEqual(again.schedule.map(\.name), plan.schedule.map(\.name))
        XCTAssertEqual(again.schedule.map(\.start), plan.schedule.map(\.start))
        // 声が無ければ、予定表は無い
        XCTAssertNil(AvatarMotionPlan(clips: clips, track: .still, captions: captions, duration: 40))
        XCTAssertNil(AvatarMotionPlan(clips: [], track: track, captions: captions, duration: 40))

        // 言葉から場面を決める
        XCTAssertEqual(AvatarMotionPlan.category(text: "こんにちは"), .greeting)
        XCTAssertEqual(AvatarMotionPlan.category(text: "はい、そうです"), .agree)
        XCTAssertEqual(AvatarMotionPlan.category(text: "えっ、まさか！？"), .surprise)
        XCTAssertEqual(AvatarMotionPlan.category(text: "やった、最高です！"), .happy)
        XCTAssertEqual(AvatarMotionPlan.category(text: "これはどうでしょうか"), .think)
        XCTAssertEqual(AvatarMotionPlan.category(text: "こちらをご覧ください"), .present)
        XCTAssertEqual(AvatarMotionPlan.category(text: "いいえ、違います"), .dismiss)
        XCTAssertNil(AvatarMotionPlan.category(text: "設定を開きます"))
    }

    /// アプリに入っているアニメーション：待機と、どの場面のものもある。姿勢の数値はまともで、
    /// 待機は切れ目なく繰り返せ、ほかの動きは立ち姿から始まって立ち姿に戻る
    func testBuiltin() throws {
        let clips = AvatarMotionLibrary.builtin
        XCTAssertEqual(Set(clips.map(\.category)), Set(AvatarMotionClip.Category.allCases))
        XCTAssertEqual(Set(clips.map(\.name)).count, clips.count)
        let idle = try XCTUnwrap(clips.first { $0.category == .idle })
        func close(_ a: AvatarMotionPose, _ b: AvatarMotionPose, _ message: String) {
            for (x, y) in zip(a.rotations, b.rotations) { XCTAssertGreaterThan(abs(simd_dot(x, y)), 0.9999, message) }
            XCTAssertLessThan(simd_length(a.hips - b.hips), 0.001, message)
        }
        for clip in clips {
            XCTAssertGreaterThanOrEqual(clip.duration, 1.5, clip.name)
            for step in 0...20 {
                let pose = clip.pose(at: clip.duration * Double(step) / 20)
                for q in pose.rotations {
                    XCTAssertTrue(q.vector.x.isFinite && q.vector.y.isFinite && q.vector.z.isFinite && q.vector.w.isFinite, clip.name)
                    XCTAssertEqual(simd_length(q.vector), 1, accuracy: 0.001, clip.name)
                }
                XCTAssertLessThan(simd_length(pose.hips), 0.2, clip.name)
                // ひざは、前へだけ曲がる
                XCTAssertGreaterThan(pose.worldRotation(.leftLowerLeg).act(SIMD3(0, -1, 0)).y, -1.001, clip.name)
                XCTAssertLessThan(pose.worldRotation(.leftUpperLeg).act(SIMD3(0, -1, 0)).y, -0.8, clip.name)
            }
            close(clip.pose(at: 0), idle.pose(at: 0), "\(clip.name)：立ち姿から始まる")
            if clip.category != .idle {
                close(clip.pose(at: clip.duration), idle.pose(at: clip.duration), "\(clip.name)：立ち姿に戻る")
            }
        }
        // 待機は、はじめと終わりが同じ姿勢。腕は下がっていて、少しだけ動く
        close(idle.pose(at: 0), idle.pose(at: idle.duration), "待機は切れ目なく繰り返せる")
        XCTAssertLessThan(idle.pose(at: 1).worldRotation(.leftUpperArm).act(SIMD3(1, 0, 0)).y, -0.9)
        XCTAssertLessThan(abs(simd_dot(idle.pose(at: 0).rotation(.leftUpperArm), idle.pose(at: 0.75).rotation(.leftUpperArm))), 0.9999999)

        func named(_ name: String) throws -> AvatarMotionClip { try XCTUnwrap(clips.first { $0.name == name }) }
        // 手を振る：右の前腕が上を向き、手のひらが前を向く
        let wave = try named("Wave").pose(at: 1.1)
        XCTAssertGreaterThan(wave.worldRotation(.rightLowerArm).act(SIMD3(-1, 0, 0)).y, 0.7)
        XCTAssertGreaterThan(wave.worldRotation(.rightHand).act(SIMD3(0, -1, 0)).z, 0.5)
        XCTAssertLessThan(wave.worldRotation(.leftLowerArm).act(SIMD3(1, 0, 0)).y, -0.8)
        // おじぎ：上半身が前へ倒れる
        XCTAssertGreaterThan(try named("Bow").pose(at: 1).worldRotation(.upperChest).act(SIMD3(0, 1, 0)).z, 0.3)
        // うなずく：頭が前へ倒れる
        XCTAssertGreaterThan(try named("Nod").pose(at: 0.3).worldRotation(.head).act(SIMD3(0, 1, 0)).z, 0.15)
        // 示す：両手が前へ出て、手のひらが上を向く
        let present = try named("Present").pose(at: 1.25)
        XCTAssertGreaterThan(present.worldRotation(.leftLowerArm).act(SIMD3(1, 0, 0)).z, 0.8)
        XCTAssertGreaterThan(present.worldRotation(.leftHand).act(SIMD3(0, -1, 0)).y, 0.5)
        XCTAssertGreaterThan(present.worldRotation(.rightHand).act(SIMD3(0, -1, 0)).y, 0.5)
    }

    /// 待機：話していないあいだは待機の動きを繰り返し、話し始めと話し終わりは、待機からなめらかに移る。
    /// 読み込んだアニメーションがある場面では、読み込んだものを使う
    func testIdle() throws {
        let builtin = AvatarMotionLibrary.builtin
        let count = Int(40 * VoiceLevels.rate)
        let values = (0..<count).map { i -> Float in (8.0...20.0).contains(Double(i) / VoiceLevels.rate) ? 0.2 : 0.001 }
        let captions = [CaptionSegment(start: 8, end: 12, text: "こんにちは。"), CaptionSegment(start: 12, end: 20, text: "設定を開きます。")]
        let track = AvatarTrack(levels: VoiceLevels(values: values), duration: 40, sensitivity: 0.5, captions: captions)
        let plan = try XCTUnwrap(AvatarMotionPlan(clips: builtin, track: track, captions: captions, duration: 40))
        let idle = try XCTUnwrap(builtin.first { $0.category == .idle })

        // 話していないあいだは、待機。繰り返して使う
        XCTAssertNil(plan.clipName(at: 2))
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 2)), idle.pose(at: 2))
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 2)).weight, 1)
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 31)), idle.pose(at: 31 - 5 * idle.duration))
        XCTAssertEqual(plan.idlePose(at: 2), plan.idlePose(at: 2 + idle.duration))
        // 話しているあいだは、会話やあいさつの動き。待機の動きは使わない
        let names = Set(plan.schedule.map(\.name))
        XCTAssertFalse(names.contains(idle.name))
        XCTAssertTrue(["Wave", "Bow"].contains(try XCTUnwrap(plan.clipName(at: 9))))
        XCTAssertTrue(plan.schedule.contains { $0.name.hasPrefix("Talk") })
        // 話し始めは、待機の姿勢から少しずつ移る（重さはいつも 1）
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 7.85)).weight, 1)
        // 声が無くても、待機は付く
        let silent = try XCTUnwrap(AvatarMotionPlan(clips: builtin, track: .still, captions: [], duration: 40))
        XCTAssertTrue(silent.schedule.isEmpty)
        XCTAssertEqual(try XCTUnwrap(silent.pose(at: 3)), idle.pose(at: 3))

        // 読み込んだものがある場面は、読み込んだものだけを使う。無い場面は、アプリに入っているもの
        let imported = [AvatarMotionClip(name: "Waving", poses: [AvatarMotionPose](repeating: AvatarMotionPose(), count: 60))]
        let merged = AvatarMotionLibrary.merged(imported: imported)
        XCTAssertEqual(merged.filter { $0.category == .greeting }.map(\.name), ["Waving"])
        XCTAssertEqual(Set(merged.map(\.category)), Set(AvatarMotionClip.Category.allCases))
        XCTAssertEqual(AvatarMotionLibrary.merged(imported: []), builtin)
    }

    func testBrokenFiles() {
        XCTAssertNil(FBXAnimation.clip(data: Data(), name: "x"))
        XCTAssertNil(FBXAnimation.clip(data: Data("Kaydara FBX Binary  \0\u{1a}\0".utf8) + Data(repeating: 0xff, count: 200), name: "x"))
        XCTAssertNil(FBXAnimation.clip(data: Data(repeating: 7, count: 4096), name: "x"))
    }

    func testReadClips() throws {
        let root = try folder()
        let clips = AvatarMotionLibrary.clips(in: root)
        XCTAssertFalse(clips.isEmpty)
        for clip in clips {
            let left = (0..<clip.frames).map { clip.pose(at: Double($0) / AvatarMotionClip.rate).worldRotation(.leftUpperArm).act(SIMD3<Float>(1, 0, 0)) }
            let right = (0..<clip.frames).map { clip.pose(at: Double($0) / AvatarMotionClip.rate).worldRotation(.rightUpperArm).act(SIMD3<Float>(-1, 0, 0)) }
            let leftHand = (0..<clip.frames).map { clip.pose(at: Double($0) / AvatarMotionClip.rate).worldRotation(.leftLowerArm).act(SIMD3<Float>(1, 0, 0)).y }
            let rightHand = (0..<clip.frames).map { clip.pose(at: Double($0) / AvatarMotionClip.rate).worldRotation(.rightLowerArm).act(SIMD3<Float>(-1, 0, 0)).y }
            let hipsY = (0..<clip.frames).map { clip.pose(at: Double($0) / AvatarMotionClip.rate).hips.y }
            let head = clip.pose(at: 0).worldRotation(.head).act(SIMD3<Float>(0, 1, 0))
            print(String(format: "%@ [%@] %.2fs frames=%d  upperArm.y L %.2f…%.2f R %.2f…%.2f  lowerArm.y L max %.2f R max %.2f  hips.y %.3f…%.3f  head up (%.2f %.2f %.2f)",
                         clip.name, clip.category.rawValue, clip.duration, clip.frames,
                         left.map(\.y).min()!, left.map(\.y).max()!, right.map(\.y).min()!, right.map(\.y).max()!,
                         leftHand.max()!, rightHand.max()!, hipsY.min()!, hipsY.max()!, head.x, head.y, head.z))
            XCTAssertGreaterThan(clip.duration, 0.5)
            // 頭は、ほぼ上を向いたまま
            XCTAssertGreaterThan(head.y, 0.8, clip.name)
            // 腰の高さは、立った姿勢から大きくは動かない
            XCTAssertGreaterThan(hipsY.min()!, -0.3, clip.name)
            XCTAssertLessThan(hipsY.max()!, 0.3, clip.name)
        }
        if let talking = clips.first(where: { $0.name == "Talking" }) {
            XCTAssertEqual(talking.frames, 156)
            XCTAssertEqual(talking.duration, 5.17, accuracy: 0.02)
            // 話しているあいだ、上腕は下がっている
            let pose = talking.pose(at: 1)
            XCTAssertLessThan(pose.worldRotation(.leftUpperArm).act(SIMD3<Float>(1, 0, 0)).y, -0.3)
            XCTAssertLessThan(pose.worldRotation(.rightUpperArm).act(SIMD3<Float>(-1, 0, 0)).y, -0.3)
        }
        if let waving = clips.first(where: { $0.name == "Waving" }) {
            // 手を振るとき、どちらかの前腕が上を向く
            let up = (0..<waving.frames).map { i -> Float in
                let pose = waving.pose(at: Double(i) / AvatarMotionClip.rate)
                return max(pose.worldRotation(.leftLowerArm).act(SIMD3<Float>(1, 0, 0)).y, pose.worldRotation(.rightLowerArm).act(SIMD3<Float>(-1, 0, 0)).y)
            }
            XCTAssertGreaterThan(up.max()!, 0.6)
        }
    }

    func testImport() throws {
        let root = try folder()
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-animations-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: target) }
        let count = try AvatarMotionLibrary.importFiles([root], into: target)
        XCTAssertEqual(count, AvatarMotionLibrary.files(in: root).count)
        XCTAssertEqual(AvatarMotionLibrary.clips(in: target).count, count)
        // アニメーションでないファイルは、読み込まない
        let junk = target.appendingPathComponent("junk.fbx")
        try Data(repeating: 1, count: 100).write(to: junk)
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-animations-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: other) }
        XCTAssertThrowsError(try AvatarMotionLibrary.importFiles([junk], into: other))
    }
}

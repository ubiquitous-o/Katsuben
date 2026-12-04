import XCTest
import simd
@testable import KatsubenKit

/// 体のアニメーション（アプリに入っているもの）と、その割り当て
final class AvatarMotionClipTests: XCTestCase {
    func testBones() {
        // 親は、必ず自分より前に並ぶ
        for bone in AvatarMotionBone.allCases {
            if let parent = bone.parent { XCTAssertLessThan(parent.index, bone.index, "\(bone)") }
        }
    }

    /// 予定表：話しているあいだに会話のアニメーションを順不同で付け、動画の最後にあいさつを 1 本付ける。いつも同じ結果になる
    func testPlan() throws {
        func clip(_ name: String, _ category: AvatarMotionClip.Category = .talk, seconds: Double) -> AvatarMotionClip {
            AvatarMotionClip(name: name, category: category, poses: [AvatarMotionPose](repeating: AvatarMotionPose(), count: Int(seconds * AvatarMotionClip.rate) + 1))
        }
        let clips = [clip("Talking", seconds: 3), clip("Talking (1)", seconds: 2.5), clip("Crazy Gesture", seconds: 3), clip("Agreeing", seconds: 2), clip("Waving", .greeting, seconds: 4.5)]
        // 1〜2.2 秒、8〜20 秒、30〜31 秒に話す
        let count = Int(40 * VoiceLevels.rate)
        func track(_ ranges: [ClosedRange<Double>]) -> AvatarTrack {
            let values = (0..<count).map { i -> Float in
                let t = Double(i) / VoiceLevels.rate
                return ranges.contains { $0.contains(t) } ? 0.2 : 0.001
            }
            return AvatarTrack(levels: VoiceLevels(values: values), duration: 40, sensitivity: 0.5, captions: [])
        }
        let voice = track([1.0...2.2, 8.0...20.0, 30.0...31.0])
        let plan = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: voice, duration: 40))
        print("PLAN", plan.schedule.map { "\($0.name)@\(String(format: "%.2f", $0.start))" })

        // 話していないあいだは、付けない（待機のアニメーションが無いので、何も無い）
        XCTAssertNil(plan.pose(at: 0.2))
        XCTAssertNil(plan.pose(at: 25))
        // 話しているあいだは、会話のアニメーション。あいさつは使わない。続けて同じものは使わない
        let talks = plan.schedule.filter { $0.start < 34 }.map(\.name)
        XCTAssertFalse(talks.contains("Waving"))
        XCTAssertNotEqual(plan.clipName(at: 1.5), "Waving")
        XCTAssertNotNil(plan.clipName(at: 1.5))
        XCTAssertGreaterThan(try XCTUnwrap(plan.pose(at: 1.5)).weight, 0.9)
        XCTAssertGreaterThanOrEqual(talks.count, 6)
        XCTAssertTrue(zip(talks, talks.dropFirst()).allSatisfy { $0 != $1 }, "\(talks)")
        // 順不同。決まった順の繰り返しにはならない（長く話すと、並びが周期 4 で繰り返さない）
        let long = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: track([0.5...11.0, 12.5...23.0, 24.5...34.0]), duration: 40)).schedule.map(\.name).filter { $0 != "Waving" }
        XCTAssertGreaterThanOrEqual(long.count, 12)
        XCTAssertEqual(Set(long), ["Talking", "Talking (1)", "Crazy Gesture", "Agreeing"])
        XCTAssertTrue(zip(long, long.dropFirst()).allSatisfy { $0 != $1 }, "\(long)")
        XCTAssertFalse(zip(long, long.dropFirst(4)).allSatisfy { $0 == $1 }, "\(long)")
        // 話し始めと話し終わりは、なめらかに出入りする
        let entering = try XCTUnwrap(plan.pose(at: 8.1)).weight
        XCTAssertGreaterThan(entering, 0)
        XCTAssertLessThan(entering, 1)

        // 動画の最後に、あいさつを 1 本。動画の終わりの少し前に終わる
        XCTAssertEqual(plan.schedule.filter { $0.name == "Waving" }.count, 1)
        let closing = try XCTUnwrap(plan.schedule.last)
        XCTAssertEqual(closing.name, "Waving")
        XCTAssertEqual(closing.start, 40 - 4.5 - AvatarMotionPlan.tail, accuracy: 1e-9)
        XCTAssertEqual(plan.clipName(at: 37), "Waving")
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 37)).weight, 1, accuracy: 0.001)
        XCTAssertNil(plan.clipName(at: 34))

        // 動画の終わりを早めると（トリムなど）、あいさつもそこへ移る。その後の会話のアニメーションは付けない
        let trimmed = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: voice, duration: 40, end: 19))
        XCTAssertEqual(try XCTUnwrap(trimmed.schedule.last).name, "Waving")
        XCTAssertEqual(try XCTUnwrap(trimmed.schedule.last).start, 19 - 4.5 - AvatarMotionPlan.tail, accuracy: 1e-9)
        XCTAssertFalse(trimmed.schedule.dropLast().contains { $0.start >= 14.3 })
        // 話している途中で始まるあいさつは、会話のアニメーションからそのままつなぐ（待機へ戻らない）
        XCTAssertEqual(try XCTUnwrap(trimmed.pose(at: 14.2)).weight, 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(trimmed.pose(at: 14.4)).weight, 1, accuracy: 0.001)
        XCTAssertEqual(trimmed.clipName(at: 16), "Waving")
        // 短すぎる動画には、あいさつを付けない
        let short = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: voice, duration: 40, end: 3))
        XCTAssertFalse(short.schedule.contains { $0.name == "Waving" })

        // いつも同じ予定表になる
        let again = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: voice, duration: 40))
        XCTAssertEqual(again.schedule.map(\.name), plan.schedule.map(\.name))
        XCTAssertEqual(again.schedule.map(\.start), plan.schedule.map(\.start))
        // 声が無くても、最後のあいさつは付く。あいさつも待機も無ければ、予定表は無い
        let silent = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: .still, duration: 40))
        XCTAssertEqual(silent.schedule.map(\.name), ["Waving"])
        XCTAssertNil(AvatarMotionPlan(clips: Array(clips.dropLast()), track: .still, duration: 40))
        XCTAssertNil(AvatarMotionPlan(clips: [], track: voice, duration: 40))
    }

    /// アプリに入っているアニメーション：待機・会話・最後のあいさつのものがある。姿勢の数値はまともで、
    /// 待機は切れ目なく繰り返せ、ほかの動きは立ち姿から始まって立ち姿に戻る
    func testBuiltin() throws {
        let clips = AvatarMotionLibrary.builtin
        XCTAssertEqual(Set(clips.map(\.category)), Set(AvatarMotionClip.Category.allCases))
        XCTAssertEqual(clips.map(\.name), ["Idle", "Wave", "Bow", "Nod", "Show", "Talk"])
        XCTAssertEqual(clips.filter { $0.category == .greeting }.map(\.name), ["Wave", "Bow"])
        XCTAssertEqual(clips.filter { $0.category == .talk }.map(\.name), ["Nod", "Show", "Talk"])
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
        // 示す：体の左の手を横へ出して、手のひらを上に向け、そちらを見る。右の腕は下げたまま
        let show = try named("Show").pose(at: 1.2)
        XCTAssertGreaterThan(show.worldRotation(.leftLowerArm).act(SIMD3(1, 0, 0)).x, 0.6)
        XCTAssertGreaterThan(show.worldRotation(.leftHand).act(SIMD3(0, -1, 0)).y, 0.5)
        XCTAssertLessThan(show.worldRotation(.rightLowerArm).act(SIMD3(-1, 0, 0)).y, -0.8)
        XCTAssertGreaterThan(show.worldRotation(.head).act(SIMD3(0, 0, 1)).x, 0.1)

        // 左右を入れ替えたもの：示す動きだけ、体の右の手を上げて、右を見る。ほかの動きは同じ
        let flipped = AvatarMotionLibrary.builtinFlipped
        XCTAssertEqual(flipped.map(\.name), clips.map(\.name))
        for (a, b) in zip(clips, flipped) where a.name != "Show" { XCTAssertEqual(a, b, a.name) }
        let other = try XCTUnwrap(flipped.first { $0.name == "Show" }).pose(at: 1.2)
        XCTAssertLessThan(other.worldRotation(.rightLowerArm).act(SIMD3(-1, 0, 0)).x, -0.6)
        XCTAssertGreaterThan(other.worldRotation(.rightHand).act(SIMD3(0, -1, 0)).y, 0.5)
        XCTAssertLessThan(other.worldRotation(.leftLowerArm).act(SIMD3(1, 0, 0)).y, -0.8)
        XCTAssertLessThan(other.worldRotation(.head).act(SIMD3(0, 0, 1)).x, -0.1)
        close(try XCTUnwrap(flipped.first { $0.name == "Show" }).pose(at: 0), idle.pose(at: 0), "入れ替えても、立ち姿から始まる")

        // どちらの手で示すか：画面の内側を示す。アバターが画面の右側にいれば、向かって左の手（体の右の手）
        var settings = AvatarSettings()
        settings.anchor = .bottomRight
        XCTAssertTrue(settings.pointsWithRightHand)
        settings.mirrored = true
        XCTAssertFalse(settings.pointsWithRightHand)
        settings.anchor = .bottomLeft
        XCTAssertTrue(settings.pointsWithRightHand)
        settings.mirrored = false
        XCTAssertFalse(settings.pointsWithRightHand)
        XCTAssertEqual(AvatarMotionLibrary.clips(flipped: true), flipped)
        XCTAssertEqual(AvatarMotionLibrary.clips(), clips)
    }

    /// 待機：話していないあいだは待機の動きを繰り返し、話し始めと話し終わりは、待機からなめらかに移る
    func testIdle() throws {
        let builtin = AvatarMotionLibrary.builtin
        let count = Int(40 * VoiceLevels.rate)
        let values = (0..<count).map { i -> Float in (8.0...20.0).contains(Double(i) / VoiceLevels.rate) ? 0.2 : 0.001 }
        let track = AvatarTrack(levels: VoiceLevels(values: values), duration: 40, sensitivity: 0.5, captions: [])
        let plan = try XCTUnwrap(AvatarMotionPlan(clips: builtin, track: track, duration: 40))
        let idle = try XCTUnwrap(builtin.first { $0.category == .idle })

        // 話していないあいだは、待機。繰り返して使う
        XCTAssertNil(plan.clipName(at: 2))
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 2)), idle.pose(at: 2))
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 2)).weight, 1)
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 31)), idle.pose(at: 31 - 5 * idle.duration))
        XCTAssertEqual(plan.idlePose(at: 2), plan.idlePose(at: 2 + idle.duration))
        // 話しているあいだは、会話の動き（うなずく・示す・会話）。待機とあいさつは使わない
        let talks = Set(plan.schedule.filter { $0.start < 21 }.map(\.name))
        XCTAssertTrue(talks.isSubset(of: ["Nod", "Show", "Talk"]), "\(talks)")
        XCTAssertGreaterThanOrEqual(talks.count, 3)
        XCTAssertTrue(["Nod", "Show", "Talk"].contains(try XCTUnwrap(plan.clipName(at: 9))))
        // 動画の最後に、手を振るかおじぎのどちらか 1 本
        let closing = plan.schedule.filter { $0.start >= 21 }
        XCTAssertEqual(closing.count, 1)
        XCTAssertTrue(["Wave", "Bow"].contains(try XCTUnwrap(closing.first).name))
        XCTAssertEqual(plan.clipName(at: 38.5), closing.first?.name)
        // 話し始めは、待機の姿勢から少しずつ移る（重さはいつも 1）
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 7.85)).weight, 1)
        // 声が無くても、待機と最後のあいさつは付く
        let silent = try XCTUnwrap(AvatarMotionPlan(clips: builtin, track: .still, duration: 40))
        XCTAssertEqual(silent.schedule.count, 1)
        XCTAssertEqual(try XCTUnwrap(silent.pose(at: 3)), idle.pose(at: 3))
    }
}

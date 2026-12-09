import CoreImage
import simd
@testable import KatsubenKit
import XCTest

/// 手もとの動き（3D モデルが、キーボードを打つ・ゲームコントローラーを操作する）
final class AvatarHandMotionTests: XCTestCase {
    private let arms = AvatarArmGeometry.standard

    /// 姿勢から、手首の位置を求める（両肩のまんなかから。x: 体の左、y: 上、z: 前）
    private func wrist(_ pose: AvatarMotionPose, left: Bool, arms: AvatarArmGeometry) -> SIMD3<Float> {
        let out = SIMD3<Float>(left ? 1 : -1, 0, 0)
        let upper = pose.worldRotation(left ? .leftUpperArm : .rightUpperArm).act(out)
        let lower = pose.worldRotation(left ? .leftLowerArm : .rightLowerArm).act(out)
        return out * arms.shoulder + upper * arms.upper + lower * arms.lower
    }

    /// 手のひらの向き
    private func palm(_ pose: AvatarMotionPose, left: Bool) -> SIMD3<Float> {
        pose.worldRotation(left ? .leftHand : .rightHand).act(SIMD3(0, -1, 0))
    }

    /// 骨の曲げ具合（度）
    private func bend(_ pose: AvatarMotionPose, _ bone: AvatarMotionBone) -> Float {
        let q = pose.rotation(bone)
        return 2 * acos(min(abs(q.real), 1)) * 180 / .pi
    }

    private func assertValid(_ hands: AvatarHandsPose, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        for q in hands.pose.rotations + [hands.bareLeftHand, hands.bareRightHand, hands.prop.rotation] {
            XCTAssertTrue(q.vector.x.isFinite && q.vector.y.isFinite && q.vector.z.isFinite && q.vector.w.isFinite, message, file: file, line: line)
            XCTAssertEqual(simd_length(q.vector), 1, accuracy: 0.001, message, file: file, line: line)
        }
        let p = hands.prop.position
        XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.z.isFinite && hands.prop.scale.isFinite && hands.prop.scale > 0, message, file: file, line: line)
    }

    // MARK: 設定

    /// 設定の読み書き：無ければ標準、知らない値や壊れた値でも標準。以前のプロジェクトは、いままでと同じ
    func testSettings() throws {
        XCTAssertEqual(AvatarSettings().activity, .standard)
        XCTAssertEqual(AvatarActivity.allCases, [.standard, .keyboard, .controller])
        XCTAssertEqual(Set(AvatarActivity.allCases.map(\.label)).count, 3)

        func decode(_ json: String) throws -> AvatarSettings { try JSONDecoder().decode(AvatarSettings.self, from: Data(json.utf8)) }
        // 保存して開き直しても残る
        for activity in AvatarActivity.allCases {
            var settings = AvatarSettings()
            settings.kind = .vrm
            settings.activity = activity
            let stored = try JSONDecoder().decode(AvatarSettings.self, from: JSONEncoder().encode(settings))
            XCTAssertEqual(stored, settings)
            XCTAssertEqual(stored.activity, activity)
        }
        // 項目が無い（以前のプロジェクト）
        XCTAssertEqual(try decode("{}").activity, .standard)
        let former = try decode(#"{"enabled":true,"kind":"vrm","zoom":0.5,"anchor":"bottomRight","size":0.34,"marginX":0.03,"marginY":0.02,"motionMode":"auto"}"#)
        XCTAssertEqual(former.activity, .standard)
        XCTAssertEqual(former.handActivity, .standard)
        XCTAssertEqual(former.zoom, 0.5)
        // 知らない値、文字列でない値。ほかの項目は、そのまま読める
        for value in [#""dancing""#, "3", "null", "[]", #"{"a":1}"#, "true"] {
            let settings = try decode(#"{"enabled":true,"kind":"vrm","activity":\#(value),"light":1.2,"motionMode":"camera"}"#)
            XCTAssertEqual(settings.activity, .standard, value)
            XCTAssertEqual(settings.kind, .vrm)
            XCTAssertEqual(settings.light, 1.2)
            XCTAssertEqual(settings.motionMode, .camera)
        }
        XCTAssertEqual(try decode(#"{"kind":"vrm","activity":"keyboard"}"#).handActivity, .keyboard)
        XCTAssertEqual(try decode(#"{"kind":"vrm","activity":"controller"}"#).handActivity, .controller)
        // キャラ素材では、選んであっても使わない（3D に戻すと、選んだモードに戻る）
        var settings = try decode(#"{"kind":"character","activity":"keyboard"}"#)
        XCTAssertEqual(settings.activity, .keyboard)
        XCTAssertEqual(settings.handActivity, .standard)
        settings.kind = .vrm
        XCTAssertEqual(settings.handActivity, .keyboard)

        // 標準のモードでは、手もとの動きは無い
        XCTAssertNil(AvatarHandMotion(activity: .standard))
        XCTAssertNotNil(AvatarHandMotion(activity: .keyboard))
        XCTAssertNotNil(AvatarHandMotion(activity: .controller))
    }

    // MARK: 腕

    /// 手首を、決めた所へ届かせる。届かない所は、届く所まで。壊れた値でも止まらない
    func testReach() {
        let targets: [SIMD3<Float>] = [SIMD3(0.1, -0.3, 0.25), SIMD3(0.05, -0.2, 0.2), SIMD3(0.3, 0.1, 0.3), SIMD3(0.17, -0.45, 0.05)]
        for target in targets {
            let found = AvatarHandMotion.reach(target, arms: arms)
            XCTAssertEqual(simd_length(found.upper), 1, accuracy: 0.001)
            XCTAssertEqual(simd_length(found.lower), 1, accuracy: 0.001)
            let reached = SIMD3(arms.shoulder, 0, 0) + found.upper * arms.upper + found.lower * arms.lower
            XCTAssertLessThan(simd_length(reached - target), 0.002, "\(target)")
            XCTAssertLessThan(simd_length(found.wrist - target), 0.002, "\(target)")
            // ひじは、手首より後ろ・外側にある（体の中へ入らない）
            let elbow = SIMD3(arms.shoulder, 0, 0) + found.upper * arms.upper
            XCTAssertLessThan(elbow.z, target.z, "\(target)")
        }
        // 届かない所：腕を伸ばしきる手前まで。向きは、目標のほう
        let far = AvatarHandMotion.reach(SIMD3(0.17, 0, 5), arms: arms)
        XCTAssertGreaterThan(far.upper.z, 0.9)
        XCTAssertGreaterThan(far.lower.z, 0.9)
        XCTAssertLessThan(simd_length(far.wrist - SIMD3(arms.shoulder, 0, 0)), arms.upper + arms.lower)
        // 肩と同じ所、数でない値
        for target in [SIMD3<Float>(arms.shoulder, 0, 0), SIMD3(.nan, 0, 0), SIMD3(.infinity, -.infinity, 0)] {
            let found = AvatarHandMotion.reach(target, arms: arms)
            for v in [found.upper, found.lower, found.wrist] { XCTAssertTrue(v.x.isFinite && v.y.isFinite && v.z.isFinite, "\(target)") }
        }
    }

    /// 腕の寸法：測れていない値は、標準の寸法にする。極端な値は、腕の長さに合わせて収める
    func testArmGeometry() {
        XCTAssertEqual(AvatarArmGeometry.standard.resolved, .standard)
        for broken in [
            AvatarArmGeometry(shoulder: 0, upper: 0.2, lower: 0.2, hand: 0.1), AvatarArmGeometry(shoulder: 0.1, upper: .nan, lower: 0.2, hand: 0.1),
            AvatarArmGeometry(shoulder: 0.1, upper: 0.2, lower: -1, hand: 0.1), AvatarArmGeometry(shoulder: 0.1, upper: 0.2, lower: 0.2, hand: .infinity),
            AvatarArmGeometry(shoulder: 0, upper: 0, lower: 0, hand: 0),
        ] {
            XCTAssertEqual(broken.resolved, .standard)
        }
        XCTAssertTrue(AvatarArmGeometry.standard.isMeasured)
        let odd = AvatarArmGeometry(shoulder: 5, upper: 0.39, lower: 0.01, hand: 3).resolved
        XCTAssertLessThanOrEqual(odd.upper, 0.4 * 0.8 + 0.0001)
        XCTAssertGreaterThanOrEqual(odd.lower, 0.4 * 0.2 - 0.0001)
        XCTAssertLessThanOrEqual(odd.shoulder, 0.4 * 1.5 + 0.0001)
        XCTAssertLessThanOrEqual(odd.hand, 0.4 * 0.6 + 0.0001)
        // 大きさの違うモデル（ミリメートルの単位など）でも、同じ比で動く
        let small = AvatarHandMotion(activity: .keyboard, arms: arms)!.pose(at: 1.3)
        let scaled = AvatarArmGeometry(shoulder: arms.shoulder * 1000, upper: arms.upper * 1000, lower: arms.lower * 1000, hand: arms.hand * 1000)
        let large = AvatarHandMotion(activity: .keyboard, arms: scaled)!.pose(at: 1.3)
        for (a, b) in zip(small.pose.rotations, large.pose.rotations) { XCTAssertGreaterThan(abs(simd_dot(a, b)), 0.9999) }
        XCTAssertEqual(large.prop.scale, small.prop.scale * 1000, accuracy: 0.01)
    }

    // MARK: キーボード

    /// キーボード：両手を体の前に出して、手のひらを下に向ける。立ち姿（腕を下ろす）とは、腕の向きが違う
    func testKeyboardPose() throws {
        let motion = try XCTUnwrap(AvatarHandMotion(activity: .keyboard, arms: arms))
        XCTAssertFalse(motion.followsRecord)
        assertValid(motion.pose(at: 1), "keyboard")
        // 手を置いて待っている姿勢で見る（キー入力の記録があり、打つ時刻がまだ先）
        let waiting = try XCTUnwrap(AvatarHandMotion(activity: .keyboard, keys: [KeyEvent(t: 100, key: "A", modifiers: [], special: false)], arms: arms))
        let hands = waiting.pose(at: 1)
        assertValid(hands, "keyboard")
        let idle = AvatarMotionLibrary.builtin[0].pose(at: 1)
        for left in [true, false] {
            let out: Float = left ? 1 : -1
            let w = wrist(hands.pose, left: left, arms: arms)
            // 手首は、体の前・肩より下・肩より内側
            XCTAssertGreaterThan(w.z, 0.15, "left \(left)")
            XCTAssertLessThan(w.y, -0.2, "left \(left)")
            XCTAssertGreaterThan(w.x * out, 0.02, "left \(left)")
            XCTAssertLessThan(w.x * out, arms.shoulder, "left \(left)")
            // 前腕は前を向く。立ち姿では下を向いている
            let lower: AvatarMotionBone = left ? .leftLowerArm : .rightLowerArm
            XCTAssertGreaterThan(hands.pose.worldRotation(lower).act(SIMD3(out, 0, 0)).z, 0.7, "left \(left)")
            XCTAssertLessThan(idle.worldRotation(lower).act(SIMD3(out, 0, 0)).z, 0.4, "left \(left)")
            XCTAssertLessThan(idle.worldRotation(lower).act(SIMD3(out, 0, 0)).y, -0.8, "left \(left)")
            // 手のひらは下、指の付け根は前
            XCTAssertLessThan(palm(hands.pose, left: left).y, -0.85, "left \(left)")
            XCTAssertGreaterThan(hands.pose.worldRotation(left ? .leftHand : .rightHand).act(SIMD3(out, 0, 0)).z, 0.85, "left \(left)")
            // 指は、少し曲げてキーに置く
            let index: AvatarMotionBone = left ? .leftIndexIntermediate : .rightIndexIntermediate
            XCTAssertGreaterThan(bend(hands.pose, index), 10, "left \(left)")
            XCTAssertLessThan(bend(hands.pose, index), 60, "left \(left)")
        }
        // 左右の手は、ほぼ対称の位置
        let l = wrist(hands.pose, left: true, arms: arms), r = wrist(hands.pose, left: false, arms: arms)
        XCTAssertEqual(l.x, -r.x, accuracy: 0.03)
        XCTAssertEqual(l.y, r.y, accuracy: 0.02)
        // 腕と手の骨だけを使う。体・足の骨には、何も入れない
        for bone in AvatarMotionBone.allCases where !bone.isArm {
            XCTAssertEqual(hands.pose.rotation(bone), AvatarMotionPose.identity, "\(bone)")
        }
        XCTAssertEqual(AvatarMotionBone.allCases.filter(\.isArm).count, 6 + 30)
        XCTAssertTrue(AvatarMotionBone.leftIndexDistal.isFinger && !AvatarMotionBone.leftHand.isFinger && !AvatarMotionBone.leftShoulder.isArm)

        // キーボードは、手首の先・少し下に、奥を下げて置く。大きさは、体つきから決めた長さより大きめ（手の長さよりも大きい）
        let prop = hands.prop
        XCTAssertEqual(prop.activity, .keyboard)
        XCTAssertEqual(prop.scale, arms.propUnit * AvatarHandMotion.keyboardSize, accuracy: 0.0001)
        XCTAssertGreaterThan(prop.scale, arms.hand * 1.25)
        // キーボードは、体のまんなか。左右の手は、そこから同じだけ離れる
        XCTAssertEqual(prop.position.x, 0, accuracy: 0.0001)
        XCTAssertEqual(l.x, -r.x, accuracy: 0.01)
        XCTAssertEqual(motion.pose(at: 1).prop, prop, "キーボードは動かない")
        XCTAssertGreaterThan(prop.position.z, max(l.z, r.z) + 0.05)
        XCTAssertLessThan(prop.position.y, min(l.y, r.y))
        XCTAssertGreaterThan(prop.position.y, min(l.y, r.y) - 0.15)
        XCTAssertLessThan(prop.rotation.act(SIMD3(0, 0, 1)).y, -0.15, "奥が下がる")
        XCTAssertGreaterThan(prop.rotation.act(SIMD3(0, 1, 0)).y, 0.9, "キーの面は上")
    }

    /// 記録が無いとき：ずっと打ち続ける。時間で指が動き、同じ時刻は、いつも同じ姿勢
    func testKeyboardKeepsTyping() throws {
        let motion = try XCTUnwrap(AvatarHandMotion(activity: .keyboard, arms: arms))
        let fingers: [AvatarMotionBone] = [.leftIndexProximal, .leftMiddleProximal, .leftRingProximal, .leftLittleProximal, .rightIndexProximal, .rightMiddleProximal, .rightRingProximal, .rightLittleProximal]
        var deepest = [Float](repeating: 0, count: fingers.count), shallowest = [Float](repeating: 180, count: fingers.count)
        var wristHeights: [Float] = []
        var sides: [[Float]] = [[], []], depths: [[Float]] = [[], []]
        var previous: AvatarHandsPose?
        var changes = 0
        for step in 0..<600 {
            let time = 5 + Double(step) / 30
            let hands = motion.pose(at: time)
            if step % 50 == 0 { assertValid(hands, "\(time)") }
            for (i, bone) in fingers.enumerated() {
                deepest[i] = max(deepest[i], bend(hands.pose, bone))
                shallowest[i] = min(shallowest[i], bend(hands.pose, bone))
            }
            wristHeights.append(wrist(hands.pose, left: true, arms: arms).y)
            for (i, left) in [true, false].enumerated() {
                let w = wrist(hands.pose, left: left, arms: arms)
                sides[i].append(w.x * (left ? 1 : -1))
                depths[i].append(w.z)
            }
            if let previous, previous != hands { changes += 1 }
            // 1/30 秒で、指も手も飛ばない
            if let previous {
                for bone in fingers { XCTAssertLessThan(abs(bend(hands.pose, bone) - bend(previous.pose, bone)), 18, "\(bone) @\(time)") }
                for left in [true, false] {
                    XCTAssertLessThan(simd_length(wrist(hands.pose, left: left, arms: arms) - wrist(previous.pose, left: left, arms: arms)), 0.05, "left \(left) @\(time)")
                }
            }
            previous = hands
        }
        XCTAssertEqual(changes, 599, "止まらない")
        // 20 秒のあいだに、どの指も打つ（打つと、付け根が 15° 以上深く曲がる）
        for (i, bone) in fingers.enumerated() { XCTAssertGreaterThan(deepest[i] - shallowest[i], 15, "\(bone)") }
        XCTAssertGreaterThan((wristHeights.max() ?? 0) - (wristHeights.min() ?? 0), 0.002, "手首も動く")
        // 手は、キーボードの片側の全体を動く（横にキー 4 つ分より広く、奥行きに 2 段分より広く）。体のまんなかは越えない
        let size = motion.pose(at: 0).prop.scale
        for i in 0..<2 {
            XCTAssertGreaterThan((sides[i].max() ?? 0) - (sides[i].min() ?? 0), 4 * AvatarHandMotion.keyPitch * size, "\(i)")
            XCTAssertGreaterThan((depths[i].max() ?? 0) - (depths[i].min() ?? 0), 2 * AvatarHandMotion.keyRow * size * 0.9, "\(i)")
            XCTAssertGreaterThan(sides[i].min() ?? 0, 0.02, "\(i)")
            XCTAssertLessThan(sides[i].max() ?? 0, 1.05 * size, "\(i)：キーボードの外へは出ない")
        }
        // 打鍵の回数：1 秒に 3〜8 回ほど
        var count = 0
        for second in 0..<20 { count += motion.strokes(around: Double(second) + 0.5, window: 0.5).count }
        XCTAssertGreaterThan(count, 60)
        XCTAssertLessThan(count, 170)
        XCTAssertEqual(motion.pose(at: 12.34), motion.pose(at: 12.34))
        XCTAssertEqual(motion.pose(at: 12.34), try XCTUnwrap(AvatarHandMotion(activity: .keyboard, arms: arms)).pose(at: 12.34))
        // 指の骨が無いモデルで使う手首の回転は、打鍵で深く曲がる
        var flexed: Float = 0
        for step in 0..<300 {
            let hands = motion.pose(at: Double(step) / 30)
            flexed = max(flexed, 2 * acos(min(abs(simd_dot(hands.bareLeftHand, hands.pose.rotation(.leftHand))), 1)) * 180 / .pi)
        }
        XCTAssertGreaterThan(flexed, 8)
    }

    /// 録画したキー入力があれば、その時刻に、そのキーの指で打つ。打っていないあいだは、手を置いて待つ
    func testKeyboardFollowsRecord() throws {
        func key(_ t: Double, _ name: String, modifiers: [String] = [], special: Bool = false) -> KeyEvent { KeyEvent(t: t, key: name, modifiers: modifiers, special: special) }
        let keys = [key(2, "F"), key(4, "J"), key(6, "␣"), key(8, "A"), key(8.5, "↩", special: true), key(10, "Q"), key(12, "あ")]
        let motion = try XCTUnwrap(AvatarHandMotion(activity: .keyboard, keys: keys.shuffled(), arms: arms))
        XCTAssertTrue(motion.followsRecord)
        XCTAssertTrue(AvatarHandMotion.followsRecord(keys: keys))
        let rest = motion.pose(at: 0.5)
        func pressed(_ time: Double, _ bone: AvatarMotionBone) -> Float { bend(motion.pose(at: time).pose, bone) - bend(rest.pose, bone) }

        // F は左の人差し指、J は右の人差し指、A は左の小指、↩ は右の小指、スペースは右の親指
        XCTAssertGreaterThan(pressed(2, .leftIndexProximal), 14)
        XCTAssertLessThan(abs(pressed(2, .rightIndexProximal)), 5)
        XCTAssertLessThan(abs(pressed(2, .leftLittleProximal)), 7)
        XCTAssertGreaterThan(pressed(4, .rightIndexProximal), 14)
        XCTAssertLessThan(abs(pressed(4, .leftIndexProximal)), 5)
        XCTAssertGreaterThan(pressed(6, .rightThumbMetacarpal), 8)
        XCTAssertGreaterThan(pressed(8, .leftLittleProximal), 14)
        XCTAssertGreaterThan(pressed(8.5, .rightLittleProximal), 14)
        XCTAssertGreaterThan(pressed(10, .leftLittleProximal), 14)
        // 手は、打つキーの上まで動く：A・Q は、F より外側。Q は、A より奥。↩ は、右の端。打ち終わると、手を置いた所へ戻る
        func place(_ time: Double, left: Bool) -> SIMD3<Float> {
            let w = wrist(motion.pose(at: time).pose, left: left, arms: arms)
            return SIMD3(w.x * (left ? 1 : -1), w.y, w.z)
        }
        let pitch = AvatarHandMotion.keyPitch * rest.prop.scale
        XCTAssertEqual(place(2, left: true).x, place(0.5, left: true).x, accuracy: 0.3 * pitch, "F は、手を置いた所")
        XCTAssertEqual(place(8, left: true).x - place(2, left: true).x, 3 * pitch, accuracy: 0.5 * pitch, "A は、F からキー 3 つ分、外")
        XCTAssertEqual(place(10, left: true).x - place(2, left: true).x, 3.25 * pitch, accuracy: 0.5 * pitch)
        XCTAssertGreaterThan(place(10, left: true).z, place(8, left: true).z + 0.6 * AvatarHandMotion.keyRow * rest.prop.scale, "Q は、A より奥")
        XCTAssertGreaterThan(place(8.5, left: false).x, place(0.5, left: false).x + 4 * pitch, "↩ は、右の端")
        XCTAssertEqual(place(9.5, left: false).x, place(0.5, left: false).x, accuracy: 0.3 * pitch, "打ち終わると、戻る")
        XCTAssertEqual(place(8.5, left: true).x, place(0.5, left: true).x, accuracy: 3.2 * pitch)
        // 打つ手だけが動く
        XCTAssertEqual(place(10, left: false).x, place(0.5, left: false).x, accuracy: 0.3 * pitch)
        // 知らないキーも、どれかの指で打つ
        let unknown = motion.pose(at: 12).pose
        XCTAssertTrue(AvatarMotionBone.allCases.contains { $0.isFinger && $0.rawValue.hasSuffix("Proximal") && bend(unknown, $0) - bend(rest.pose, $0) > 12 })
        // 打つ少し前から指が下がり、打ったあとに戻る
        XCTAssertGreaterThan(pressed(1.97, .leftIndexProximal), 3)
        XCTAssertLessThan(pressed(1.97, .leftIndexProximal), pressed(2, .leftIndexProximal))
        XCTAssertLessThan(abs(pressed(2.3, .leftIndexProximal)), 5)
        // 打つと、手首が少し下がる。指の骨が無いモデルでは、手首を曲げて打つ
        XCTAssertLessThan(wrist(motion.pose(at: 2).pose, left: true, arms: arms).y, wrist(rest.pose, left: true, arms: arms).y - 0.002)
        let struck = motion.pose(at: 2)
        XCTAssertLessThan(abs(simd_dot(struck.bareLeftHand, struck.pose.rotation(.leftHand))), 0.997)
        XCTAssertGreaterThan(abs(simd_dot(rest.bareLeftHand, rest.pose.rotation(.leftHand))), 0.99999)
        // 打っていないあいだは、どの指も打たない（わずかに動くだけ）
        for step in 0..<40 {
            let time = 14 + Double(step) / 4
            for bone in AvatarMotionBone.allCases where bone.isFinger { XCTAssertLessThan(abs(pressed(time, bone)), 6, "\(bone) @\(time)") }
        }
        XCTAssertNotEqual(motion.pose(at: 20), motion.pose(at: 23), "待っているあいだも、固まらない")

        // 記録が無い、またはショートカットだけの記録（文字キーを記録しない設定での録画）では、ずっと打ち続ける
        XCTAssertFalse(try XCTUnwrap(AvatarHandMotion(activity: .keyboard, keys: [], arms: arms)).followsRecord)
        let shortcuts = [key(1, "C", modifiers: ["⌘"]), key(2, "↩", special: true), key(3, "F5", special: true)]
        XCTAssertFalse(try XCTUnwrap(AvatarHandMotion(activity: .keyboard, keys: shortcuts, arms: arms)).followsRecord)
        XCTAssertFalse(AvatarHandMotion.followsRecord(keys: shortcuts))
        // ゲームコントローラーは、キー入力の記録を使わない
        XCTAssertFalse(try XCTUnwrap(AvatarHandMotion(activity: .controller, keys: keys, arms: arms)).followsRecord)

        // 壊れた記録（数でない時刻、同じ時刻に大量のキー）でも、止まらない
        var broken = [key(.nan, "A"), key(.infinity, "B"), key(-.infinity, "C"), key(-5, "D"), key(1e12, "E")]
        broken += (0..<20_000).map { key(30 + Double($0 % 3) * 0.001, "K") }
        let odd = try XCTUnwrap(AvatarHandMotion(activity: .keyboard, keys: broken, arms: arms))
        XCTAssertTrue(odd.followsRecord)
        let start = Date()
        for time in [-10.0, 0, 30, 30.001, 31, 1e12, .infinity, -.infinity, .nan] { assertValid(odd.pose(at: time), "\(time)") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        XCTAssertGreaterThan(bend(odd.pose(at: 30).pose, .rightMiddleProximal), bend(odd.pose(at: 20).pose, .rightMiddleProximal) + 14)
    }

    // MARK: ゲームコントローラー

    /// ゲームコントローラー：両手を体の前で寄せて持ち、手のひらを内側に向ける。時間で、傾きと親指が動く
    func testControllerPose() throws {
        let motion = try XCTUnwrap(AvatarHandMotion(activity: .controller, arms: arms))
        let hands = motion.pose(at: 1)
        assertValid(hands, "controller")
        let keyboard = try XCTUnwrap(AvatarHandMotion(activity: .keyboard, arms: arms)).pose(at: 1)
        let l = wrist(hands.pose, left: true, arms: arms), r = wrist(hands.pose, left: false, arms: arms)
        for (left, w) in [(true, l), (false, r)] {
            let out: Float = left ? 1 : -1
            XCTAssertGreaterThan(w.z, 0.12, "left \(left)")
            XCTAssertLessThan(w.y, -0.1, "left \(left)")
            XCTAssertGreaterThan(w.x * out, 0.03, "left \(left)")
            // 手のひらは内側、親指の側は上。キーボードでは、手のひらは下
            XCTAssertLessThan(palm(hands.pose, left: left).x * out, -0.3, "left \(left)")
            XCTAssertGreaterThan(palm(hands.pose, left: left).y, palm(keyboard.pose, left: left).y + 0.5, "left \(left)")
            XCTAssertGreaterThan(hands.pose.worldRotation(left ? .leftHand : .rightHand).act(SIMD3(0, 0, 1)).y, 0.3, "left \(left)")
            // 持ち手を握る（キーボードより、指を深く曲げる）
            let middle: AvatarMotionBone = left ? .leftMiddleIntermediate : .rightMiddleIntermediate
            XCTAssertGreaterThan(bend(hands.pose, middle), bend(keyboard.pose, middle) + 20, "left \(left)")
        }
        // コントローラーは、両手のあいだ。表の面は、上と手前（顔のほう）を向く
        let prop = hands.prop
        XCTAssertEqual(prop.activity, .controller)
        XCTAssertEqual(prop.scale, arms.propUnit * AvatarHandMotion.controllerSize, accuracy: 0.0001)
        XCTAssertGreaterThan(prop.scale, arms.hand * 1.25)
        XCTAssertLessThan(simd_length(prop.position - (l + r) / 2), arms.hand)
        XCTAssertGreaterThan(prop.position.z, 0.15)
        let face = prop.rotation.act(SIMD3(0, 1, 0))
        XCTAssertGreaterThan(face.y, 0.5)
        XCTAssertLessThan(face.z, -0.2)
        // 両手の間隔は、コントローラーの幅くらい。モデルの肩幅が違っても、変わらない
        XCTAssertEqual(simd_length(l - r), 1.5 * arms.hand, accuracy: 0.4 * arms.hand)
        for shoulder: Float in [0.08, 0.3] {
            var other = arms
            other.shoulder = shoulder
            let pose = try XCTUnwrap(AvatarHandMotion(activity: .controller, arms: other)).pose(at: 1).pose
            XCTAssertEqual(simd_length(wrist(pose, left: true, arms: other) - wrist(pose, left: false, arms: other)), simd_length(l - r), accuracy: 0.01, "\(shoulder)")
        }

        // 時間で動く：コントローラーの傾き、手首の位置、左の親指（スティック）、右の親指（ボタン）、人差し指（トリガー）
        var tilts: [Float] = [], heights: [Float] = [], leftThumb: [Float] = [], rightThumb: [Float] = [], trigger: [Float] = []
        var places: [SIMD3<Float>] = [], grips: [Float] = []
        var previous: AvatarHandsPose?
        for step in 0..<600 {
            let time = Double(step) / 30
            let now = motion.pose(at: time)
            if step % 50 == 0 { assertValid(now, "\(time)") }
            tilts.append(now.prop.rotation.act(SIMD3(1, 0, 0)).y)
            places.append(now.prop.position)
            grips.append(simd_length(wrist(now.pose, left: true, arms: arms) - now.prop.position))
            heights.append(wrist(now.pose, left: true, arms: arms).y - wrist(now.pose, left: false, arms: arms).y)
            leftThumb.append(bend(now.pose, .leftThumbMetacarpal))
            rightThumb.append(bend(now.pose, .rightThumbMetacarpal))
            trigger.append(bend(now.pose, .rightIndexProximal))
            if let previous {
                XCTAssertNotEqual(previous, now)
                // 1/30 秒で、手が飛ばない
                XCTAssertLessThan(simd_length(wrist(now.pose, left: true, arms: arms) - wrist(previous.pose, left: true, arms: arms)), 0.02, "\(time)")
            }
            previous = now
        }
        func range(_ values: [Float]) -> Float { (values.max() ?? 0) - (values.min() ?? 0) }
        XCTAssertGreaterThan(range(tilts), 0.5, "コントローラーごと、左右に大きく傾ける（30° より大きく）")
        // コントローラーごと、左右と上下に動かす。手は、コントローラーから離れない
        XCTAssertGreaterThan(range(places.map(\.x)), 0.2 * arms.hand)
        XCTAssertGreaterThan(range(places.map(\.y)), 0.15 * arms.hand)
        XCTAssertLessThan(range(grips), 0.02)
        XCTAssertGreaterThan(range(heights), 0.01, "傾けると、左右の手の高さが変わる")
        XCTAssertGreaterThan(range(leftThumb), 8)
        XCTAssertGreaterThan(range(rightThumb), 8)
        XCTAssertGreaterThan(range(trigger), 8)
        XCTAssertEqual(motion.pose(at: 7.7), motion.pose(at: 7.7))
    }

    /// 壊れた寸法・極端な時刻でも、姿勢の数値はまとも
    func testExtremeValues() throws {
        let geometries = [
            AvatarArmGeometry(shoulder: 0, upper: 0, lower: 0, hand: 0), AvatarArmGeometry(shoulder: .nan, upper: .nan, lower: .nan, hand: .nan),
            AvatarArmGeometry(shoulder: 1e9, upper: 1e-9, lower: 1e9, hand: 1e-9), AvatarArmGeometry(shoulder: 3, upper: 0.01, lower: 0.5, hand: 2),
            AvatarArmGeometry(shoulder: 0.001, upper: 0.3, lower: 0.001, hand: 0.0002), AvatarArmGeometry(shoulder: -1, upper: -1, lower: -1, hand: -1),
        ]
        for geometry in geometries {
            for activity in [AvatarActivity.keyboard, .controller] {
                let motion = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: geometry))
                for time in [0.0, 1.234, -3, 86_400 * 30, 1e15, -1e15, .infinity, .nan] {
                    assertValid(motion.pose(at: time), "\(geometry) \(activity) \(time)")
                }
            }
        }
    }

    // MARK: 体の厚み

    /// 体の前面の位置：高さの範囲で、いちばん前の値を返す。測れていない値・壊れた値では 0
    func testBodyFront() {
        let front = AvatarBodyFront(bottom: -0.5, step: 0.1, depths: [0.1, 0.2, 0.4, 0.3, 0.1])
        XCTAssertEqual(front.depth(from: -0.45, to: -0.45), 0.1)
        XCTAssertEqual(front.depth(from: -0.45, to: -0.25), 0.4)
        XCTAssertEqual(front.depth(from: -0.15, to: -0.35), 0.4, "上下が逆でも同じ")
        XCTAssertEqual(front.depth(from: -0.15, to: 5), 0.3)
        XCTAssertEqual(front.depth(from: -9, to: 9), 0.4)
        XCTAssertEqual(front.depth(from: 0.1, to: 0.3), 0, "測った範囲の外")
        XCTAssertEqual(front.depth(from: -3, to: -1), 0)
        XCTAssertEqual(AvatarBodyFront.none.depth(from: -1, to: 1), 0)
        for broken in [
            AvatarBodyFront(bottom: .nan, step: 0.1, depths: [1]), AvatarBodyFront(bottom: 0, step: 0, depths: [1]),
            AvatarBodyFront(bottom: 0, step: -1, depths: [1]), AvatarBodyFront(bottom: 0, step: .infinity, depths: [1]),
            AvatarBodyFront(bottom: 0, step: 1e-30, depths: [Float](repeating: 1, count: 100_000)),
        ] {
            XCTAssertEqual(broken.depth(from: -1e30, to: 1e30), 0)
            XCTAssertEqual(broken.depth(from: .nan, to: .infinity), 0)
        }
        XCTAssertEqual(AvatarBodyFront(bottom: 0, step: 1, depths: [.nan, 0.2, -.infinity]).depth(from: 0, to: 3), 0.2)
        // 寸法をまとめるとき：数でない値は 0、腕に対して遠すぎる値は収める
        var arms = AvatarArmGeometry.standard
        arms.front = AvatarBodyFront(bottom: -0.5, step: 0.1, depths: [.nan, -1, 0.2, 1e9])
        XCTAssertEqual(arms.resolved.front.depths, [0, 0, 0.2, 2.0])
        arms.front = AvatarBodyFront(bottom: .nan, step: 0.1, depths: [1])
        XCTAssertEqual(arms.resolved.front, .none)
        // 体の厚いモデルでは、小道具も大きくする
        arms.front = AvatarBodyFront(bottom: -0.5, step: 0.1, depths: [0.6, 0.6, 0.6, 0.6, 0.6])
        XCTAssertEqual(arms.resolved.propUnit, 0.27, accuracy: 0.0001)
        XCTAssertEqual(AvatarArmGeometry.standard.propUnit, 0.17, accuracy: 0.0001)
        // 体の高さ（頭のてっぺんから腰まで）に対して、小さくなりすぎない。手も腕も小さいモデルのため
        var small = AvatarArmGeometry(shoulder: 0.06, upper: 0.09, lower: 0.06, hand: 0.07)
        XCTAssertEqual(small.resolved.propUnit, 0.07, accuracy: 0.0001)
        small.body = 0.5
        XCTAssertEqual(small.resolved.propUnit, 0.5 * AvatarArmGeometry.bodyRatio, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(AvatarHandMotion(activity: .keyboard, arms: small)).pose(at: 1).prop.scale, 0.5 * AvatarArmGeometry.bodyRatio * AvatarHandMotion.keyboardSize, accuracy: 0.0001)
        // ふつうの体つき（頭のてっぺんから腰まで 70cm）では、変わらない
        var usual = AvatarArmGeometry.standard
        usual.body = 0.7
        XCTAssertEqual(usual.resolved.propUnit, 0.17, accuracy: 0.0001)
        // 壊れた値は、測れていないものとして扱う。極端な値は、収める
        for broken: Float in [.nan, -.infinity, -3] {
            small.body = broken
            XCTAssertEqual(small.resolved.propUnit, 0.07, accuracy: 0.0001)
        }
        small.body = 1e20
        XCTAssertEqual(small.resolved.body, (0.15 + 0.07) * 6, accuracy: 0.0001)
    }

    /// 体の厚いモデル：手と小道具を、体の前面より前に出す。ふつうの体つきでは、置く所は変わらない
    func testThickBody() throws {
        func geometry(_ depth: Float, arm: Float = 1) -> AvatarArmGeometry {
            var out = AvatarArmGeometry(shoulder: 0.17, upper: 0.26 * arm, lower: 0.24 * arm, hand: 0.17)
            out.front = AvatarBodyFront(bottom: -1, step: 0.05, depths: [Float](repeating: depth, count: 24))
            return out
        }
        // ふつうの厚み（前面が 12cm 先）では、厚みを測っていないときと同じ姿勢
        for activity in [AvatarActivity.keyboard, .controller] {
            let plain = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: .standard)).pose(at: 1)
            let slim = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: geometry(0.12))).pose(at: 1)
            XCTAssertEqual(plain.pose, slim.pose, "\(activity)")
            XCTAssertEqual(plain.prop, slim.prop, "\(activity)")
        }
        // 厚い体（前面が 34cm 先）で、腕が届くとき：手首も小道具も、前面より前。手は小道具に届いている
        for activity in [AvatarActivity.keyboard, .controller] {
            let thick = geometry(0.34, arm: 1.3)
            let motion = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: thick))
            let plain = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: geometry(0, arm: 1.3))).pose(at: 1)
            let hands = motion.pose(at: 1)
            assertValid(hands, "thick \(activity)")
            XCTAssertGreaterThan(hands.prop.position.z, plain.prop.position.z + 0.05, "\(activity)")
            for left in [true, false] {
                let w = wrist(hands.pose, left: left, arms: motion.arms)
                XCTAssertGreaterThan(w.z, 0.34, "\(activity) left \(left)")
                XCTAssertLessThan(simd_length(w - hands.prop.position), hands.prop.scale * 1.3, "\(activity) left \(left)")
            }
            // 小道具の、体にいちばん近い所も、前面より前
            let near = activity == .keyboard ? SIMD3<Float>(0, 0, -0.38) : SIMD3<Float>(0, -0.22, -0.5)
            XCTAssertGreaterThan((hands.prop.position + hands.prop.rotation.act(near * hands.prop.scale)).z, 0.34, "\(activity)")
        }
        // 腕が届かないほど厚い体（短い腕）：小道具は前面より前に置き、腕はそこへ向けて伸ばす。数値はまとも
        for activity in [AvatarActivity.keyboard, .controller] {
            let round = geometry(0.5, arm: 0.4)
            let motion = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: round))
            for time in [0.0, 1, 2.5] {
                let hands = motion.pose(at: time)
                assertValid(hands, "round \(activity)")
                XCTAssertGreaterThan(hands.prop.position.z, 0.5, "\(activity)")
                for left in [true, false] {
                    let out: Float = left ? 1 : -1
                    let upper = hands.pose.worldRotation(left ? .leftUpperArm : .rightUpperArm).act(SIMD3(out, 0, 0))
                    XCTAssertGreaterThan(upper.z, 0.5, "\(activity) left \(left)：腕は前へ伸ばす")
                }
            }
        }
        // 壊れた厚みでも、数値はまとも
        for depths in [[Float.nan, .infinity, -1e30], [Float](repeating: 1e30, count: 24), [Float](repeating: 3, count: 5000)] {
            var arms = AvatarArmGeometry.standard
            arms.front = AvatarBodyFront(bottom: -1e20, step: 1e19, depths: depths)
            for activity in [AvatarActivity.keyboard, .controller] {
                assertValid(try XCTUnwrap(AvatarHandMotion(activity: activity, arms: arms)).pose(at: 1), "\(activity)")
            }
        }
    }

    // MARK: 位置の調整

    /// 小道具の位置の調整：設定の読み書き。無ければ調整なし、範囲の外の値は収め、壊れた値でも読み込みを止めない。モードごとに持つ
    func testPropOffsetSettings() throws {
        func decode(_ json: String) throws -> AvatarSettings { try JSONDecoder().decode(AvatarSettings.self, from: Data(json.utf8)) }
        XCTAssertTrue(AvatarSettings().keyboardOffset.isInitial && AvatarSettings().controllerOffset.isInitial)
        XCTAssertTrue(try decode(#"{"kind":"vrm","activity":"keyboard"}"#).propOffset.isInitial, "以前のプロジェクト")
        // 保存して開き直しても残る。モードを切り替えると、そのモードの値になる
        var settings = AvatarSettings()
        settings.kind = .vrm
        settings.activity = .keyboard
        settings.propOffset = AvatarPropOffset(x: 0.25, y: -0.5, z: 1, size: 1.5)
        settings.activity = .controller
        XCTAssertTrue(settings.propOffset.isInitial)
        settings.propOffset.y = 0.4
        var stored = try JSONDecoder().decode(AvatarSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(stored, settings)
        XCTAssertEqual(stored.propOffset, AvatarPropOffset(y: 0.4))
        stored.activity = .keyboard
        XCTAssertEqual(stored.propOffset, AvatarPropOffset(x: 0.25, y: -0.5, z: 1, size: 1.5))
        // 標準のモードでは、調整なし。書き込んでも、どちらの値も変わらない
        stored.activity = .standard
        XCTAssertTrue(stored.propOffset.isInitial)
        stored.propOffset = AvatarPropOffset(x: 1, y: 1, z: 1, size: 2.5)
        XCTAssertEqual(stored.keyboardOffset, AvatarPropOffset(x: 0.25, y: -0.5, z: 1, size: 1.5))
        XCTAssertEqual(stored.controllerOffset, AvatarPropOffset(y: 0.4))
        // 範囲の外の値は収める。無い項目・数でない項目は 0
        XCTAssertEqual(try decode(#"{"keyboardOffset":{"x":5,"y":-1e30,"z":0.5}}"#).keyboardOffset, AvatarPropOffset(x: 1, y: -1, z: 0.5))
        XCTAssertEqual(try decode(#"{"controllerOffset":{"y":0.3}}"#).controllerOffset, AvatarPropOffset(y: 0.3))
        XCTAssertEqual(try decode(#"{"controllerOffset":{"x":"left","y":null,"z":[1]}}"#).controllerOffset, AvatarPropOffset())
        XCTAssertEqual(AvatarPropOffset(x: .nan, y: .infinity, z: -9), AvatarPropOffset(x: 0, y: 0, z: -1))
        // 大きさ：無ければ 1（位置だけを保存したプロジェクト）。範囲は 0.5...2.5。数でない値は 1
        XCTAssertEqual(try decode(#"{"keyboardOffset":{"x":0.5}}"#).keyboardOffset.size, 1)
        XCTAssertEqual(try decode(#"{"keyboardOffset":{"size":1.25}}"#).keyboardOffset, AvatarPropOffset(size: 1.25))
        XCTAssertEqual(try decode(#"{"keyboardOffset":{"size":100}}"#).keyboardOffset.size, 2.5)
        XCTAssertEqual(AvatarPropOffset.sizeRange, 0.5...2.5)
        XCTAssertEqual(try decode(#"{"keyboardOffset":{"size":0}}"#).keyboardOffset.size, 0.5)
        XCTAssertEqual(try decode(#"{"keyboardOffset":{"size":-3}}"#).keyboardOffset.size, 0.5)
        XCTAssertEqual(try decode(#"{"keyboardOffset":{"size":"big"}}"#).keyboardOffset.size, 1)
        XCTAssertEqual(AvatarPropOffset(size: .nan).size, 1)
        XCTAssertEqual(AvatarPropOffset(size: .infinity).size, 1)
        XCTAssertFalse(AvatarPropOffset(size: 1.2).isInitial)
        XCTAssertTrue(AvatarPropOffset(size: 1).isInitial)
        // 壊れた値でも、ほかの項目は読める
        for value in [#""up""#, "3", "null", "[1,2,3]", "true"] {
            let read = try decode(#"{"kind":"vrm","activity":"controller","keyboardOffset":\#(value),"controllerOffset":\#(value),"light":1.2}"#)
            XCTAssertTrue(read.keyboardOffset.isInitial && read.controllerOffset.isInitial, value)
            XCTAssertEqual(read.activity, .controller)
            XCTAssertEqual(read.light, 1.2)
        }
    }

    /// 小道具の位置の調整：小道具と手が、いっしょに動く。1 で、腕の長さの半分。体の前面より手前へは動かない
    func testPropOffset() throws {
        let reach = (arms.upper + arms.lower) * AvatarHandMotion.offsetReach
        for activity in [AvatarActivity.keyboard, .controller] {
            // 待っている姿勢で比べる（キーボードは、打つ時刻が先の記録を渡す）
            let keys = [KeyEvent(t: 100, key: "A", modifiers: [], special: false)]
            func hands(_ offset: AvatarPropOffset, arms: AvatarArmGeometry? = nil) throws -> AvatarHandsPose {
                try XCTUnwrap(AvatarHandMotion(activity: activity, keys: keys, arms: arms ?? self.arms, offset: offset)).pose(at: 1)
            }
            func wrists(_ pose: AvatarHandsPose) -> (SIMD3<Float>, SIMD3<Float>) {
                (wrist(pose.pose, left: true, arms: arms), wrist(pose.pose, left: false, arms: arms))
            }
            let base = try hands(AvatarPropOffset())
            XCTAssertEqual(try hands(AvatarPropOffset(x: 0, y: 0, z: 0)), try XCTUnwrap(AvatarHandMotion(activity: activity, keys: keys, arms: arms)).pose(at: 1))
            let (bl, br) = wrists(base)
            // 少しのずれ（腕が届く範囲）：小道具も、左右の手も、同じだけ動く
            for (offset, moved) in [
                (AvatarPropOffset(x: 0.2), SIMD3<Float>(0.2 * reach, 0, 0)), (AvatarPropOffset(x: -0.2), SIMD3<Float>(-0.2 * reach, 0, 0)),
                (AvatarPropOffset(y: 0.2), SIMD3<Float>(0, 0.2 * reach, 0)), (AvatarPropOffset(y: -0.15), SIMD3<Float>(0, -0.15 * reach, 0)),
                (AvatarPropOffset(z: 0.2), SIMD3<Float>(0, 0, 0.2 * reach)),
            ] {
                let pose = try hands(offset)
                assertValid(pose, "\(activity) \(offset)")
                let (l, r) = wrists(pose)
                XCTAssertLessThan(simd_length(pose.prop.position - base.prop.position - moved), 0.001, "\(activity) \(offset)")
                XCTAssertLessThan(simd_length(l - bl - moved), 0.012, "\(activity) \(offset)：左の手")
                XCTAssertLessThan(simd_length(r - br - moved), 0.012, "\(activity) \(offset)：右の手")
                XCTAssertEqual(pose.prop.rotation, base.prop.rotation)
                XCTAssertEqual(pose.prop.scale, base.prop.scale)
            }
            // 範囲の端でも、数値はまとも。小道具は、決めただけ動く（腕が届かなければ、手は離れる）
            for offset in [AvatarPropOffset(x: 1, y: 1, z: 1), AvatarPropOffset(x: -1, y: -1, z: 1), AvatarPropOffset(x: 9, y: -9, z: 9)] {
                let pose = try hands(offset)
                assertValid(pose, "\(activity) \(offset)")
                XCTAssertEqual(pose.prop.position.x - base.prop.position.x, Float(offset.x) * reach, accuracy: 0.001)
                XCTAssertEqual(pose.prop.position.y - base.prop.position.y, Float(offset.y) * reach, accuracy: 0.001)
            }
            // 手前へ寄せても、体の前面より手前へは動かない
            var thick = arms
            thick.front = AvatarBodyFront(bottom: -1, step: 0.05, depths: [Float](repeating: 0.2, count: 24))
            let close = try hands(AvatarPropOffset(z: -1), arms: thick)
            let near = activity == .keyboard ? SIMD3<Float>(0, 0, -0.38) : SIMD3<Float>(0, -0.22, -0.5)
            XCTAssertGreaterThan((close.prop.position + close.prop.rotation.act(near * close.prop.scale)).z, 0.2, "\(activity)")
            XCTAssertLessThan(close.prop.position.z, try hands(AvatarPropOffset(), arms: thick).prop.position.z + 0.0001, "\(activity)")
            // 体の厚みを測っていなくても、手前へ寄せすぎない値に収まり、数値はまとも
            assertValid(try hands(AvatarPropOffset(z: -1)), "\(activity) close")
        }
        // 大きさ：小道具が、その倍率になる。置く所（上下）は変わらない。キーボードでは、手を置く所も広がる。数値はまとも
        for activity in [AvatarActivity.keyboard, .controller] {
            let keys = [KeyEvent(t: 100, key: "A", modifiers: [], special: false)]
            let base = try XCTUnwrap(AvatarHandMotion(activity: activity, keys: keys, arms: arms)).pose(at: 1)
            for size in [0.5, 0.8, 1.5, 2.0, 2.5] {
                let pose = try XCTUnwrap(AvatarHandMotion(activity: activity, keys: keys, arms: arms, offset: AvatarPropOffset(size: size))).pose(at: 1)
                assertValid(pose, "\(activity) \(size)")
                XCTAssertEqual(pose.prop.scale, base.prop.scale * Float(size), accuracy: 0.0001, "\(activity) \(size)")
                XCTAssertEqual(pose.prop.position.x, base.prop.position.x, accuracy: 0.0001)
                XCTAssertEqual(pose.prop.position.y, base.prop.position.y, accuracy: 0.03, "\(activity) \(size)")
                let spread = wrist(pose.pose, left: true, arms: arms).x - wrist(pose.pose, left: false, arms: arms).x
                let usual = wrist(base.pose, left: true, arms: arms).x - wrist(base.pose, left: false, arms: arms).x
                if size > 1 { XCTAssertGreaterThan(spread, usual + 0.01, "\(activity) \(size)") } else { XCTAssertLessThan(spread, usual - 0.005, "\(activity) \(size)") }
            }
            // 範囲の外の値は、範囲に収める
            let huge = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: arms, offset: AvatarPropOffset(size: 1e9))).pose(at: 1)
            XCTAssertEqual(huge.prop.scale, base.prop.scale * 2.5, accuracy: 0.0001)
        }
        // 表示範囲の外の余白：小道具を大きくしたり、左右へ動かしたりすると、届く距離が伸びて、左右の余白が広がる
        let geometry = AvatarModelGeometry(floor: 0, top: 1.6, hips: 0.85, chest: 1.1, neck: 1.35, reachSide: 0.5, reachTop: 1.7)
        let usual = geometry.padding(zoom: 0.34, width: 300, height: 400)
        for activity in [AvatarActivity.keyboard, .controller] {
            func reach(_ offset: AvatarPropOffset) throws -> Float { try XCTUnwrap(AvatarHandMotion(activity: activity, arms: arms, offset: offset)).reach }
            let plain = try reach(AvatarPropOffset())
            XCTAssertGreaterThan(plain, 0)
            XCTAssertGreaterThan(try reach(AvatarPropOffset(size: 2.5)), plain * 1.5, "\(activity)")
            XCTAssertLessThan(try reach(AvatarPropOffset(size: 0.5)), plain, "\(activity)")
            XCTAssertGreaterThan(try reach(AvatarPropOffset(x: 1)), plain, "\(activity)")
            XCTAssertEqual(try reach(AvatarPropOffset(x: 1)), try reach(AvatarPropOffset(x: -1)), accuracy: 0.0001)
            XCTAssertGreaterThan(try reach(AvatarPropOffset(z: 1)), plain, "\(activity)")
            // 小道具の端は、いつもこの距離の中にある（キーボードの角、コントローラーのまんなか）
            let pose = try XCTUnwrap(AvatarHandMotion(activity: activity, arms: arms, offset: AvatarPropOffset(x: 1, z: 1, size: 2.5))).pose(at: 2.6)
            let corner = pose.prop.position + pose.prop.rotation.act(SIMD3<Float>(activity == .keyboard ? 1.05 : 0.5, 0, 0.38) * pose.prop.scale)
            XCTAssertLessThanOrEqual(simd_length(SIMD2(corner.x, corner.z)), try reach(AvatarPropOffset(x: 1, z: 1, size: 2.5)) + 0.001, "\(activity)")
            let wide = geometry.padding(zoom: 0.34, width: 300, height: 400, reach: try reach(AvatarPropOffset(x: 1, size: 2.5)))
            XCTAssertGreaterThan(wide.side, usual.side, "\(activity)")
            XCTAssertEqual(wide.top, usual.top)
        }
        // 腕より内側に収まる小道具では、余白は変わらない。壊れた値でも、余白は変わらない
        for reach in [Float(0), 0.3, -1, .nan, .infinity] {
            XCTAssertEqual(geometry.padding(zoom: 0.34, width: 300, height: 400, reach: reach).side, usual.side, "\(reach)")
        }
        var shifted = geometry
        shifted.handsOrigin = 0.1
        XCTAssertGreaterThan(shifted.padding(zoom: 0.34, width: 300, height: 400, reach: 0.6).side, geometry.padding(zoom: 0.34, width: 300, height: 400, reach: 0.6).side)
        shifted.handsOrigin = .nan
        XCTAssertEqual(shifted.padding(zoom: 0.34, width: 300, height: 400, reach: 0.6).side, usual.side)

        // 動いているあいだも、ずれは同じ（時間で変わらない）
        let moved = try XCTUnwrap(AvatarHandMotion(activity: .controller, arms: arms, offset: AvatarPropOffset(x: 0.3, y: 0.2)))
        let plain = try XCTUnwrap(AvatarHandMotion(activity: .controller, arms: arms))
        for time in [0.0, 1.7, 4.2, 9.9] {
            let delta = moved.pose(at: time).prop.position - plain.pose(at: time).prop.position
            XCTAssertLessThan(simd_length(delta - SIMD3(0.3 * reach, 0.2 * reach, 0)), 0.001, "\(time)")
        }
    }

    // MARK: 描画の状態

    private final class StubModel: AvatarModelSource, @unchecked Sendable {
        func render(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void) { completion(nil) }
    }

    private final class LongArmed: AvatarModelSource, @unchecked Sendable {
        var arms: AvatarArmGeometry { AvatarArmGeometry(shoulder: 0.2, upper: 0.4, lower: 0.4, hand: 0.25) }
        func render(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void) { completion(nil) }
    }

    /// 絵の注文：3D モデルで、キーボードかゲームコントローラーのモードのときだけ、手もとの姿勢が入る。
    /// アニメーションの付け方（自動・カメラ映像から）には関係しない
    func testRequest() throws {
        var manifest = ProjectManifest()
        manifest.media.duration = 30
        manifest.avatar.enabled = true
        manifest.avatar.kind = .vrm
        let canvas = CGSize(width: 1920, height: 1080)
        func state(_ change: (inout ProjectManifest) -> Void = { _ in }, events: RecordedEvents = RecordedEvents(), model: (any AvatarModelSource)? = nil) -> RenderState {
            var changed = manifest
            change(&changed)
            return RenderState(manifest: changed, events: events, model: model ?? self.sharedStub, motions: AvatarMotionLibrary.clips(for: changed.avatar))
        }

        // 標準：手もとの姿勢は無い。体のアニメーションは、いままでと同じ
        let standard = state()
        XCTAssertNil(standard.avatarHands)
        XCTAssertNil(try XCTUnwrap(FrameRenderer.avatarModelRequest(time: 3, state: standard, canvas: canvas)).hands)
        XCTAssertEqual(AvatarMotionLibrary.clips(for: manifest.avatar), AvatarMotionLibrary.clips(flipped: manifest.avatar.pointsWithRightHand))

        for activity in [AvatarActivity.keyboard, .controller] {
            for mode in AvatarMotionMode.allCases {
                let busy = state {
                    $0.avatar.activity = activity
                    $0.avatar.motionMode = mode
                }
                XCTAssertEqual(busy.avatarHands?.activity, activity)
                let request = try XCTUnwrap(FrameRenderer.avatarModelRequest(time: 3, state: busy, canvas: canvas))
                let hands = try XCTUnwrap(request.hands, "\(activity) \(mode)")
                XCTAssertEqual(hands.prop.activity, activity)
                XCTAssertEqual(hands, AvatarHandMotion(activity: activity, arms: .standard)?.pose(at: 3))
                XCTAssertEqual(request.mode, mode)
                // 時間で変わる
                XCTAssertNotEqual(try XCTUnwrap(FrameRenderer.avatarModelRequest(time: 3.5, state: busy, canvas: canvas)).hands, hands)
                // 自動のときは、体のアニメーション（待機）も入る。カメラ映像からのときは、入らない
                XCTAssertEqual(request.gesture != nil, mode == .auto)
            }
        }
        // キャラ素材では、選んであっても付けない。アバターを出さないときも
        XCTAssertNil(state {
            $0.avatar.activity = .keyboard
            $0.avatar.kind = .character
        }.avatarHands)
        XCTAssertNil(state {
            $0.avatar.activity = .keyboard
            $0.avatar.enabled = false
        }.avatarHands)
        // 3D モデルをまだ読み込めていないあいだは、付けない
        var loading = manifest
        loading.avatar.activity = .controller
        XCTAssertNil(RenderState(manifest: loading, events: RecordedEvents()).avatarHands)

        // 腕の寸法は、モデルのものを使う
        let long = state({ $0.avatar.activity = .controller }, model: LongArmed())
        XCTAssertEqual(long.avatarHands?.arms.hand, 0.25)
        XCTAssertEqual(try XCTUnwrap(FrameRenderer.avatarModelRequest(time: 3, state: long, canvas: canvas)).hands?.prop.scale, LongArmed().arms.propUnit * AvatarHandMotion.controllerSize)

        // 小道具の位置の調整は、いまのモードの値を使う
        let shifted = state({
            $0.avatar.activity = .controller
            $0.avatar.controllerOffset = AvatarPropOffset(y: 0.5)
            $0.avatar.keyboardOffset = AvatarPropOffset(x: 1)
        }, model: LongArmed())
        let plainPose = try XCTUnwrap(long.avatarHands).pose(at: 3), shiftedPose = try XCTUnwrap(shifted.avatarHands).pose(at: 3)
        XCTAssertEqual(shiftedPose.prop.position.y - plainPose.prop.position.y, 0.5 * 0.8 * AvatarHandMotion.offsetReach, accuracy: 0.001)
        XCTAssertEqual(shiftedPose.prop.position.x, plainPose.prop.position.x, accuracy: 0.001)

        // 録画したキー入力があれば、キーボードはその時刻に打つ
        let events = RecordedEvents(keys: [KeyEvent(t: 5, key: "F", modifiers: [], special: false)])
        let recorded = state({ $0.avatar.activity = .keyboard }, events: events)
        XCTAssertEqual(recorded.avatarHands?.followsRecord, true)
        let before = try XCTUnwrap(FrameRenderer.avatarModelRequest(time: 4, state: recorded, canvas: canvas)).hands
        let during = try XCTUnwrap(FrameRenderer.avatarModelRequest(time: 5, state: recorded, canvas: canvas)).hands
        XCTAssertGreaterThan(bend(try XCTUnwrap(during).pose, .leftIndexProximal), bend(try XCTUnwrap(before).pose, .leftIndexProximal) + 14)
        XCTAssertEqual(state({ $0.avatar.activity = .controller }, events: events).avatarHands?.followsRecord, false)
    }

    private let sharedStub = StubModel()

    /// 手がふさがっているあいだの体のアニメーション：腕を使わないものだけ。最後のあいさつは付けない
    func testHandsFreeClips() throws {
        var settings = AvatarSettings()
        settings.kind = .vrm
        settings.activity = .keyboard
        let clips = AvatarMotionLibrary.clips(for: settings)
        XCTAssertEqual(clips, AvatarMotionLibrary.handsFree)
        XCTAssertEqual(clips.map(\.name), ["Idle", "Nod", "Tilt", "Glance"])
        XCTAssertEqual(clips.map(\.category), [.idle, .talk, .talk, .talk])
        settings.activity = .controller
        XCTAssertEqual(AvatarMotionLibrary.clips(for: settings), clips)
        // キャラ素材と標準のモードでは、いままでの 6 本
        settings.kind = .character
        XCTAssertEqual(AvatarMotionLibrary.clips(for: settings).map(\.name), ["Idle", "Wave", "Bow", "Nod", "Show", "Talk"])
        XCTAssertEqual(AvatarMotionLibrary.builtin.map(\.name), ["Idle", "Wave", "Bow", "Nod", "Show", "Talk"])

        let idle = try XCTUnwrap(clips.first)
        XCTAssertEqual(idle, AvatarMotionLibrary.builtin[0])
        for clip in clips.dropFirst() {
            // 立ち姿から始まって、立ち姿に戻る。腕は、立ち姿のまま
            for time in [0, clip.duration] {
                for (a, b) in zip(clip.pose(at: time).rotations, idle.pose(at: time).rotations) { XCTAssertGreaterThan(abs(simd_dot(a, b)), 0.9999, clip.name) }
            }
            for step in 0...10 {
                let time = clip.duration * Double(step) / 10
                for bone in [AvatarMotionBone.leftUpperArm, .rightUpperArm, .leftLowerArm, .rightLowerArm] {
                    XCTAssertGreaterThan(abs(simd_dot(clip.pose(at: time).rotation(bone), idle.pose(at: time).rotation(bone))), 0.99999, "\(clip.name) \(bone)")
                }
            }
        }
        // 手もとを見る：頭が前へ倒れる。首をかしげる：頭が横へ傾く
        XCTAssertGreaterThan(try XCTUnwrap(clips.first { $0.name == "Glance" }).pose(at: 0.8).worldRotation(.head).act(SIMD3(0, 1, 0)).z, 0.15)
        XCTAssertGreaterThan(abs(try XCTUnwrap(clips.first { $0.name == "Tilt" }).pose(at: 1).worldRotation(.head).act(SIMD3(0, 1, 0)).x), 0.05)

        // 予定表：話しているあいだは、この 3 本を順不同で。動画の最後に、あいさつは付けない
        let count = Int(40 * VoiceLevels.rate)
        let values = (0..<count).map { i -> Float in (8.0...30.0).contains(Double(i) / VoiceLevels.rate) ? 0.2 : 0.001 }
        let track = AvatarTrack(levels: VoiceLevels(values: values), duration: 40, sensitivity: 0.5, captions: [])
        let plan = try XCTUnwrap(AvatarMotionPlan(clips: clips, track: track, duration: 40))
        XCTAssertEqual(Set(plan.schedule.map(\.name)), ["Nod", "Tilt", "Glance"])
        XCTAssertFalse(plan.schedule.contains { $0.start > 31 })
        XCTAssertNil(plan.clipName(at: 38.5))
        XCTAssertEqual(try XCTUnwrap(plan.pose(at: 38.5)), idle.pose(at: 38.5 - 6 * idle.duration))
    }
}

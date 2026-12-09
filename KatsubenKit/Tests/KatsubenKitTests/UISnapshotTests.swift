import AppKit
import SwiftUI
import XCTest
@testable import KatsubenKit

/// 編集画面を日本語と英語で画像に描き出す。文言の収まりを目で確かめるためのもの。
/// KATSUBEN_TEST_UI=1 と KATSUBEN_TEST_OUT（出力先）を入れたときだけ動く
@MainActor
final class UISnapshotTests: XCTestCase {
    /// プレビューの上のクリックとドラッグの位置は、プレビューの左上から測る。
    /// 縦長のプレビューは左右の余白が大きいので、親の左上から測ると大きくずれる
    func testPreviewHitLayerPosition() throws {
        guard ProcessInfo.processInfo.environment["KATSUBEN_TEST_UI"] == "1" else {
            throw XCTSkip("KATSUBEN_TEST_UI が無い")
        }
        final class Record {
            var tap: CGPoint?
            var start: CGPoint?
            var translation: CGSize = .zero
            var ended = false
        }
        // 600×400 の中の、左から 220、上から 20 にある 160×360（縦長）
        let rect = CGRect(x: 220, y: 20, width: 160, height: 360)
        let record = Record()
        let view = ZStack {
            Color.white
            PreviewHitLayer(rect: rect, onTap: { record.tap = $0 }, onDrag: { start, translation in
                record.start = start
                record.translation = translation
            }, onDragEnd: { record.ended = true })
        }
        .frame(width: 600, height: 400)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        let window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        /// 親の左上を原点にした位置で、マウスの操作を送る
        func send(_ type: NSEvent.EventType, _ p: CGPoint) throws {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: p.x, y: 400 - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
        }
        // プレビューの中の、左から 40、上から 90 を押す
        let p = CGPoint(x: rect.minX + 40, y: rect.minY + 90)
        try send(.leftMouseDown, p)
        try send(.leftMouseUp, p)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let tap = try XCTUnwrap(record.tap)
        XCTAssertEqual(tap.x, 40.0 / 160, accuracy: 1e-6)
        XCTAssertEqual(tap.y, 90.0 / 360, accuracy: 1e-6)

        // 同じ位置から、右へ 30 ドラッグする
        try send(.leftMouseDown, p)
        for i in 1...6 { try send(.leftMouseDragged, CGPoint(x: p.x + CGFloat(i) * 5, y: p.y)) }
        try send(.leftMouseUp, CGPoint(x: p.x + 30, y: p.y))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let start = try XCTUnwrap(record.start)
        XCTAssertEqual(start.x, 40.0 / 160, accuracy: 1e-6)
        XCTAssertEqual(start.y, 90.0 / 360, accuracy: 1e-6)
        XCTAssertEqual(record.translation.width, 30, accuracy: 1e-6)
        XCTAssertEqual(record.translation.height, 0, accuracy: 1e-6)
        XCTAssertTrue(record.ended)

        // プレビューの外（左の余白）を押しても、何も起きない
        record.tap = nil
        try send(.leftMouseDown, CGPoint(x: 100, y: 200))
        try send(.leftMouseUp, CGPoint(x: 100, y: 200))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertNil(record.tap)
    }

    func testEditorSnapshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KATSUBEN_TEST_UI"] == "1", let outPath = env["KATSUBEN_TEST_OUT"] else {
            throw XCTSkip("KATSUBEN_TEST_UI と KATSUBEN_TEST_OUT が無い")
        }
        let out = URL(fileURLWithPath: outPath)
        let dir = out.appendingPathComponent("snapshot.katsuben", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var manifest = ProjectManifest()
        manifest.name = "snapshot"
        manifest.media.width = 1600
        manifest.media.height = 1000
        manifest.media.duration = 20
        manifest.media.cameraFile = "camera.mov"
        manifest.media.hasSystemAudio = true
        manifest.camera.shape = .cutout
        manifest.captions.segments = [CaptionSegment(start: 1, end: 3, text: "Katsuben")]
        manifest.zoom.segments = [ZoomSegment(start: 5, end: 8, scale: 2, centerX: 0.5, centerY: 0.5, auto: false)]
        // 4・8・11・13・15 で分割、8〜11 を削除（空白になる）、13〜15 を 4 倍速
        for t in [4.0, 8.0, 11.0, 13.0, 15.0] { XCTAssertTrue(manifest.splitTimeline(at: t)) }
        XCTAssertTrue(manifest.deleteTimelineItem(try XCTUnwrap(manifest.timelineItem(at: 9)).item.id))
        manifest.setTimelineRate(4, for: try XCTUnwrap(manifest.timelineItem(at: 14)).item.id)
        let project = Project(url: dir, manifest: manifest, events: RecordedEvents())

        let before = LanguageSettings.current
        defer { LanguageSettings.shared.override(before) }

        for language in [Language.ja, .en] {
            LanguageSettings.shared.override(language)
            let model = EditorModel(project: project)
            // 4〜8 のクリップを選択した状態
            model.selectItem(at: 5)
            XCTAssertEqual(model.selectedItem?.sourceStart, 4)
            XCTAssertEqual(model.selectedItem?.sourceEnd, 8)

            let editor = EditorView(model: model)
                .environmentObject(AppModel.shared)
                .frame(width: 1280, height: 760)
            try snapshot(editor, size: CGSize(width: 1280, height: 760), to: out.appendingPathComponent("ui-editor-\(language.rawValue).png"))

            let tabs: [InspectorView.Tab] = [.zoom, .input, .camera]
            let strip = HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    InspectorView(model: model, tab: tab).frame(width: 330)
                }
            }
            .frame(width: 990, height: 900)
            try snapshot(strip, size: CGSize(width: 990, height: 900), to: out.appendingPathComponent("ui-inspector-a-\(language.rawValue).png"))

            // 字幕を選択した状態（字幕タブに、選択中の字幕の欄が出る）
            model.selectCaption(manifest.captions.segments[0].id)
            XCTAssertNil(model.selectedItem)
            let tabs2: [InspectorView.Tab] = [.captions, .voice]
            let strip2 = HStack(alignment: .top, spacing: 0) {
                ForEach(tabs2, id: \.self) { tab in
                    InspectorView(model: model, tab: tab).frame(width: 330)
                }
                SettingsView()
                    .environmentObject(LanguageSettings.shared)
                    .frame(width: 440)
            }
            .frame(width: 1100, height: 900)
            try snapshot(strip2, size: CGSize(width: 1100, height: 900), to: out.appendingPathComponent("ui-inspector-b-\(language.rawValue).png"))

            // 音声エンジンを AquesTalk にした状態（プリセットの欄と、利用条件の注意が出る）
            model.manifest.voice.engine = .aquestalk
            let aquestalk = InspectorView(model: model, tab: .voice).frame(width: 330, height: 900)
            try snapshot(aquestalk, size: CGSize(width: 330, height: 900), to: out.appendingPathComponent("ui-voice-aquestalk-\(language.rawValue).png"))
            model.manifest.voice.engine = .voicevox

            // アバターを表示した状態（キャラ素材、3D モデル）。素材を選ぶ前の画面も出す
            model.manifest.avatar.enabled = true
            model.manifest.avatar.kind = .character
            let unset = InspectorView(model: model, tab: .camera).frame(width: 330)
            try snapshot(unset.frame(height: 900), size: CGSize(width: 330, height: 900), to: out.appendingPathComponent("ui-avatar-unset-\(language.rawValue).png"))
            // キャラ素材は、実物のフォルダを指定したときだけ（別の場所を素材置き場にして読み込む）
            if let path = ProcessInfo.processInfo.environment["KATSUBEN_TEST_CHARACTER"] {
                let library = out.appendingPathComponent("ui-characters", isDirectory: true)
                setenv("KATSUBEN_CHARACTERS", library.path, 1)
                let name = try AvatarCharacterLibrary.importFolder(URL(fileURLWithPath: path))
                model.refreshAvatarCharacters()
                model.selectAvatarCharacter(name)
                let character = InspectorView(model: model, tab: .camera).frame(width: 330)
                try snapshot(character.frame(height: 1560), size: CGSize(width: 330, height: 1560), to: out.appendingPathComponent("ui-avatar-character-\(language.rawValue).png"))
                let sheet = ExportSheet(model: model)
                try snapshot(sheet.frame(height: 620), size: CGSize(width: 460, height: 620), to: out.appendingPathComponent("ui-export-character-\(language.rawValue).png"))
            }
            model.manifest.avatar.kind = .vrm
            model.manifest.avatar.model = Project.avatarModelFileName
            model.manifest.avatar.credit = "Sample by Example Studio / VRM Public License 1.0 (https://vrm.dev/licenses/1.0/)"
            model.avatarModelInfo = AvatarModelInfo(
                name: "Sample", format: "VRM 1.0",
                terms: [
                    .init(label: L("作者", "Author"), value: "Example Studio"),
                    .init(label: L("アバターとして使用できる人", "Who May Use as Avatar"), value: L("全員", "Everyone")),
                    .init(label: L("商用利用", "Commercial Use"), value: L("個人の営利まで", "Personal Profit Allowed")),
                    .init(label: L("クレジット表記", "Credit"), value: L("必要", "Required")),
                ],
                links: [URL(string: "https://vrm.dev/licenses/1.0/")!]
            )
            // アニメーションは自動
            model.manifest.avatar.motionMode = .auto
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let automatic = InspectorView(model: model, tab: .camera).frame(width: 330)
            try snapshot(automatic.frame(height: 1300), size: CGSize(width: 330, height: 1300), to: out.appendingPathComponent("ui-avatar-vrm-auto-\(language.rawValue).png"))
            // モードをキーボードとゲームコントローラーにした状態（説明と、表示範囲の注意が出る）
            model.manifest.avatar.activity = .keyboard
            model.manifest.avatar.zoom = 0.8
            let keyboard = InspectorView(model: model, tab: .camera).frame(width: 330)
            try snapshot(keyboard.frame(height: 1560), size: CGSize(width: 330, height: 1560), to: out.appendingPathComponent("ui-avatar-vrm-keyboard-\(language.rawValue).png"))
            model.manifest.avatar.activity = .controller
            model.manifest.avatar.zoom = AvatarSettings().zoom
            model.manifest.avatar.propOffset = AvatarPropOffset(x: 0.2, y: -0.35, z: 0, size: 1.3)
            let controller = InspectorView(model: model, tab: .camera).frame(width: 330)
            try snapshot(controller.frame(height: 1560), size: CGSize(width: 330, height: 1560), to: out.appendingPathComponent("ui-avatar-vrm-controller-\(language.rawValue).png"))
            model.manifest.avatar.controllerOffset = AvatarPropOffset()
            model.manifest.avatar.activity = .standard
            // アニメーションは、カメラ映像から（この録画にはカメラ映像のファイルが無いので、その注意も出る）
            model.manifest.avatar.motionMode = .camera
            let vrm = InspectorView(model: model, tab: .camera).frame(width: 330)
            try snapshot(vrm.frame(height: 1300), size: CGSize(width: 330, height: 1300), to: out.appendingPathComponent("ui-avatar-vrm-\(language.rawValue).png"))
            let sheet = ExportSheet(model: model)
            try snapshot(sheet.frame(height: 620), size: CGSize(width: 460, height: 620), to: out.appendingPathComponent("ui-export-vrm-\(language.rawValue).png"))

            // 体のアニメーションを確認する画面。アプリに入っているサンプルのモデルで映す
            if let sample = AvatarSample.available.first {
                model.useAvatarSample(sample)
                let limit = Date().addingTimeInterval(20)
                while model.avatarModelSource == nil, Date() < limit {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                }
                XCTAssertNotNil(model.avatarModelSource, "サンプルのモデルを読み込める")
                XCTAssertEqual(model.avatarMotionEntries.count, 6)
                try snapshot(AvatarMotionBrowser(model: model), size: CGSize(width: 760, height: 600), wait: 2.5, to: out.appendingPathComponent("ui-animations-\(language.rawValue).png"))
            }
        }
    }

    /// 録画開始のカウントダウンを画像に描き出す（動きの終わった状態）
    func testCountdownSnapshot() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KATSUBEN_TEST_UI"] == "1", let outPath = env["KATSUBEN_TEST_OUT"] else {
            throw XCTSkip("KATSUBEN_TEST_UI と KATSUBEN_TEST_OUT が無い")
        }
        let side = CountdownBadge.canvas
        let strip = HStack(spacing: 0) {
            ForEach([3, 2, 1], id: \.self) { CountdownBadge(number: $0, settled: true) }
        }
        .frame(width: side * 3, height: side)
        .background(Color(white: 0.75))
        try snapshot(strip, size: CGSize(width: side * 3, height: side), to: URL(fileURLWithPath: outPath).appendingPathComponent("ui-countdown.png"))

        // 丸が操作パネルへ変わる途中を、1 枚に重ねて描く
        let canvas = CGSize(width: 900, height: 520)
        let from = CGPoint(x: 450, y: 380)
        let to = CGRect(x: 450 - RecordingHUD.size.width / 2, y: 12, width: RecordingHUD.size.width, height: RecordingHUD.size.height)
        let landing = ZStack {
            // 同じ時間の間隔で並べる。緩急があるので、はじめと終わりは詰まり、中ほどは離れる
            ForEach([0.0, 0.2, 0.4, 0.6, 0.8, 1.0], id: \.self) { CountdownLandingShape(progress: $0, from: from, to: to) }
        }
        .frame(width: canvas.width, height: canvas.height)
        .background(Color(white: 0.75))
        try snapshot(landing, size: canvas, to: URL(fileURLWithPath: outPath).appendingPathComponent("ui-countdown-landing.png"))
    }

    /// カウントダウンから操作パネルへの動きの緩急（イーズイン・アウト）
    func testCountdownLandingEase() {
        XCTAssertEqual(CountdownLanding.ease(0), 0, accuracy: 1e-9)
        XCTAssertEqual(CountdownLanding.ease(0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(CountdownLanding.ease(1), 1, accuracy: 1e-9)
        // 範囲の外は、端の値になる
        XCTAssertEqual(CountdownLanding.ease(-1), 0, accuracy: 1e-9)
        XCTAssertEqual(CountdownLanding.ease(2), 1, accuracy: 1e-9)
        // はじめと終わりの 2 割では、ほとんど進まない。中ほどの 2 割で大きく進む
        let head = CountdownLanding.ease(0.2)
        let middle = CountdownLanding.ease(0.6) - CountdownLanding.ease(0.4)
        let tail = 1 - CountdownLanding.ease(0.8)
        XCTAssertLessThan(head, 0.05)
        XCTAssertLessThan(tail, 0.05)
        XCTAssertGreaterThan(middle, 0.45)
        XCTAssertEqual(head, tail, accuracy: 1e-9, "動き出しと止まり方は対称")
        // 戻ることはない
        var last: CGFloat = 0
        for i in 0...100 {
            let v = CountdownLanding.ease(CGFloat(i) / 100)
            XCTAssertGreaterThanOrEqual(v, last)
            last = v
        }
    }

    /// カウントダウンと操作パネルを置く場所の計算
    func testCountdownPlacement() {
        // 2 枚目の画面（主画面の右）にあるウィンドウ。画面の座標は左下原点
        let screen = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
        let visible = CGRect(x: 1920, y: 0, width: 2560, height: 1415)
        var place = CountdownPlacement(target: CGRect(x: 2200, y: 300, width: 1000, height: 600), screenFrame: screen, visibleFrame: visible)
        // 丸は録画対象の中央
        XCTAssertEqual(place.center, CGPoint(x: 2700, y: 600))
        // 操作パネルは、その画面の上端の中央
        XCTAssertEqual(place.hudFrame, CGRect(x: 1920 + 1280 - 125, y: 1415 - 52 - 12, width: 250, height: 52))
        // 画面を覆うパネルの中では、左上が原点
        XCTAssertEqual(place.local(place.center), CGPoint(x: 780, y: 840))
        XCTAssertEqual(place.local(place.hudFrame), CGRect(x: 1155, y: 37, width: 250, height: 52))
        // 画面そのものを録るときは、画面の中央
        place = CountdownPlacement(target: screen, screenFrame: screen, visibleFrame: visible)
        XCTAssertEqual(place.center, CGPoint(x: 3200, y: 720))
        // 対象が画面の端からはみ出していても、丸は画面の中に出す
        place = CountdownPlacement(target: CGRect(x: 4300, y: -200, width: 400, height: 300), screenFrame: screen, visibleFrame: visible)
        XCTAssertEqual(place.center, CGPoint(x: 1920 + 2560 - 180, y: 180))
    }

    /// 録画前の画面の、収録の設定。プルダウンの幅と左端がそろっているかを見る
    func testRecordingOptionsSnapshot() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KATSUBEN_TEST_UI"] == "1", let outPath = env["KATSUBEN_TEST_OUT"] else {
            throw XCTSkip("KATSUBEN_TEST_UI と KATSUBEN_TEST_OUT が無い")
        }
        let before = LanguageSettings.current
        defer { LanguageSettings.shared.override(before) }

        let microphones = [CaptureDevice(id: "a", name: "Blue Snowball"), CaptureDevice(id: "b", name: "MacBook Pro のマイク")]
        // 幅に収まらない名前は、末尾を省略する
        let cameras = [CaptureDevice(id: "c", name: "Anker PowerConf C200"), CaptureDevice(id: "d", name: "とても長い名前の外付けカメラ（USB 接続・広角）")]
        for language in [Language.ja, .en] {
            LanguageSettings.shared.override(language)
            func grid(camera: String, keyMode: KeyRecordMode, needsPermission: Bool) -> some View {
                RecordingOptionsGrid(
                    micID: .constant("a"), cameraID: .constant(camera), keyMode: .constant(keyMode), fps: .constant(60),
                    systemAudio: .constant(true), showsCursor: .constant(true),
                    microphones: microphones, cameras: cameras,
                    needsInputPermission: needsPermission, requestInputPermission: {}
                )
            }
            let view = VStack(alignment: .leading, spacing: 24) {
                grid(camera: "c", keyMode: .all, needsPermission: false)
                grid(camera: "d", keyMode: .shortcuts, needsPermission: true)
            }
            .padding(18)
            .frame(width: 640, height: 250, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
            try snapshot(view, size: CGSize(width: 640, height: 250), to: URL(fileURLWithPath: outPath).appendingPathComponent("ui-recording-options-\(language.rawValue).png"))
        }
    }

    /// 読み込んだ動画（マウス・キー入力の記録が無い）の編集画面と、読み込みの進行の表示を画像に描き出す
    func testImportedProjectSnapshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KATSUBEN_TEST_UI"] == "1", let outPath = env["KATSUBEN_TEST_OUT"] else {
            throw XCTSkip("KATSUBEN_TEST_UI と KATSUBEN_TEST_OUT が無い")
        }
        let out = URL(fileURLWithPath: outPath)
        let dir = out.appendingPathComponent("snapshot-imported.katsuben", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var manifest = ProjectManifest()
        manifest.name = "imported"
        manifest.media.width = 1600
        manifest.media.height = 1000
        manifest.media.duration = 20
        manifest.media.micFile = "mic.m4a"
        manifest.media.imported = true
        manifest.media.sourceTitle = "imported.mp4"
        manifest.camera.enabled = false
        let project = Project(url: dir, manifest: manifest, events: RecordedEvents())

        let before = LanguageSettings.current
        defer { LanguageSettings.shared.override(before) }
        for language in [Language.ja, .en] {
            LanguageSettings.shared.override(language)
            let model = EditorModel(project: project)
            XCTAssertTrue(model.lacksInputRecord)
            XCTAssertFalse(model.hasCursorRecord)
            // 足したズームは、はじめから中心に固定（カーソルの記録が無いので、追従できない）
            model.addZoom(at: 5)
            XCTAssertEqual(model.manifest.zoom.segments.map(\.follow), [false])
            XCTAssertNotNil(model.selectedZoomIndex)

            let tabs: [InspectorView.Tab] = [.zoom, .input, .camera, .voice]
            let strip = HStack(alignment: .top, spacing: 0) {
                ForEach(tabs, id: \.self) { tab in
                    InspectorView(model: model, tab: tab).frame(width: 330)
                }
            }
            .frame(width: 1320, height: 900)
            try snapshot(strip, size: CGSize(width: 1320, height: 900), to: out.appendingPathComponent("ui-imported-inspector-\(language.rawValue).png"))

            let sheets = VStack(spacing: 16) {
                ImportProgressView(name: "画面収録 2026-12-05 22.19.38 とても長い名前の動画ファイル.mov", progress: 0.42, cancel: {})
                    .background(Color(nsColor: .windowBackgroundColor))
                ImportProgressView(name: "broken.mp4", progress: 0, error: VideoImportError.noVideo("broken.mp4").localizedDescription, cancel: {})
                    .background(Color(nsColor: .windowBackgroundColor))
            }
            .padding(16)
            .frame(width: 420, height: 330)
            try snapshot(sheets, size: CGSize(width: 420, height: 330), to: out.appendingPathComponent("ui-import-progress-\(language.rawValue).png"))
            model.close()
        }
    }

    private func snapshot<V: View>(_ view: V, size: CGSize, wait: TimeInterval = 0.4, to url: URL) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        window.contentView = nil
    }
}

import AppKit
import SwiftUI
import XCTest
@testable import KatsubenKit

/// 編集画面を日本語と英語で画像に描き出す。文言の収まりを目で確かめるためのもの。
/// KATSUBEN_TEST_UI=1 と KATSUBEN_TEST_OUT（出力先）を入れたときだけ動く
@MainActor
final class UISnapshotTests: XCTestCase {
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

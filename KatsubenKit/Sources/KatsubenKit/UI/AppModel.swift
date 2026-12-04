import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// アプリ全体の状態。録画画面と編集画面を切り替える
@MainActor
public final class AppModel: ObservableObject {
    @Published var editor: EditorModel?
    @Published var recents: [URL] = ProjectStore.recentProjects()
    @Published var errorMessage: String?
    @Published var showLicenses = false
    let recorder = RecorderModel()

    /// アプリに 1 つだけ。シーンが作り直されても状態が消えないよう、ここで持つ
    public static let shared = AppModel()

    private init() {
        recorder.onFinished = { [weak self] url in
            self?.open(url)
        }
    }

    func open(_ url: URL) {
        do {
            let project = try ProjectStore.load(url)
            editor?.close()
            recorder.suspendCamera()
            let model = EditorModel(project: project)
            editor = model
            ProjectStore.noteRecent(url)
            recents = ProjectStore.recentProjects()
            Task { await model.load() }
        } catch {
            errorMessage = "開けなかった: \(error.localizedDescription)"
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = ProjectStore.defaultDirectory
        panel.message = "Katsuben のプロジェクト（.katsuben）を選ぶ"
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        }
    }

    func closeEditor() {
        editor?.close()
        editor = nil
        recents = ProjectStore.recentProjects()
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Group {
            if let editor = app.editor {
                EditorView(model: editor)
                    .id(editor.url)
            } else {
                HomeView(model: app.recorder)
            }
        }
        .frame(minWidth: 980, minHeight: 640)
        .alert("問題", isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: {
            Text(app.errorMessage ?? "")
        }
        .alert("問題", isPresented: Binding(get: { app.recorder.errorMessage != nil }, set: { if !$0 { app.recorder.errorMessage = nil } })) {
            Button("OK") { app.recorder.errorMessage = nil }
        } message: {
            Text(app.recorder.errorMessage ?? "")
        }
        .sheet(isPresented: $app.showLicenses) { LicensesView() }
        .onOpenURL { url in
            if url.isFileURL { app.open(url) }
        }
    }
}

/// アプリのウィンドウとメニュー。App ターゲットの @main から使う
public struct KatsubenScene: Scene {
    @ObservedObject private var app = AppModel.shared

    public init() {}

    public var body: some Scene {
        Window("Katsuben", id: "main") {
            RootView()
                .environmentObject(app)
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("ライセンスと謝辞…") { app.showLicenses = true }
            }
            CommandGroup(replacing: .newItem) {
                Button("新しい録画") { app.closeEditor() }
                    .keyboardShortcut("n")
                    .disabled(app.editor == nil)
                Button("プロジェクトを開く…") { app.openPanel() }
                    .keyboardShortcut("o")
                Divider()
                Button("録画を停止") { Task { await app.recorder.stop() } }
                    .keyboardShortcut(".")
            }
            CommandGroup(replacing: .saveItem) {
                Button("保存") { app.editor?.saveNow() }
                    .keyboardShortcut("s")
                    .disabled(app.editor == nil)
                Button("書き出す…") { app.editor?.showExport = true }
                    .keyboardShortcut("e")
                    .disabled(app.editor == nil)
            }
        }
    }
}

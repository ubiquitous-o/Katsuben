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
    /// 動画の読み込みの進行（0...1）。読み込んでいないあいだは nil
    @Published var importProgress: Double?
    /// 読み込んでいる動画のファイル名
    @Published private(set) var importName = ""
    /// 読み込みに失敗した理由。進行の表示の中で、そのまま見せる
    @Published var importError: String?
    private var importTask: Task<Void, Never>?
    let recorder = RecorderModel()

    /// アプリに 1 つだけ。シーンが作り直されても状態が消えないよう、ここで持つ
    public static let shared = AppModel()

    private init() {
        recorder.onFinished = { [weak self] url in
            self?.open(url)
        }
    }

    func open(_ url: URL) {
        // プロジェクトの入ったフォルダを選んだとき：中のプロジェクトを一覧に加えて、一覧を表示する
        if !FileManager.default.fileExists(atPath: url.appendingPathComponent(Project.manifestName).path) {
            let found = ProjectStore.projects(in: url)
            if !found.isEmpty {
                ProjectStore.noteRecent(contentsOf: found)
                closeEditor()
                return
            }
        }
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
            errorMessage = L("プロジェクトを開けませんでした: \(error.localizedDescription)", "Could not open the project: \(error.localizedDescription)")
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = ProjectStore.defaultDirectory
        panel.message = L("Katsuben プロジェクト（.katsuben）、またはプロジェクトの入ったフォルダを選択してください", "Select a Katsuben project (.katsuben) or a folder that contains projects")
        if panel.runModal() == .OK, let url = panel.url {
            open(url)
        }
    }

    // MARK: 動画の読み込み

    /// 動画ファイルを選んで、プロジェクトとして読み込む
    func importPanel() {
        guard importTask == nil else { return }
        guard !recorder.session.isRecording else {
            errorMessage = L("録画中は、動画を読み込めません。", "Videos cannot be imported while recording.")
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = VideoImporter.contentTypes
        panel.message = L("読み込む動画ファイル（.mov、.mp4）を選択してください。動画はプロジェクトの中にコピーされ、元のファイルは変更されません", "Select a video file (.mov or .mp4) to import. The video is copied into the project, and the original file is not changed")
        panel.prompt = L("読み込む", "Import")
        if panel.runModal() == .OK, let url = panel.url {
            importVideo(url)
        }
    }

    /// 動画ファイルから新しいプロジェクトを作り、編集画面で開く
    func importVideo(_ url: URL) {
        guard importTask == nil else { return }
        importName = url.lastPathComponent
        importError = nil
        importProgress = 0
        importTask = Task { [weak self] in
            do {
                let project = try await VideoImporter.importVideo(from: url) { value in
                    Task { @MainActor in
                        // 終わったあとに届いた値は使わない。進行は戻さない
                        guard let self, let current = self.importProgress else { return }
                        self.importProgress = max(current, value)
                    }
                }
                self?.finishImport()
                self?.open(project)
            } catch is CancellationError {
                self?.finishImport()
            } catch {
                // 進行の表示を閉じてから別の表示を出すと、出ないことがある。同じ表示の中で理由を見せる
                self?.importError = error.localizedDescription
                self?.finishImport()
            }
        }
    }

    /// 読み込みを途中でやめる。作りかけのプロジェクトは残らない
    func cancelImport() {
        importTask?.cancel()
    }

    private func finishImport() {
        importTask = nil
        importProgress = nil
    }

    /// 取り消す・やり直す。文字の入力中は入力欄のものを、それ以外は編集内容を対象にする
    func undoRedo(redo: Bool) {
        if NSApp.keyWindow?.firstResponder is NSText || editor == nil {
            NSApp.sendAction(Selector((redo ? "redo:" : "undo:")), to: nil, from: nil)
        } else if redo {
            editor?.redo()
        } else {
            editor?.undo()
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
    @EnvironmentObject private var language: LanguageSettings

    var body: some View {
        Group {
            if let editor = app.editor {
                EditorView(model: editor)
                    .id(editor.url)
            } else {
                HomeView(model: app.recorder)
            }
        }
        // 表示言語を切り替えたら、画面全体を作り直して新しい言語で表示する
        .id(language.resolved)
        .onChange(of: language.resolved) { _, _ in app.editor?.refreshLabels() }
        .environment(\.locale, Locale(identifier: language.resolved.rawValue))
        .frame(minWidth: 980, minHeight: 640)
        .alert(L("エラー", "Error"), isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: {
            Text(app.errorMessage ?? "")
        }
        .alert(L("エラー", "Error"), isPresented: Binding(get: { app.recorder.errorMessage != nil }, set: { if !$0 { app.recorder.errorMessage = nil } })) {
            Button("OK") { app.recorder.errorMessage = nil }
        } message: {
            Text(app.recorder.errorMessage ?? "")
        }
        .sheet(isPresented: $app.showLicenses) { LicensesView() }
        .sheet(isPresented: Binding(get: { app.importProgress != nil || app.importError != nil }, set: { _ in })) {
            ImportProgressView(
                name: app.importName, progress: app.importProgress ?? 0, error: app.importError,
                cancel: { app.cancelImport() }, dismiss: { app.importError = nil }
            )
        }
        .onOpenURL { url in
            // Finder などから渡されるのは .katsuben のプロジェクトだけ
            if url.isFileURL, url.pathExtension.lowercased() == Project.fileExtension { app.open(url) }
        }
    }
}

/// アプリのウィンドウとメニュー。App ターゲットの @main から使う
public struct KatsubenScene: Scene {
    @ObservedObject private var app = AppModel.shared
    @ObservedObject private var language = LanguageSettings.shared

    public init() {}

    public var body: some Scene {
        Window("Katsuben", id: "main") {
            RootView()
                .environmentObject(app)
                .environmentObject(language)
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(L("ライセンスと謝辞…", "Licenses and Acknowledgments…")) { app.showLicenses = true }
            }
            CommandGroup(replacing: .newItem) {
                Button(L("新規録画", "New Recording")) { app.closeEditor() }
                    .keyboardShortcut("n")
                    .disabled(app.editor == nil)
                Button(L("プロジェクトを開く…", "Open Project…")) { app.openPanel() }
                    .keyboardShortcut("o")
                Button(L("動画を読み込む…", "Import Video…")) { app.importPanel() }
                    .keyboardShortcut("i")
                    .disabled(app.importProgress != nil || app.importError != nil)
                Divider()
                Button(L("録画を停止", "Stop Recording")) { Task { await app.recorder.stop() } }
                    .keyboardShortcut(".")
            }
            CommandGroup(replacing: .undoRedo) {
                Button(L("取り消す", "Undo")) { app.undoRedo(redo: false) }
                    .keyboardShortcut("z")
                Button(L("やり直す", "Redo")) { app.undoRedo(redo: true) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .saveItem) {
                Button(L("保存", "Save")) { app.editor?.saveNow() }
                    .keyboardShortcut("s")
                    .disabled(app.editor == nil)
                Button(L("書き出し…", "Export…")) { app.editor?.showExport = true }
                    .keyboardShortcut("e")
                    .disabled(app.editor == nil)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(language)
                .id(language.resolved)
        }
    }
}

/// 動画の読み込みの進行。読み込みが終わるまで、ウィンドウの上に出す
struct ImportProgressView: View {
    let name: String
    let progress: Double
    /// 失敗した理由。失敗していなければ nil
    var error: String?
    let cancel: () -> Void
    var dismiss: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error {
                Text(L("動画を読み込めませんでした", "Could Not Import the Video")).font(.headline)
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("OK", action: dismiss)
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                Text(L("動画を読み込み中…", "Importing Video…")).font(.headline)
                Text(name)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 10) {
                    ProgressView(value: min(max(progress, 0), 1))
                    Text(percent(min(max(progress, 0), 1)))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                HStack {
                    Spacer()
                    Button(L("キャンセル", "Cancel"), role: .cancel, action: cancel)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 380)
        .interactiveDismissDisabled()
    }
}

/// 設定ウィンドウ（⌘,）
struct SettingsView: View {
    @EnvironmentObject private var language: LanguageSettings

    var body: some View {
        Form {
            Picker(L("表示言語", "Language"), selection: Binding(get: { language.choice }, set: { language.select($0) })) {
                ForEach(AppLanguage.allCases) { Text($0.label).tag($0) }
            }
            Text(L(
                "アプリ内の表示はすぐに切り替わります。メニューバーの標準項目と保存ダイアログは、アプリの再起動後に切り替わります。",
                "The app's interface switches immediately. Standard menu bar items and save dialogs switch after you relaunch the app."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

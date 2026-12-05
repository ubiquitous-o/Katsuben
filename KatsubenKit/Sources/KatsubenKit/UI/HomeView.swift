import SwiftUI

/// 起動時の画面。録画対象と入力を選んで録画を始める。左は最近のプロジェクト
struct HomeView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var model: RecorderModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 230)
            Divider()
            VStack(spacing: 0) {
                sourcePicker
                Divider()
                options
            }
        }
        .task { await model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // システム設定で権限を変えて戻ってきたときに反映する
            if !model.session.isRecording, !model.isBusy {
                Task { await model.refresh() }
            }
        }
    }

    // MARK: 最近のプロジェクト

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("最近使ったプロジェクト", "Recent Projects"))
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            if app.recents.isEmpty {
                Text(L("プロジェクトはありません。録画するか、動画を読み込むと、ここに表示されます。", "No projects yet. Recordings and imported videos appear here."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                Spacer()
            } else {
                List(app.recents, id: \.self) { url in
                    Button {
                        app.open(url)
                    } label: {
                        Label(url.deletingPathExtension().lastPathComponent, systemImage: "film")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.sidebar)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    app.openPanel()
                } label: {
                    Label(L("プロジェクトを開く…", "Open Project…"), systemImage: "folder")
                }
                Button {
                    app.importPanel()
                } label: {
                    Label(L("動画を読み込む…", "Import Video…"), systemImage: "square.and.arrow.down")
                }
                .help(L("ほかのアプリで録画した動画（.mov、.mp4）から、プロジェクトを作成します", "Creates a project from a video (.mov or .mp4) recorded with another app"))
                .disabled(app.importProgress != nil)
            }
            .buttonStyle(.borderless)
            .padding(12)
        }
    }

    // MARK: 録画対象

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("新規録画", "New Recording")).font(.title2.bold())
                Spacer()
                Picker("", selection: $model.tab) {
                    ForEach(RecorderModel.SourceTab.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L("一覧を更新", "Refresh"))
                .disabled(model.isLoading)
            }

            if !model.screenGranted {
                permissionNotice(
                    L("画面収録が許可されていません", "Screen recording is not allowed"),
                    detail: L("システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で Katsuben を許可し、アプリを再起動してください。", "Allow Katsuben in System Settings > Privacy & Security > Screen & System Audio Recording, then relaunch the app."),
                    button: L("設定を開く", "Open Settings")
                ) {
                    Permissions.requestScreenRecording()
                    Permissions.openSettings(.screen)
                }
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 14)], spacing: 14) {
                    ForEach(model.sources) { source in
                        SourceCard(source: source, image: model.thumbnails[source.id], selected: model.selectedID == source.id)
                            .onTapGesture { model.selectedID = source.id }
                    }
                }
                .padding(2)
                if model.sources.isEmpty, model.screenGranted, !model.isLoading {
                    Text(model.tab == .window ? L("録画可能なウィンドウがありません。", "No recordable windows found.") : L("ディスプレイが見つかりません。", "No displays found."))
                        .foregroundStyle(.secondary)
                        .padding(.top, 40)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func permissionNotice(_ title: String, detail: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(button, action: action)
        }
        .padding(10)
        .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: 入力の設定

    private var options: some View {
        HStack(alignment: .center, spacing: 18) {
            if !model.cameraID.isEmpty {
                CameraPreview(session: model.camera.session)
                    .frame(width: 96, height: 96)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 2))
                    .scaleEffect(x: -1, y: 1)
            }

            RecordingOptionsGrid(
                micID: $model.micID,
                cameraID: $model.cameraID,
                keyMode: $model.keyMode,
                fps: $model.fps,
                systemAudio: $model.systemAudio,
                showsCursor: $model.showsCursor,
                microphones: model.microphones,
                cameras: model.cameras,
                needsInputPermission: model.keyMode != .none && !model.inputGranted,
                requestInputPermission: {
                    Permissions.requestInputMonitoring()
                    Permissions.openSettings(.input)
                }
            )

            Spacer()

            Button {
                Task { await model.start() }

            } label: {
                Label(L("録画を開始", "Start Recording"), systemImage: "record.circle")
                    .font(.title3.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(model.selected == nil || model.isBusy)
            .keyboardShortcut(.defaultAction)
        }
        .padding(18)
    }
}

/// 収録の設定。左の列は項目名、中の列は同じ幅のプルダウン、右の列はそのほかの設定
struct RecordingOptionsGrid: View {
    @Binding var micID: String
    @Binding var cameraID: String
    @Binding var keyMode: KeyRecordMode
    @Binding var fps: Int
    @Binding var systemAudio: Bool
    @Binding var showsCursor: Bool
    let microphones: [CaptureDevice]
    let cameras: [CaptureDevice]
    /// キー入力を記録する設定なのに、入力監視の許可が無い
    let needsInputPermission: Bool
    let requestInputPermission: () -> Void

    /// プルダウンの幅。3 つとも同じにする
    static let pickerWidth: CGFloat = 220

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                name(L("マイク", "Microphone"))
                devicePicker(L("マイク", "Microphone"), selection: $micID, devices: microphones)
                Toggle(L("システム音声を収録", "Record System Audio"), isOn: $systemAudio)
                    .padding(.leading, 8)
            }
            GridRow {
                name(L("カメラ", "Camera"))
                devicePicker(L("カメラ", "Camera"), selection: $cameraID, devices: cameras)
                Toggle(L("カーソルを表示", "Show Cursor"), isOn: $showsCursor)
                    .padding(.leading, 8)
            }
            GridRow {
                name(L("キー入力", "Keystrokes"))
                PopUpPicker(label: L("キー入力", "Keystrokes"), selection: $keyMode, items: KeyRecordMode.allCases.map { ($0, $0.label) })
                    .frame(width: Self.pickerWidth)
                    .help(L("「すべてのキー」では、入力した文字も記録され、動画に表示されます。パスワードなどを入力する録画では「ショートカットのみ」を選択してください", "All Keys also records typed text and shows it in the video. Choose Shortcuts Only when you will type passwords or other sensitive text"))
                Group {
                    if needsInputPermission {
                        Button(action: requestInputPermission) {
                            Label(L("入力監視の許可が必要です", "Input Monitoring Required"), systemImage: "exclamationmark.triangle.fill")
                        }
                        .help(L("許可がない場合、キー入力は記録されません（マウス操作は記録されます）", "Without this permission, keystrokes are not recorded (mouse activity is still recorded)"))
                    } else {
                        PopUpPicker(label: L("フレームレート", "Frame Rate"), selection: $fps, items: [(60, "60 fps"), (30, "30 fps")])
                            .fixedSize()
                    }
                }
                .padding(.leading, 8)
            }
        }
    }

    /// 項目名。右端をそろえて、プルダウンに寄せる
    private func name(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private func devicePicker(_ label: String, selection: Binding<String>, devices: [CaptureDevice]) -> some View {
        PopUpPicker(label: label, selection: selection, items: [("", L("なし", "None"))] + devices.map { ($0.id, $0.name) })
            .frame(width: Self.pickerWidth)
    }
}

private struct SourceCard: View {
    let source: CaptureSource
    let image: CGImage?
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(4)
                } else {
                    Image(systemName: source.isDisplay ? "display" : "macwindow")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                }
            }
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor : .clear, lineWidth: 3)
            )
            Text(source.title)
                .font(.callout)
                .lineLimit(1)
                .foregroundStyle(selected ? .primary : .secondary)
        }
        .contentShape(Rectangle())
    }
}

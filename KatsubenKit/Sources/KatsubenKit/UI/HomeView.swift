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
            Text("最近のプロジェクト")
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            if app.recents.isEmpty {
                Text("まだ無い。録画するとここに並ぶ")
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
            Button {
                app.openPanel()
            } label: {
                Label("プロジェクトを開く…", systemImage: "folder")
            }
            .buttonStyle(.borderless)
            .padding(12)
        }
    }

    // MARK: 録画対象

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("新しい録画").font(.title2.bold())
                Spacer()
                Picker("", selection: $model.tab) {
                    ForEach(RecorderModel.SourceTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("一覧を更新")
                .disabled(model.isLoading)
            }

            if !model.screenGranted {
                permissionNotice(
                    "画面収録が許可されていない",
                    detail: "システム設定 → プライバシーとセキュリティ → 画面収録とシステムオーディオ録音 で Katsuben を許可して、アプリを開き直して",
                    button: "設定を開く"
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
                    Text(model.tab == .window ? "録画できるウィンドウが見つからない" : "ディスプレイが見つからない")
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

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("マイク").foregroundStyle(.secondary)
                    Picker("", selection: $model.micID) {
                        Text("使わない").tag("")
                        ForEach(model.microphones) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                    Toggle("Mac の音も録る", isOn: $model.systemAudio)
                }
                GridRow {
                    Text("カメラ").foregroundStyle(.secondary)
                    Picker("", selection: $model.cameraID) {
                        Text("使わない").tag("")
                        ForEach(model.cameras) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                    Toggle("カーソルを映す", isOn: $model.showsCursor)
                }
                GridRow {
                    Text("キー入力").foregroundStyle(.secondary)
                    Picker("", selection: $model.keyMode) {
                        ForEach(KeyRecordMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                    .help("「すべてのキー」は、打った文字も記録して動画に出す。パスワードなどを打つ録画では「ショートカットのみ」にする")
                    if model.keyMode != .none, !model.inputGranted {
                        Button {
                            Permissions.requestInputMonitoring()
                            Permissions.openSettings(.input)
                        } label: {
                            Label("入力監視の許可が必要", systemImage: "exclamationmark.triangle.fill")
                        }
                        .help("許可が無いとキー入力は記録されない（マウスは記録される）")
                    } else {
                        Picker("", selection: $model.fps) {
                            Text("60 fps").tag(60)
                            Text("30 fps").tag(30)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }

            Spacer()

            Button {
                Task { await model.start() }
            } label: {
                Label("録画を開始", systemImage: "record.circle")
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

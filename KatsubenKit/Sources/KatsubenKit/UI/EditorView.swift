import AppKit
import AVFoundation
import SwiftUI

/// 編集画面。左にプレビューとタイムライン、右に設定
struct EditorView: View {
    /// プレビューの上でのドラッグ。3D モデルの絵の上から始めたものだけ、モデルの向きを変える
    private enum AvatarDrag {
        case ignored
        case turning(yaw: Double, pitch: Double, isFirst: Bool)
    }

    @State private var avatarDrag: AvatarDrag?
    @EnvironmentObject private var app: AppModel
    @ObservedObject var model: EditorModel

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                preview
                Divider()
                transport
                Divider()
                TimelineView(model: model)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .frame(minWidth: 560)
            InspectorView(model: model)
                .frame(minWidth: 300, idealWidth: 330, maxWidth: 420)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    app.closeEditor()
                } label: {
                    Label(L("新規録画", "New Recording"), systemImage: "chevron.backward")
                }
                .help(L("録画画面に戻ります（編集内容は保存されます）", "Return to the recording screen (your edits are saved)"))
            }
            ToolbarItem(placement: .principal) {
                Text(model.manifest.name).font(.headline)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showExport = true
                } label: {
                    Label(L("書き出し", "Export"), systemImage: "square.and.arrow.up")
                }
                .help(L("MP4 に書き出します（⌘E）", "Export to MP4 (⌘E)"))
            }
        }
        .sheet(isPresented: $model.showExport) {
            ExportSheet(model: model)
        }
        .alert(L("エラー", "Error"), isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: {
            Text(model.notice ?? "")
        }
        .background(EditorKeyMonitor { event in handleKey(event) })
    }

    /// 編集画面のキー操作。処理したら true
    private func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 49: // スペース
            model.togglePlay()
            return true
        case 51, 117: // Delete / Forward Delete
            model.deleteSelection()
            return true
        case 53: // Esc
            if model.tool == .razor {
                model.tool = .select
            } else {
                model.clearSelection()
            }
            return true
        default:
            break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c":
            model.tool = .razor
            return true
        case "v":
            model.tool = .select
            return true
        default:
            return false
        }
    }

    // MARK: プレビュー

    private var preview: some View {
        GeometryReader { geo in
            let canvas = model.previewCanvas
            let rect = AVMakeRect(aspectRatio: canvas, insideRect: CGRect(origin: .zero, size: geo.size).insetBy(dx: 16, dy: 16))
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if model.isReady {
                    PlayerLayerView(player: model.player)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .shadow(radius: 8, y: 3)
                    // 選択中のズームがあれば、クリックした場所を中心にする。
                    // 3D モデルのアバターの上でドラッグすると、モデルの向きを変える
                    PreviewHitLayer(rect: rect, onTap: { p in
                        guard model.selectedZoomID != nil else { return }
                        model.setZoomCenter(previewFraction: p)
                    }, onDrag: { start, translation in
                        if avatarDrag == nil {
                            // モデルの絵の上から始めたドラッグだけ受け付ける
                            guard let area = model.avatarModelPreviewRect, area.contains(start) else {
                                avatarDrag = .ignored
                                return
                            }
                            avatarDrag = .turning(yaw: model.manifest.avatar.yaw, pitch: model.manifest.avatar.pitch, isFirst: true)
                        }
                        guard case .turning(let yaw, let pitch, let isFirst) = avatarDrag, let area = model.avatarModelPreviewRect else { return }
                        let dx = translation.width / (area.width * rect.width)
                        let dy = translation.height / (area.height * rect.height)
                        model.rotateAvatarModel(from: (yaw, pitch), dx: dx, dy: dy, isFirst: isFirst)
                        avatarDrag = .turning(yaw: yaw, pitch: pitch, isFirst: false)
                    }, onDragEnd: {
                        avatarDrag = nil
                    })
                } else {
                    ProgressView(L("読み込み中…", "Loading…"))
                }
                if let busy = model.busy {
                    VStack {
                        Spacer()
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(busy).font(.callout)
                            Button(L("キャンセル", "Cancel")) { model.cancelWork() }
                                .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 14)
                    }
                }
            }
        }
        .frame(minHeight: 260)
    }

    // MARK: 再生操作

    private var transport: some View {
        HStack(spacing: 14) {
            Button {
                model.seek(to: 0)
            } label: {
                Image(systemName: "backward.end.fill")
            }
            .buttonStyle(.borderless)
            .help(L("先頭に移動", "Go to Start"))

            Button {
                model.togglePlay()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 24)
            }
            .buttonStyle(.borderless)
            .help(L("再生／一時停止（スペース）", "Play/Pause (Space)"))

            // タイムライン上の時刻と長さ（書き出す動画と同じ）
            Text("\(timecode(model.currentTime)) / \(timecode(model.duration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(L("書き出し後の再生位置 / 長さ", "Position / duration in the exported video"))

            Picker("", selection: $model.tool) {
                Image(systemName: "cursorarrow")
                    .help(L("選択ツール（V）：クリップまたは空白をクリックして選択", "Selection Tool (V): click a clip or a gap to select it"))
                    .tag(EditTool.select)
                Image(systemName: "scissors")
                    .help(L("レーザーツール（C）：クリックした位置でクリップを分割", "Razor Tool (C): click to split the clip at that point"))
                    .tag(EditTool.razor)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(L("選択ツール（V）／レーザーツール（C）", "Selection Tool (V) / Razor Tool (C)"))

            HStack(spacing: 6) {
                Button {
                    model.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless)
                .disabled(!model.canUndo)
                .help(L("取り消す（⌘Z）", "Undo (⌘Z)"))
                Button {
                    model.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .buttonStyle(.borderless)
                .disabled(!model.canRedo)
                .help(L("やり直す（⇧⌘Z）", "Redo (⇧⌘Z)"))
            }

            Spacer()

            Button {
                model.deleteSelection()
            } label: {
                Label(L("削除", "Delete"), systemImage: "trash")
            }
            .controlSize(.small)
            .disabled(!model.hasSelection)
            .help(L("選択中の項目を削除します（Delete）。クリップは空白になり、空白は詰められます", "Delete the selected item (Delete). A clip becomes a gap; a gap is closed"))

            // 選択中のクリップの再生速度
            let clip = model.selectedItem.flatMap { $0.isClip ? $0 : nil }
            Menu {
                ForEach(EditSettings.rates, id: \.self) { rate in
                    Button {
                        model.setSelectedRate(rate)
                    } label: {
                        if clip?.rate == rate {
                            Label(rateLabel(rate), systemImage: "checkmark")
                        } else {
                            Text(rateLabel(rate))
                        }
                    }
                }
            } label: {
                Label(clip.map { L("速度 \(rateLabel($0.rate))", "Speed \(rateLabel($0.rate))") } ?? L("速度", "Speed"), systemImage: "speedometer")
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(clip == nil)
            .help(L("選択中のクリップの再生速度を変更します（等速以外では無音になります）", "Change the playback speed of the selected clip (audio is muted unless the speed is ×1)"))

            Button {
                model.addZoom(at: model.currentTime)
            } label: {
                Label(L("ズームを追加", "Add Zoom"), systemImage: "plus.magnifyingglass")
            }
            .controlSize(.small)
            .help(L("再生位置にズームを追加", "Add a zoom at the playhead"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }
}

/// 編集画面のキー操作を受け取る。
/// 文字入力中、シート表示中、ほかのウィンドウが前面のとき、⌘ / ⌃ / ⌥ つきのときは素通しする
private struct EditorKeyMonitor: NSViewRepresentable {
    let handler: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.handler = handler
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.handler = handler
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stop()
    }

    final class MonitorView: NSView {
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil else { return event }
                if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return event }
                // テキスト入力中（日本語入力の変換中を含む）は、入力を優先する
                if window.firstResponder is NSText { return event }
                return self.handler?(event) == true ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

/// プレビューの上に重ねて、クリックとドラッグを受ける層。
/// 位置は、プレビュー（rect）の左上を原点、幅・高さを 1 として渡す
struct PreviewHitLayer: View {
    /// 親の中でのプレビューの位置と大きさ
    let rect: CGRect
    var onTap: (CGPoint) -> Void
    /// start はドラッグを始めた位置、translation は動いた量（ポイント）
    var onDrag: (_ start: CGPoint, _ translation: CGSize) -> Void
    var onDragEnd: () -> Void

    var body: some View {
        // ジェスチャーは .position より前に付ける。あとに付けると、位置がプレビューの左上からではなく
        // 親の左上から測られて、まわりの余白のぶんだけずれる（縦長のプレビューほど大きくずれる）
        Color.clear
            .contentShape(Rectangle())
            .frame(width: rect.width, height: rect.height)
            .gesture(SpatialTapGesture().onEnded { value in
                guard rect.width > 0, rect.height > 0 else { return }
                onTap(CGPoint(x: value.location.x / rect.width, y: value.location.y / rect.height))
            })
            .simultaneousGesture(DragGesture(minimumDistance: 3).onChanged { value in
                guard rect.width > 0, rect.height > 0 else { return }
                onDrag(CGPoint(x: value.startLocation.x / rect.width, y: value.startLocation.y / rect.height), value.translation)
            }.onEnded { _ in
                onDragEnd()
            })
            .position(x: rect.midX, y: rect.midY)
    }
}

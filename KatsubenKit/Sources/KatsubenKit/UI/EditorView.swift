import AppKit
import AVFoundation
import SwiftUI

/// 編集画面。左にプレビューとタイムライン、右に設定
struct EditorView: View {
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
                model.clearClipSelection()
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
                    // 選択中のズームがあれば、クリックした場所を中心にする
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .gesture(SpatialTapGesture().onEnded { value in
                            guard model.selectedZoomID != nil, rect.width > 0, rect.height > 0 else { return }
                            let p = CGPoint(x: (value.location.x) / rect.width, y: (value.location.y) / rect.height)
                            model.setZoomCenter(previewFraction: p)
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
                model.seek(to: model.manifest.trimStart)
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

            // 書き出した動画での時刻と長さ（トリム・削除・速度変更を反映）
            Text("\(timecode(model.timeMap.output(source: model.currentTime))) / \(timecode(model.timeMap.outputDuration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(L("書き出し後の再生位置 / 長さ", "Position / duration in the exported video"))

            Picker("", selection: $model.tool) {
                Image(systemName: "cursorarrow")
                    .help(L("選択ツール（V）：クリップをクリックして選択、ドラッグで範囲を選択", "Selection Tool (V): click a clip to select it, drag to select a range"))
                    .tag(EditTool.select)
                Image(systemName: "scissors")
                    .help(L("レーザーツール（C）：クリックした位置でクリップを分割", "Razor Tool (C): click to split the clip at that point"))
                    .tag(EditTool.razor)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(L("選択ツール（V）／レーザーツール（C）", "Selection Tool (V) / Razor Tool (C)"))

            Spacer()

            if let edit = model.selectedEdit {
                // 選択中の区間（削除・速度変更）の種類を変える
                Menu {
                    Button(L("削除", "Delete")) { model.changeSelectedEdit(rate: nil) }
                    ForEach(EditSettings.rates, id: \.self) { rate in
                        Button(L("速度 ×\(Int(rate))", "Speed ×\(Int(rate))")) { model.changeSelectedEdit(rate: rate) }
                    }
                } label: {
                    Label(edit.kind == .cut ? L("削除", "Deleted") : L("速度 \(edit.label)", "Speed \(edit.label)"), systemImage: edit.kind == .cut ? "trash" : "forward.fill")
                }
                .controlSize(.small)
                .fixedSize()
                .help(L("選択中の区間の種類を変更", "Change the type of the selected segment"))
                Button {
                    model.removeSelectedEdit()
                } label: {
                    Label(L("復元", "Restore"), systemImage: "arrow.uturn.backward")
                }
                .controlSize(.small)
                .help(L("削除・速度変更を解除し、元の映像に戻します", "Remove the deletion or speed change and restore the original footage"))
            } else {
                Button {
                    model.applyEdit(rate: nil)
                } label: {
                    Label(L("削除", "Delete"), systemImage: "trash")
                }
                .controlSize(.small)
                .disabled(model.selection == nil)
                .help(L("選択中のクリップまたは範囲を削除し、前後を詰めます（Delete）", "Delete the selected clip or range and close the gap (Delete)"))
                Menu {
                    ForEach(EditSettings.rates, id: \.self) { rate in
                        Button("×\(Int(rate))") { model.applyEdit(rate: rate) }
                    }
                } label: {
                    Label(L("速度変更", "Speed"), systemImage: "forward.fill")
                }
                .controlSize(.small)
                .fixedSize()
                .disabled(model.selection == nil)
                .help(L("選択中のクリップまたは範囲の再生速度を上げます（その区間は無音になります）", "Speed up the selected clip or range (audio is muted in that segment)"))
            }
            Menu {
                Button(L("再生位置を開始点に設定", "Set Start to Playhead")) { model.trimStartHere() }
                Button(L("再生位置を終了点に設定", "Set End to Playhead")) { model.trimEndHere() }
                Divider()
                Button(L("トリムを解除", "Clear Trim")) { model.manifest.trim = TrimSettings() }
            } label: {
                Label(L("トリム", "Trim"), systemImage: "timeline.selection")
            }
            .controlSize(.small)
            .fixedSize()
            .help(L("書き出し範囲の開始点・終了点を設定します。タイムラインのハンドルでも変更できます", "Set the start and end of the export range. You can also drag the handles in the timeline"))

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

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
                    Label("新しい録画", systemImage: "chevron.backward")
                }
                .help("録画画面へ戻る（編集内容は保存される）")
            }
            ToolbarItem(placement: .principal) {
                Text(model.manifest.name).font(.headline)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showExport = true
                } label: {
                    Label("書き出す", systemImage: "square.and.arrow.up")
                }
                .help("MP4 に書き出す（⌘E）")
            }
        }
        .sheet(isPresented: $model.showExport) {
            ExportSheet(model: model)
        }
        .alert("問題", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: {
            Text(model.notice ?? "")
        }
        .onDeleteCommand { model.deleteSelection() }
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
                    ProgressView("読み込み中")
                }
                if let busy = model.busy {
                    VStack {
                        Spacer()
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(busy).font(.callout)
                            Button("中止") { model.cancelWork() }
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
            .help("先頭へ")

            Button {
                model.togglePlay()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 24)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.space, modifiers: [])
            .help("再生 / 停止（スペース）")

            // 書き出した動画での時刻と長さ（トリム・カット・早送りを反映）
            Text("\(timecode(model.timeMap.output(source: model.currentTime))) / \(timecode(model.timeMap.outputDuration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .help("書き出した動画での位置 / 長さ")

            Spacer()

            if let edit = model.selectedEdit {
                // 選んでいるカット・早送りの区間を変える
                Menu {
                    Button("カット") { model.changeSelectedEdit(rate: nil) }
                    ForEach(EditSettings.rates, id: \.self) { rate in
                        Button("早送り ×\(Int(rate))") { model.changeSelectedEdit(rate: rate) }
                    }
                } label: {
                    Label(edit.kind == .cut ? "カット" : "早送り \(edit.label)", systemImage: edit.kind == .cut ? "scissors" : "forward.fill")
                }
                .controlSize(.small)
                .fixedSize()
                .help("この区間の種類を変える")
                Button {
                    model.removeSelectedEdit()
                } label: {
                    Label("元に戻す", systemImage: "arrow.uturn.backward")
                }
                .controlSize(.small)
                .help("このカット・早送りをやめて、元の映像に戻す（Delete）")
            } else {
                Button {
                    model.applyEdit(rate: nil)
                } label: {
                    Label("カット", systemImage: "scissors")
                }
                .controlSize(.small)
                .disabled(model.selection == nil)
                .help("選んだ範囲を取り除く。範囲は、タイムラインの「映像」の行をドラッグして選ぶ")
                Menu {
                    ForEach(EditSettings.rates, id: \.self) { rate in
                        Button("×\(Int(rate))") { model.applyEdit(rate: rate) }
                    }
                } label: {
                    Label("早送り", systemImage: "forward.fill")
                }
                .controlSize(.small)
                .fixedSize()
                .disabled(model.selection == nil)
                .help("選んだ範囲を速くする（その間、音は消える）。範囲は、タイムラインの「映像」の行をドラッグして選ぶ")
            }
            Menu {
                Button("ここから始める") { model.trimStartHere() }
                Button("ここで終わる") { model.trimEndHere() }
                Divider()
                Button("トリムをやめる") { model.manifest.trim = TrimSettings() }
            } label: {
                Label("トリム", systemImage: "timeline.selection")
            }
            .controlSize(.small)
            .fixedSize()
            .help("再生位置を、書き出しの始まり・終わりにする。タイムラインの青いつまみでも動かせる")

            Button {
                model.addZoom(at: model.currentTime)
            } label: {
                Label("ここにズームを追加", systemImage: "plus.magnifyingglass")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 書き出しの設定と進み具合
struct ExportSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var progress: Double?
    @State private var exporter: Exporter?
    @State private var finishedURL: URL?
    @State private var errorText: String?

    private var size: CGSize { model.manifest.canvasSize() }
    /// トリム・カット・早送りを反映した長さ
    private var seconds: Double { model.manifest.timeMap.outputDuration }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MP4 に書き出す").font(.title3.bold())

            Form {
                Picker("コーデック", selection: $model.manifest.export.codec) {
                    ForEach(ExportCodec.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("解像度", selection: $model.manifest.export.resolution) {
                    ForEach(ExportResolution.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("フレームレート", selection: $model.manifest.export.fps) {
                    Text("60 fps").tag(60)
                    Text("30 fps").tag(30)
                    Text("24 fps").tag(24)
                }
                Picker("画質", selection: $model.manifest.export.quality) {
                    ForEach(ExportQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("出力") {
                    let mbps = Double(model.manifest.export.bitrate(for: size)) / 1_000_000
                    Text("\(Int(size.width))×\(Int(size.height))・\(timecode(seconds))・約 \(String(format: "%.0f", mbps * seconds / 8)) MB")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(progress != nil)
            .frame(height: 250)

            if model.manifest.voice.usesCharacterVoice {
                VStack(alignment: .leading, spacing: 6) {
                    Text("この動画はキャラクターの声を使っている").font(.callout.bold())
                    VoiceTermsBox(terms: model.manifest.voice.terms)
                    Divider()
                    CreditControls(model: model, compact: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }

            if let progress {
                ProgressView(value: progress) {
                    Text("書き出し中 \(Int(progress * 100))%").font(.callout)
                }
            }
            if let finishedURL {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("書き出した: \(finishedURL.lastPathComponent)").lineLimit(1)
                    Spacer()
                    Button("Finder で表示") { NSWorkspace.shared.activateFileViewerSelecting([finishedURL]) }
                }
            }
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }

            HStack {
                Spacer()
                if progress != nil {
                    Button("中止") { exporter?.cancel() }
                } else {
                    Button("閉じる") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("書き出す…") { start() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func start() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "\(model.manifest.name).mp4"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        if model.isPlaying { model.togglePlay() }
        model.saveNow()
        let project = model.project
        let exporter = Exporter()
        self.exporter = exporter
        progress = 0
        finishedURL = nil
        errorText = nil
        Task {
            do {
                try await exporter.export(project: project, to: url) { value in
                    Task { @MainActor in
                        if progress != nil { progress = value }
                    }
                }
                finishedURL = url
            } catch is CancellationError {
                errorText = "中止した"
            } catch {
                errorText = "書き出しに失敗: \(error.localizedDescription)"
            }
            progress = nil
            self.exporter = nil
        }
    }
}

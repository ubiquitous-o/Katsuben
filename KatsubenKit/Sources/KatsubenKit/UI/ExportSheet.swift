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
            Text(L("MP4 書き出し", "Export to MP4")).font(.title3.bold())

            Form {
                Picker(L("コーデック", "Codec"), selection: $model.manifest.export.codec) {
                    ForEach(ExportCodec.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker(L("解像度", "Resolution"), selection: $model.manifest.export.resolution) {
                    ForEach(ExportResolution.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker(L("フレームレート", "Frame Rate"), selection: $model.manifest.export.fps) {
                    Text("60 fps").tag(60)
                    Text("30 fps").tag(30)
                    Text("24 fps").tag(24)
                }
                Picker(L("画質", "Quality"), selection: $model.manifest.export.quality) {
                    ForEach(ExportQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent(L("出力", "Output")) {
                    let mbps = Double(model.manifest.export.bitrate(for: size)) / 1_000_000
                    Text(L("\(Int(size.width))×\(Int(size.height))・\(timecode(seconds))・約 \(String(format: "%.0f", mbps * seconds / 8)) MB", "\(Int(size.width))×\(Int(size.height)), \(timecode(seconds)), about \(String(format: "%.0f", mbps * seconds / 8)) MB"))
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(progress != nil)
            .frame(height: 250)

            if model.manifest.voice.usesCharacterVoice {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("この動画はキャラクター音声を使用しています", "This video uses a character voice")).font(.callout.bold())
                    VoiceTermsBox(terms: model.manifest.voice.terms)
                    Divider()
                    CreditControls(model: model, compact: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }

            avatarNotice

            if let progress {
                ProgressView(value: progress) {
                    Text(L("書き出し中… \(Int(progress * 100))%", "Exporting… \(Int(progress * 100))%")).font(.callout)
                }
            }
            if let finishedURL {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(L("書き出し完了: \(finishedURL.lastPathComponent)", "Exported: \(finishedURL.lastPathComponent)")).lineLimit(1)
                    Spacer()
                    Button(L("Finder に表示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([finishedURL]) }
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
                    Button(L("キャンセル", "Cancel")) { exporter?.cancel() }
                } else {
                    Button(L("閉じる", "Close")) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button(L("書き出し…", "Export…")) { start() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    /// アバターの素材を使った動画を書き出す前に、素材の利用条件を見せる
    @ViewBuilder
    private var avatarNotice: some View {
        let avatar = model.manifest.avatar
        if avatar.enabled, avatar.kind == .vrm, let info = model.avatarModelInfo {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("この動画は 3D モデルのアバターを使用しています", "This video uses a 3D model avatar")).font(.callout.bold())
                Text(info.name.isEmpty ? info.format : info.name).font(.caption.weight(.semibold))
                ForEach(info.terms.filter { Self.shownTerms.contains($0.label) }) { term in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(term.label).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text(term.value).multilineTextAlignment(.trailing)
                    }
                    .font(.caption)
                }
                Text(L("モデルの作者が定めた利用条件に従ってください。条件の全文は、編集画面の「アバター」で確認できます。", "Follow the terms of use set by the model’s author. The full terms are shown under Avatar in the editor."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // 声のクレジットの欄がすでに出ているときは、同じ操作を 2 つ並べない
                if model.manifest.avatarCreditText != nil, !model.manifest.voice.usesCharacterVoice {
                    Divider()
                    CreditControls(model: model, compact: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        } else if avatar.enabled, avatar.kind == .character, let character = model.avatarCharacter {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("この動画はキャラ素材を使用しています", "This video uses a 2D character")).font(.callout.bold())
                Text(character.name).font(.caption.weight(.semibold))
                Text(L("公開する前に、素材の規約（商用利用や収益化の可否、クレジット表記、親作品登録など）と、キャラクターの原作のガイドラインを確認してください。素材そのものの再配布は、多くの素材で禁止されています。", "Before publishing, check the material’s terms (commercial use and monetization, credit, parent-work registration and so on) and the guidelines of the character’s original work. Redistributing the material itself is prohibited for most materials."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(character.documents, id: \.self) { document in
                        Button(document.deletingPathExtension().lastPathComponent) {
                            if character.canOpen(document) { NSWorkspace.shared.open(document) }
                        }
                            .controlSize(.small)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// 書き出しの前に見せる条件（公開する動画に関わるもの）
    private static var shownTerms: Set<String> {
        [L("作者", "Author"), L("アバターとして使用できる人", "Who May Use as Avatar"), L("商用利用", "Commercial Use"), L("クレジット表記", "Credit"), L("ライセンス", "License")]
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
                errorText = L("書き出しをキャンセルしました。", "Export was canceled.")
            } catch {
                errorText = L("書き出しに失敗しました: \(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
            }
            progress = nil
            self.exporter = nil
        }
    }
}

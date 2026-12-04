import AppKit
import SwiftUI

/// シートで見せる規約の文面
struct PolicyText: Identifiable {
    let id = UUID()
    var title: String
    var text: String
}

/// 選んでいる声の利用条件（クレジット表記・注意・リンク）
struct VoiceTermsBox: View {
    var terms: VoiceTerms
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let credit = terms.credit {
                HStack(spacing: 8) {
                    Text(L("クレジット表記", "Credit")).font(.caption).foregroundStyle(.secondary)
                    Text(credit)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                    Spacer()
                    Button(copied ? L("コピー済み", "Copied") : L("コピー", "Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(credit, forType: .string)
                        copied = true
                    }
                    .controlSize(.small)
                }
            }
            Label {
                Text(terms.summary).font(.caption)
            } icon: {
                Image(systemName: icon).foregroundStyle(tint)
            }
            .foregroundStyle(terms.level == .caution ? .primary : .secondary)
            HStack(spacing: 12) {
                ForEach(terms.links) { link in
                    Link(link.title, destination: link.url).font(.caption)
                }
            }
        }
        .onChange(of: terms.credit) { copied = false }
    }

    private var icon: String {
        switch terms.level {
        case .creditRequired: "c.circle"
        case .info: "info.circle"
        case .caution: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch terms.level {
        case .creditRequired: .accentColor
        case .info: .secondary
        case .caution: .orange
        }
    }
}

/// 声や 3D モデルのクレジットを動画の中に入れるかどうかと、その出し方
struct CreditControls: View {
    @ObservedObject var model: EditorModel
    /// 書き出し画面では、入れる・入れないと文面だけ見せる
    var compact = false

    var body: some View {
        Toggle(L("動画にクレジットを表示", "Show Credit in Video"), isOn: $model.manifest.credit.enabled)
        if model.manifest.credit.enabled {
            if !compact {
                Picker(L("位置", "Position"), selection: $model.manifest.credit.anchor) {
                    ForEach(OverlayAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker(L("表示タイミング", "Timing"), selection: $model.manifest.credit.timing) {
                    ForEach(CreditTiming.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                SliderRow(title: L("文字サイズ", "Text Size"), value: $model.manifest.credit.size, range: 0.014...0.045) { String(format: "%.1f%%", $0 * 100) }
                TextField(L("テキスト", "Text"), text: $model.manifest.credit.customText, prompt: Text(model.manifest.automaticCreditText ?? L("空欄の場合は表示しません", "Leave empty to show nothing")))
            }
            if let text = model.manifest.creditText {
                Text(L("表示テキスト: \(text)", "Text shown: \(text)")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L("現在の設定ではクレジット表記が不要なため、何も表示されません。表示する場合はテキストを入力してください。", "The current settings do not require a credit, so nothing is shown. Enter text to show one."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if model.manifest.automaticCreditText != nil {
            Label(L("動画には表示されません。概要欄など、動画と併せて閲覧できる場所に記載してください。", "The credit is not shown in the video. Include it where viewers can see it with the video, such as the description."), systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

/// 長い文面（利用規約・ライセンス）を読むためのシート
struct PolicySheet: View {
    var policy: PolicyText
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(policy.title).font(.title3.bold())
            ScrollView {
                Text(policy.text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Text(L("VOICEVOX アプリから取得", "Retrieved from the VOICEVOX app")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("閉じる", "Close")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
    }
}

/// アプリに入っている他者のソフトウェアのライセンスと、声の利用条件のまとめ
struct LicensesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection = LicenseDocument.all[0].id

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("ライセンスと謝辞", "Licenses and Acknowledgments")).font(.title3.bold())
                Spacer()
                Picker("", selection: $selection) {
                    ForEach(LicenseDocument.all) { Text($0.title).tag($0.id) }
                }
                .labelsHidden()
                .fixedSize()
            }
            ScrollView {
                Text(LicenseDocument.all.first { $0.id == selection }?.text ?? "")
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button(L("閉じる", "Close")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 560)
    }
}

/// パッケージに同梱しているファイル（Sources/KatsubenKit/Resources）
public enum KatsubenResources {
    /// 文書の中身。見つからなければ空文字
    public static func text(named name: String) -> String {
        let ns = name as NSString
        guard let url = Bundle.module.url(forResource: ns.deletingPathExtension, withExtension: ns.pathExtension),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }
}

/// アプリの「ライセンスと謝辞」に並べる文書
struct LicenseDocument: Identifiable {
    var id: String
    var ja: String
    var en: String
    var file: String

    var title: String { L(ja, en) }
    var ext: String
    /// 英語表示のときに使う文書。無ければ file を使う
    var enFile: String?

    var text: String {
        let file = L(self.file, enFile ?? self.file)
        let text = KatsubenResources.text(named: "\(file).\(ext)")
        return text.isEmpty ? L("文書を読み込めませんでした: \(file).\(ext)", "Could not load the document: \(file).\(ext)") : text
    }

    static let all: [LicenseDocument] = [
        .init(id: "notices", ja: "概要と音声の利用条件", en: "Overview and Voice Terms", file: "THIRD_PARTY_NOTICES", ext: "md", enFile: "THIRD_PARTY_NOTICES.en"),
        .init(id: "argmax-license", ja: "Argmax OSS（WhisperKit / TTSKit）LICENSE", en: "Argmax OSS (WhisperKit / TTSKit) LICENSE", file: "ArgmaxOSS-LICENSE", ext: "txt"),
        .init(id: "argmax-notices", ja: "Argmax OSS NOTICES", en: "Argmax OSS NOTICES", file: "ArgmaxOSS-NOTICES", ext: "txt"),
        .init(id: "vrmkit-license", ja: "VRMKit LICENSE", en: "VRMKit LICENSE", file: "VRMKit-LICENSE", ext: "txt"),
    ]
}

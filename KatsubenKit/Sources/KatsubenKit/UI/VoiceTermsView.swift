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
                    Text("クレジット表記").font(.caption).foregroundStyle(.secondary)
                    Text(credit)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                    Spacer()
                    Button(copied ? "コピーした" : "コピー") {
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

/// 声のクレジットを動画の中に入れるかどうかと、その出し方
struct CreditControls: View {
    @ObservedObject var model: EditorModel
    /// 書き出し画面では、入れる・入れないと文面だけ見せる
    var compact = false

    var body: some View {
        Toggle("動画にクレジットを入れる", isOn: $model.manifest.credit.enabled)
        if model.manifest.credit.enabled {
            if !compact {
                Picker("位置", selection: $model.manifest.credit.anchor) {
                    ForEach(OverlayAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("出す時間", selection: $model.manifest.credit.timing) {
                    ForEach(CreditTiming.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                SliderRow(title: "文字の大きさ", value: $model.manifest.credit.size, range: 0.014...0.045) { String(format: "%.1f%%", $0 * 100) }
                TextField("文面", text: $model.manifest.credit.customText, prompt: Text(model.manifest.automaticCreditText ?? "空なら入れない"))
            }
            if let text = model.manifest.creditText {
                Text("入る文面：\(text)").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("いまの声はクレジット表記が要らないので、何も入らない。入れたいときは文面を書く")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if model.manifest.automaticCreditText != nil {
            Label("動画には入らない。概要欄など、動画と一緒に見える場所に自分で書いて", systemImage: "exclamationmark.triangle.fill")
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
                Text("VOICEVOX アプリから取得した文面").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("閉じる") { dismiss() }.keyboardShortcut(.defaultAction)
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
                Text("ライセンスと謝辞").font(.title3.bold())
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
                Button("閉じる") { dismiss() }.keyboardShortcut(.defaultAction)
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
    var title: String
    var file: String
    var ext: String

    var text: String {
        let text = KatsubenResources.text(named: "\(file).\(ext)")
        return text.isEmpty ? "文書を読み込めなかった: \(file).\(ext)" : text
    }

    static let all: [LicenseDocument] = [
        .init(id: "notices", title: "概要と声の利用条件", file: "THIRD_PARTY_NOTICES", ext: "md"),
        .init(id: "argmax-license", title: "Argmax OSS（WhisperKit / TTSKit）LICENSE", file: "ArgmaxOSS-LICENSE", ext: "txt"),
        .init(id: "argmax-notices", title: "Argmax OSS NOTICES", file: "ArgmaxOSS-NOTICES", ext: "txt"),
    ]
}

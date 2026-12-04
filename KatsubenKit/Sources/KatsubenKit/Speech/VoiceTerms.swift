import Foundation

/// 合成した声を動画に使うときの利用条件。編集画面と書き出し画面に出す。
/// 内容の根拠と確認日は docs/voice-licenses.md にまとめてある。
public struct VoiceTerms: Equatable, Sendable {
    public enum Level: Sendable {
        /// クレジット表記が必須
        case creditRequired
        /// 義務は無いが知っておくこと
        case info
        /// 公開する動画に使う前に確認が要る
        case caution
    }

    public struct Link: Equatable, Sendable, Identifiable {
        public var title: String
        public var url: URL
        public var id: URL { url }
    }

    public var level: Level
    /// 動画や概要欄に入れるクレジット文。不要なら nil
    public var credit: String?
    public var summary: String
    public var links: [Link]
}

public enum VoicevoxCredit {
    /// 表記の形が「VOICEVOX:名前」ではないキャラクター（VOICEVOX の音声モデル利用規約の一覧より）
    private static let special: [String: String] = [
        "もち子さん": "VOICEVOX:もち子(cv 明日葉よもぎ)",
        "Voidoll": "VOICEVOX:Voidoll(CV:丹下桜)",
    ]

    /// 「ずんだもん（ノーマル）」→「ずんだもん」
    public static func characterName(fromDisplayName name: String) -> String {
        let head = name.split(whereSeparator: { $0 == "（" || $0 == "(" }).first.map(String.init) ?? name
        return head.trimmingCharacters(in: .whitespaces)
    }

    public static func credit(forCharacter character: String) -> String {
        special[character] ?? "VOICEVOX:\(character)"
    }
}

public extension ProjectManifest {
    /// 自分で文面を書いていないときに入るクレジット文。キャラクターの声を使っていて、表記が要る声のときだけある
    var automaticCreditText: String? {
        voice.usesCharacterVoice ? voice.terms.credit : nil
    }

    /// 動画の中に入れるクレジット文。入れないなら nil
    var creditText: String? {
        guard credit.enabled else { return nil }
        let custom = credit.customText.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? automaticCreditText : custom
    }
}

public extension VoiceSettings {
    /// いま選んでいる声の利用条件
    var terms: VoiceTerms {
        switch engine {
        case .voicevox:
            let character = VoicevoxCredit.characterName(fromDisplayName: voicevoxSpeakerName)
            return VoiceTerms(
                level: .creditRequired,
                credit: character.isEmpty ? nil : VoicevoxCredit.credit(forCharacter: character),
                summary: "VOICEVOX の声を使った動画には、VOICEVOX とキャラクター名がわかるクレジット表記が必要。表記の形や禁止事項はキャラクターごとに違う（企業での利用に事前確認が要るもの、個人の非商用に限るものもある）。公開する前に、このキャラクターの利用規約を確認して",
                links: [
                    .init(title: "VOICEVOX 利用規約", url: URL(string: "https://voicevox.hiroshiba.jp/term/")!),
                    .init(title: "VOICEVOX キャラクター一覧", url: URL(string: "https://voicevox.hiroshiba.jp/")!),
                ]
            )
        case .qwen:
            return VoiceTerms(
                level: .info,
                credit: nil,
                summary: "Qwen3-TTS（Apache License 2.0）で作る声。クレジット表記の義務は見当たらない。AI で作った声であることを、動画の説明に書いておくのをすすめる",
                links: [
                    .init(title: "Qwen3-TTS モデルカード", url: URL(string: "https://huggingface.co/Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice")!),
                ]
            )
        }
    }

    /// キャラクターの声を実際に使っているか（声を作ってあり、入れ替えが有効）
    var usesCharacterVoice: Bool { mode == .character && !clips.isEmpty }
}

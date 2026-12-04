import Foundation

/// 合成した声を動画に使うときの利用条件。編集画面と書き出し画面に出す。
/// 内容の根拠と確認日は Resources/THIRD_PARTY_NOTICES.md（英語版は THIRD_PARTY_NOTICES.en.md）にまとめてある。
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
    /// 自分で文面を書いていないときに入るクレジット文。表記が要る声や 3D モデルを使っているときだけある
    var automaticCreditText: String? {
        let texts = [voice.usesCharacterVoice ? voice.terms.credit : nil, avatarCreditText].compactMap { $0 }
        return texts.isEmpty ? nil : texts.joined(separator: " ／ ")
    }

    /// 3D モデルのアバターの作者が求めているクレジット表記。求められていなければ nil
    var avatarCreditText: String? {
        guard avatar.enabled, avatar.kind == .vrm, avatar.model != nil || avatar.sample != nil,
              let credit = avatar.credit?.trimmingCharacters(in: .whitespacesAndNewlines), !credit.isEmpty
        else { return nil }
        return credit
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
                summary: L("VOICEVOX の音声を使用した動画には、VOICEVOX とキャラクター名を示すクレジット表記が必要です。表記形式と禁止事項はキャラクターごとに異なります（法人利用に事前確認が必要なもの、個人の非商用利用に限定されるものがあります）。公開前に、キャラクターの利用規約を確認してください。", "Videos that use a VOICEVOX voice must credit VOICEVOX and the character. The credit format and restrictions differ by character (some require prior approval for corporate use, and some are limited to personal non-commercial use). Review the character's terms of use before publishing."),
                links: [
                    .init(title: L("VOICEVOX 利用規約", "VOICEVOX Terms of Use"), url: URL(string: "https://voicevox.hiroshiba.jp/term/")!),
                    .init(title: L("VOICEVOX キャラクター一覧", "VOICEVOX Characters"), url: URL(string: "https://voicevox.hiroshiba.jp/")!),
                ]
            )
        case .qwen:
            return VoiceTerms(
                level: .info,
                credit: nil,
                summary: L("Qwen3-TTS（Apache License 2.0）で生成する音声です。クレジット表記の義務は確認されていません。AI 生成音声であることを動画の説明に記載することを推奨します。", "This voice is generated with Qwen3-TTS (Apache License 2.0). No credit requirement has been identified. Noting in the video description that the voice is AI-generated is recommended."),
                links: [
                    .init(title: L("Qwen3-TTS モデルカード", "Qwen3-TTS Model Card"), url: URL(string: "https://huggingface.co/Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice")!),
                ]
            )
        case .aquestalk:
            return VoiceTerms(
                level: .caution,
                credit: nil,
                summary: L("AquesTalkPlayer（株式会社アクエスト）で生成する音声です。無償で使用できるのは、個人が非営利目的で使用する場合に限られます。会社・個人事業・学校・団体での使用、収益化する動画、商品やサービスの宣伝を目的とする動画には、アクエストの使用ライセンスの購入が必要です。クレジット表記の義務は確認されていません。公開前に、アクエストのライセンス規定を確認してください。", "This voice is generated with AquesTalkPlayer (AQUEST Corp.). It is free only for personal, non-commercial use. Use by a company, sole proprietor, school, or organization, monetized videos, and videos that promote a product or service require purchasing a use license from AQUEST. No credit requirement has been identified. Review the AQUEST license terms before publishing."),
                links: [
                    .init(title: L("動画での利用（アクエスト）", "Use in Videos (AQUEST)"), url: URL(string: "https://www.a-quest.com/licence_video.html")!),
                    .init(title: L("個人利用の規定", "Personal Use Terms"), url: URL(string: "https://www.a-quest.com/licence_free.html")!),
                ]
            )
        }
    }

    /// キャラクターの声を実際に使っているか（声を作ってあり、入れ替えが有効）
    var usesCharacterVoice: Bool { mode == .character && !clips.isEmpty }
}

import Foundation

/// 話している言葉から読み取った気分。アバターの表情と身ぶりに使う。
/// 字幕の言葉に、決まった語や記号（「！」「？」）が含まれるかで決める簡単なもの。文の意味までは読まない
public struct AvatarMood: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case joy, anger, sorrow, surprise

        public var label: String {
            switch self {
            case .joy: L("喜び", "Joy")
            case .anger: L("怒り", "Anger")
            case .sorrow: L("悲しみ", "Sorrow")
            case .surprise: L("驚き", "Surprise")
            }
        }
    }

    public var joy = 0.0
    public var anger = 0.0
    public var sorrow = 0.0
    public var surprise = 0.0
    /// 問いかけ。首をかしげるのに使う
    public var question = 0.0

    public init(joy: Double = 0, anger: Double = 0, sorrow: Double = 0, surprise: Double = 0, question: Double = 0) {
        self.joy = joy
        self.anger = anger
        self.sorrow = sorrow
        self.surprise = surprise
        self.question = question
    }

    public static let neutral = AvatarMood()

    public subscript(kind: Kind) -> Double {
        switch kind {
        case .joy: joy
        case .anger: anger
        case .sorrow: sorrow
        case .surprise: surprise
        }
    }

    /// いちばん強い気分。どれも弱ければ nil
    public var dominant: Kind? {
        guard let kind = Kind.allCases.max(by: { self[$0] < self[$1] }), self[kind] >= 0.45 else { return nil }
        return kind
    }

    /// 元気さ（-1...1）。喜び・驚き・怒りで上がり、悲しみで下がる。身ぶりの大きさに使う
    public var energy: Double { min(max(0.6 * joy + 0.5 * surprise + 0.4 * anger - 0.7 * sorrow, -1), 1) }

    func scaled(by weight: Double) -> AvatarMood {
        AvatarMood(joy: joy * weight, anger: anger * weight, sorrow: sorrow * weight, surprise: surprise * weight, question: question * weight)
    }

    func adding(_ other: AvatarMood) -> AvatarMood {
        AvatarMood(
            joy: min(joy + other.joy, 1), anger: min(anger + other.anger, 1), sorrow: min(sorrow + other.sorrow, 1),
            surprise: min(surprise + other.surprise, 1), question: min(question + other.question, 1)
        )
    }

    private static let words: [(Kind, [String])] = [
        (.joy, [
            "嬉し", "うれし", "楽し", "たのし", "やった", "最高", "素晴らし", "すばらし", "すごい", "凄い", "いいね", "良かった", "よかった",
            "大好き", "好きです", "面白", "おもしろ", "便利", "できました", "成功", "おめでと", "ありがと", "わーい", "幸せ", "しあわせ", "完璧", "おすすめ", "（笑）", "(笑)",
            "happy", "great", "awesome", "love", "nice", "wonderful", "excellent", "amazing", "fun", "glad", "thank", "perfect", "yay", "cool",
        ]),
        (.anger, [
            "怒", "むかつ", "ムカつ", "ひどい", "酷い", "最悪", "ふざけ", "許せ", "許さ", "イライラ", "いらいら", "うざ", "やめろ", "腹が立", "腹立",
            "angry", "terrible", "awful", "hate", "annoying", "worst", "stupid", "damn", "furious",
        ]),
        (.sorrow, [
            "悲し", "かなし", "残念", "つらい", "辛い", "寂し", "さびし", "さみし", "ごめん", "すみません", "申し訳", "失敗", "困った", "困り", "しまった", "がっかり",
            "泣", "うまくいか", "できません", "できなかった", "ダメでした", "だめでした",
            "sad", "sorry", "unfortunately", "fail", "lonely", "disappoint", "regret", "too bad",
        ]),
        (.surprise, [
            "驚", "びっくり", "まさか", "なんと", "えっ", "ええっ", "うわ", "おおっ", "マジで", "まじで", "信じられ", "！？", "!?", "?!", "？！",
            "wow", "whoa", "surpris", "unbelievable", "no way", "oh my", "incredible",
        ]),
    ]

    /// 言葉から気分を見積もる
    public static func estimate(text: String) -> AvatarMood {
        let text = text.lowercased()
        guard !text.isEmpty else { return .neutral }
        var mood = AvatarMood()
        let exclaims = text.filter { $0 == "！" || $0 == "!" }.count
        for (kind, list) in words {
            let hits = list.filter { text.contains($0) }.count
            guard hits > 0 else { continue }
            let value = min(0.7 + 0.15 * Double(hits - 1) + 0.15 * Double(min(exclaims, 2)), 1)
            switch kind {
            case .joy: mood.joy = value
            case .anger: mood.anger = value
            case .sorrow: mood.sorrow = value
            case .surprise: mood.surprise = value
            }
        }
        // 語は無いが「！」がある：元気よく話している
        if exclaims > 0, mood.dominant == nil { mood.joy = max(mood.joy, 0.3 + 0.1 * Double(min(exclaims, 2))) }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "。.")))
        if text.contains("？") || text.contains("?") {
            mood.question = 1
        } else if ["ですか", "ますか", "でしょうか", "かな", "だろうか"].contains(where: { trimmed.hasSuffix($0) }) {
            mood.question = 0.7
        }
        return mood
    }
}

/// ある時刻の、声と言葉の調子。アバターの表情と身ぶりに使う
public struct AvatarCue: Equatable, Sendable {
    /// 声の高さ（-1...1）。ふだんより高いと正、低いと負
    public var intonation = 0.0
    /// 強く言った所の山（0...1）。強調した瞬間に上がって、すぐ戻る
    public var emphasis = 0.0
    /// 何回目の強調か。左右の手を、かわるがわる使うのに使う
    public var beat = 0
    public var mood = AvatarMood.neutral

    public init(intonation: Double = 0, emphasis: Double = 0, beat: Int = 0, mood: AvatarMood = .neutral) {
        self.intonation = intonation
        self.emphasis = emphasis
        self.beat = beat
        self.mood = mood
    }

    public static let none = AvatarCue()
}

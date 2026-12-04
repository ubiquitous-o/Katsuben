import Combine
import Foundation
import os

/// 表示に使う言語
public enum Language: String, Sendable {
    case ja, en
}

/// 表示言語の選び方。system は macOS の言語設定に従う
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, ja, en

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: L("システム設定に従う", "Follow System Settings")
        case .ja: "日本語"
        case .en: "English"
        }
    }
}

/// 表示言語の設定。
/// 保存先は macOS 標準の AppleLanguages（このアプリの領域）なので、
/// システム設定 > 一般 > 言語と地域 > アプリケーション での指定と同じものを読み書きする
public final class LanguageSettings: ObservableObject, @unchecked Sendable {
    public static let shared = LanguageSettings()

    private static let key = "AppleLanguages"
    private static let state = OSAllocatedUnfairLock(initialState: LanguageSettings.resolve())

    /// いま表示に使っている言語。どのスレッドからでも読める
    public static var current: Language { state.withLock { $0 } }

    @Published public private(set) var choice: AppLanguage
    @Published public private(set) var resolved: Language

    private init() {
        choice = Self.storedChoice()
        resolved = Self.current
    }

    /// 表示言語を切り替える。アプリ内の表示はすぐに変わる。
    /// macOS が用意するメニュー項目や保存パネルは、アプリを開き直したあとに変わる
    public func select(_ new: AppLanguage) {
        guard let domain = Bundle.main.bundleIdentifier else { return }
        var values = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        switch new {
        case .system: values[Self.key] = nil
        case .ja: values[Self.key] = ["ja"]
        case .en: values[Self.key] = ["en"]
        }
        UserDefaults.standard.setPersistentDomain(values, forName: domain)
        apply(choice: new, language: Self.language(for: new))
    }

    /// テスト用。設定は保存せず、表示言語だけを切り替える
    public func override(_ language: Language) {
        apply(choice: choice, language: language)
    }

    private func apply(choice new: AppLanguage, language: Language) {
        Self.state.withLock { $0 = language }
        choice = new
        resolved = language
    }

    private static func storedChoice() -> AppLanguage {
        guard let domain = Bundle.main.bundleIdentifier,
              let list = UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String],
              let first = list.first else { return .system }
        return language(code: first) == .ja ? .ja : .en
    }

    private static func language(for choice: AppLanguage) -> Language {
        switch choice {
        case .ja: return .ja
        case .en: return .en
        case .system:
            // このアプリの領域を除いた、macOS 全体の言語設定
            let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String]
            return language(code: global?.first ?? Locale.preferredLanguages.first ?? "en")
        }
    }

    private static func resolve() -> Language {
        language(for: storedChoice())
    }

    private static func language(code: String) -> Language {
        code.lowercased().hasPrefix("ja") ? .ja : .en
    }
}

/// 表示用の文字列。日本語と英語を並べて書き、いまの表示言語のほうを返す
public func L(_ ja: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
    LanguageSettings.current == .ja ? ja() : en()
}

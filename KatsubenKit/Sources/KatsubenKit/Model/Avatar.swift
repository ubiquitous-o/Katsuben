import CoreGraphics
import Foundation

// MARK: - アバター（カメラ映像の代わりに出すキャラクター）

public enum AvatarKind: String, Codable, CaseIterable, Sendable {
    /// アプリに入っているキャラクター。素材を用意しなくても使える
    case builtin
    /// 利用者が用意した画像。口と目の状態ごとに 1 枚ずつ
    case images

    public var label: String {
        switch self {
        case .builtin: L("標準キャラクター", "Built-in Character")
        case .images: L("画像", "Images")
        }
    }

    /// 知らない種類（あとの版で増えたもの）が保存されていたら、標準キャラクターにする
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AvatarKind(rawValue: raw) ?? .builtin
    }
}

/// 画像のアバターの状態。口（閉じる・開く）と目（開く・閉じる）の組み合わせ
public enum AvatarPose: String, Codable, CaseIterable, Sendable {
    case idle, talk, blink, blinkTalk

    public var label: String {
        switch self {
        case .idle: L("通常", "Idle")
        case .talk: L("発話", "Speaking")
        case .blink: L("まばたき", "Blink")
        case .blinkTalk: L("まばたき＋発話", "Blink + Speaking")
        }
    }

    /// プロジェクトの中に置くときのファイル名
    public var fileName: String { "\(rawValue).png" }

    /// 口と目の状態に合う画像を、使いたい順に並べたもの。無い画像は、近い状態のもので代える。
    /// 口の動きを優先する（まばたきの絵が無くても、口は動かす）
    public static func candidates(mouthOpen: Bool, blink: Bool) -> [AvatarPose] {
        switch (mouthOpen, blink) {
        case (true, true): [.blinkTalk, .talk, .blink, .idle]
        case (true, false): [.talk, .idle, .blinkTalk, .blink]
        case (false, true): [.blink, .idle, .blinkTalk, .talk]
        case (false, false): [.idle, .blink, .talk, .blinkTalk]
        }
    }
}

public struct AvatarSettings: Codable, Equatable, Sendable {
    /// 入れると、カメラ映像の代わりにアバターを出す
    public var enabled: Bool = false
    public var kind: AvatarKind = .builtin
    /// 標準キャラクターの体の色
    public var color = RGBA(0.40, 0.74, 0.96)
    /// 画像のアバターのファイル名（プロジェクトの avatar フォルダの中）。キーは AvatarPose の名前
    public var files: [String: String] = [:]
    /// 画像を選び直したときに変わる値。同じファイル名でも、中身が変わったことがわかるようにする
    public var stamp: Double?
    public var anchor: OverlayAnchor = .bottomRight
    /// キャンバス短辺に対する高さの割合
    public var size: Double = 0.34
    /// キャンバス短辺に対する、左右の端からの距離の割合（負の値で画面の外へ出せる）
    public var marginX: Double = 0.03
    /// キャンバス短辺に対する、上下の端からの距離の割合（負の値で画面の外へ出せる）
    public var marginY: Double = 0.02
    public var mirrored: Bool = false
    /// 口の感度（0...1）。大きいほど、小さな声でも口が開く
    public var sensitivity: Double = 0.5
    /// 動きの大きさ（0...1）。話し始めの弾みと、呼吸のゆれ
    public var motion: Double = 0.6

    public init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, kind, color, files, stamp, anchor, size, marginX, marginY, mirrored, sensitivity, motion
    }

    /// 無い項目は既定値にする。項目が増えても、以前のプロジェクトを読める
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AvatarSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        kind = try c.decodeIfPresent(AvatarKind.self, forKey: .kind) ?? d.kind
        color = try c.decodeIfPresent(RGBA.self, forKey: .color) ?? d.color
        files = try c.decodeIfPresent([String: String].self, forKey: .files) ?? d.files
        stamp = try c.decodeIfPresent(Double.self, forKey: .stamp)
        anchor = try c.decodeIfPresent(OverlayAnchor.self, forKey: .anchor) ?? d.anchor
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? d.size
        marginX = try c.decodeIfPresent(Double.self, forKey: .marginX) ?? d.marginX
        marginY = try c.decodeIfPresent(Double.self, forKey: .marginY) ?? d.marginY
        mirrored = try c.decodeIfPresent(Bool.self, forKey: .mirrored) ?? d.mirrored
        sensitivity = try c.decodeIfPresent(Double.self, forKey: .sensitivity) ?? d.sensitivity
        motion = try c.decodeIfPresent(Double.self, forKey: .motion) ?? d.motion
    }

    public func file(for pose: AvatarPose) -> String? { files[pose.rawValue] }
}

public extension Project {
    /// 画像のアバターを置くフォルダ
    var avatarDirectory: URL { Self.avatarDirectory(in: url) }

    static func avatarDirectory(in directory: URL) -> URL {
        directory.appendingPathComponent("avatar", isDirectory: true)
    }
}

public extension ProjectManifest {
    /// 収録した声の代わりに、キャラクター音声を鳴らすか
    var usesCharacterVoice: Bool { voice.mode == .character && !voice.clips.isEmpty }

    /// 画像のアバターの場所。フォルダの外を指す名前や、無いファイルは入れない
    func avatarImageURLs(in directory: URL) -> [AvatarPose: URL] {
        guard avatar.enabled, avatar.kind == .images else { return [:] }
        let folder = Project.avatarDirectory(in: directory)
        var urls: [AvatarPose: URL] = [:]
        for pose in AvatarPose.allCases {
            guard let name = avatar.file(for: pose), Project.isContained(name, in: folder) else { continue }
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { urls[pose] = url }
        }
        return urls
    }
}

import Foundation

/// アプリに入っている、サンプルの 3D モデル。
/// 入れるのは、作者が再配布を認めているものだけ。利用条件は、モデルのファイルの中に書いてあるものを表示する
public struct AvatarSample: Identifiable, Sendable, Equatable {
    /// プロジェクトに保存する名前
    public var id: String
    public var name: String
    public var author: String
    /// アプリの中のファイル名（拡張子なし）
    public var resource: String
    /// 配布元
    public var source: URL

    public static let all: [AvatarSample] = [
        AvatarSample(
            id: "constraint-twist-sample", name: "VRM1_Constraint_Twist_Sample", author: "pixiv Inc.", resource: "VRM1_Constraint_Twist_Sample",
            source: URL(string: "https://github.com/vrm-c/vrm-specification/tree/master/samples/VRM1_Constraint_Twist_Sample")!
        ),
    ]

    /// ファイルの場所。この版のアプリに入っていなければ nil
    public var url: URL? { Bundle.module.url(forResource: resource, withExtension: "vrm") }

    /// この版のアプリに入っているサンプル
    public static var available: [AvatarSample] { all.filter { $0.url != nil } }

    public static func named(_ id: String) -> AvatarSample? { all.first { $0.id == id } }
}

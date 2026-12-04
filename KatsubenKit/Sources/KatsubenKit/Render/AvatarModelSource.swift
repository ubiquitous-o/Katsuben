import CoreImage
import Foundation

/// 3D モデルの絵 1 枚ぶんの注文。時刻と、その時刻の口・目・動きの度合い
public struct AvatarModelRequest: Sendable, Equatable {
    /// 元の録画の時刻（秒）
    public var time: Double
    /// 描く大きさ（ピクセル）
    public var width: Int
    public var height: Int
    /// 表示範囲の外に足す余白（ピクセル）。腕を広げたり上げたりしても切れないように、外まで描く。
    /// 絵の大きさは、幅が width + side × 2、高さが height + top。表示範囲は、その下の中央になる
    public var side: Int = 0
    public var top: Int = 0
    /// 寄り具合（0...1）。0 は全身、1 は顔
    public var zoom: Double
    /// 口の開き（0...1）
    public var mouth: Double
    /// 目の閉じ具合（0...1）
    public var blink: Double
    /// 話し始めの弾み（0...1）
    public var hop: Double
    /// 話している度合い（0...1）。身ぶりの大きさに使う
    public var talk: Double
    /// 動きの大きさ（0...1）
    public var motion: Double
    /// 動かし方（自動・カメラ映像から）
    public var mode: AvatarMotionMode = .auto
    /// 声と言葉の調子（抑揚・強調・気分）
    public var cue: AvatarCue = .none
    /// モデルの向き（ラジアン）。yaw は画面の右を向くと正、pitch は上から見下ろすと正
    public var yaw: Double = 0
    public var pitch: Double = 0
    /// ライトの明るさ。1 が標準
    public var light: Double = 1
    /// カメラ映像から読み取った姿勢。カメラ映像の動きを写すときだけ入る
    public var body: AvatarBodyPose?
    /// 体のアニメーションの姿勢。自動で動かすときに入る（待機・会話・最後のあいさつ）
    public var gesture: AvatarMotionPose?
}

/// 3D モデルの絵を描くもの。合成のスレッドから呼ぶ。
/// 描き終えたら、背景が透明な絵を completion に渡す（描けなければ nil。どのスレッドから呼んでもよい）
public protocol AvatarModelSource: AnyObject, Sendable {
    func render(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void)
}

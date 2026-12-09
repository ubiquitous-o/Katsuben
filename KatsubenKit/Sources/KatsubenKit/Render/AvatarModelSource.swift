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
    /// 手もとの姿勢（キーボードを打つ・ゲームコントローラーを操作する）。そのモードのときだけ入る。
    /// 腕・手・指は、動かし方に関係なく、この姿勢にする。小道具も描く
    public var hands: AvatarHandsPose?
}

/// 3D モデルの絵を描くもの。合成のスレッドから呼ぶ。
/// 描き終えたら、背景が透明な絵を completion に渡す（描けなければ nil。どのスレッドから呼んでもよい）
public protocol AvatarModelSource: AnyObject, Sendable {
    func render(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void)
    /// 表示範囲（幅 width、高さ height のピクセル）の外に足す余白。腕を広げたり上げたりしても切れない大きさ。
    /// モデルの体つき（腕の長さ、体の幅、頭の大きさ）で変わるので、モデルが決める
    func padding(zoom: Double, width: Int, height: Int) -> (side: Int, top: Int)
    /// 手もとの動き（キーボード・ゲームコントローラー）があるときの余白。大きくした小道具・動かした小道具が切れない大きさ
    func padding(zoom: Double, width: Int, height: Int, hands: AvatarHandMotion?) -> (side: Int, top: Int)
    /// 腕の寸法。手もとの動きで、手を置く場所を決めるのに使う
    var arms: AvatarArmGeometry { get }
}

public extension AvatarModelSource {
    /// 体つきがわからないときは、人の体のおおよその寸法から決める
    func padding(zoom: Double, width: Int, height: Int) -> (side: Int, top: Int) {
        FrameRenderer.avatarModelPadding(zoom: zoom, width: width, height: height)
    }

    /// 体つきがわからないときは、手もとの動きが無いときと同じ
    func padding(zoom: Double, width: Int, height: Int, hands: AvatarHandMotion?) -> (side: Int, top: Int) {
        padding(zoom: zoom, width: width, height: height)
    }

    /// 体つきがわからないときは、人の体のおおよその寸法にする
    var arms: AvatarArmGeometry { .standard }
}

/// 読み込んだ 3D モデルの寸法。映す範囲と、その外に足す余白を決めるのに使う。高さと距離は、モデルの座標での値
public struct AvatarModelGeometry: Sendable, Equatable {
    /// 足もと、頭のてっぺん、腰、胸、首の高さ
    public var floor: Float
    public var top: Float
    public var hips: Float
    public var chest: Float
    public var neck: Float
    /// 体の中心から、横へ届くいちばん遠い距離（腕を真横に伸ばした指先、または体・髪・尾の端）
    public var reachSide: Float
    /// 届くいちばん高い所（腕を真上に伸ばした指先、または頭・耳・髪の上の端）
    public var reachTop: Float
    /// 体の中心から、左右の肩のまんなかを通る縦の軸までの、水平の距離。小道具の届く距離は、この軸から測ってある
    public var handsOrigin: Float = 0

    public init(floor: Float, top: Float, hips: Float, chest: Float, neck: Float, reachSide: Float, reachTop: Float) {
        self.floor = floor
        self.top = top
        self.hips = hips
        self.chest = chest
        self.neck = neck
        self.reachSide = reachSide
        self.reachTop = reachTop
    }

    /// 映す範囲の下の端。寄り具合 0 で足もと、0.5 で腰、0.75 で胸、1 であごの下
    public func lowerEdge(_ zoom: Double) -> Float {
        let height = top - floor
        let stops: [(Float, Float)] = [
            (0, floor - height * 0.02),
            (0.5, hips - height * 0.04),
            (0.75, chest + (neck - chest) * 0.1),
            (1, neck + (top - neck) * 0.12),
        ]
        let z = Float(min(max(zoom, 0), 1))
        for (a, b) in zip(stops, stops.dropFirst()) where z <= b.0 {
            return a.1 + (b.1 - a.1) * (z - a.0) / (b.0 - a.0)
        }
        return stops[stops.count - 1].1
    }

    /// 映す範囲の上の端。頭の上に、少しすき間を空ける
    public func upperEdge(_ zoom: Double) -> Float {
        top + (top - lowerEdge(zoom)) * 0.06
    }

    /// 描く絵の 1 辺の上限（ピクセル）。これを超える注文は、描けない
    public static let maximumSide = 8192

    /// 表示範囲の外に足す余白。届くいちばん遠い所が、絵の中に収まる大きさ
    /// reach は、小道具（キーボード・ゲームコントローラー）の、いちばん遠い端までの距離。腕より外へ出るぶんだけ、左右の余白が広がる
    public func padding(zoom: Double, width: Int, height: Int, reach: Float = 0) -> (side: Int, top: Int) {
        let upper = upperEdge(zoom)
        let visible = upper - lowerEdge(zoom)
        guard width > 0, height > 0, visible > 0, visible.isFinite, reachSide.isFinite, reachTop.isFinite else { return (0, 0) }
        // モデルの座標の 1 が、何ピクセルになるか
        let scale = Double(height) / Double(visible)
        // 小道具は、体のゆれのぶんのゆとりを足す（壊れた値では、足さない）
        let prop = reach.isFinite && reach > 0 && handsOrigin.isFinite ? (reach + max(handsOrigin, 0)) * 1.08 : 0
        let side = Double(max(reachSide, prop)) * scale - Double(width) / 2
        let top = Double(reachTop - upper) * scale
        // 描ける大きさに収める（上の余白は、描くときに下にも同じだけ足す）
        let sideLimit = Double(max(Self.maximumSide - width, 0) / 2)
        let topLimit = Double(max(Self.maximumSide - height, 0) / 2)
        return (Int(min(max(side, 0), sideLimit).rounded(.up)), Int(min(max(top, 0), topLimit).rounded(.up)))
    }
}

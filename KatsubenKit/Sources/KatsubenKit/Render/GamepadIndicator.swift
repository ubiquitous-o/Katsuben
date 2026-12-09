import CoreGraphics
import CoreImage
import Foundation

/// ある時刻の、ゲームコントローラーの図の状態。画面の隅に置く図は、これに合わせて塗り分ける
public struct GamepadIndicatorState: Equatable, Sendable {
    /// ボタンごとの強さ。押しているあいだは 1 で、離すと 0 へ戻る。GamepadButtons.all の順
    public var levels = [Double](repeating: 0, count: GamepadButtons.all.count)
    /// スティックの傾き（-1...1）。x は右が正、y は上が正
    public var leftStick = CGPoint.zero
    public var rightStick = CGPoint.zero
    /// トリガーの押し込み（0...1）
    public var leftTrigger = 0.0
    public var rightTrigger = 0.0

    /// ボタンを離してから、色が消えるまでの秒数。一瞬だけ押したボタンも、見えるようにする
    static let releaseFade = 0.2

    public init() {}

    public init(events: RecordedEvents, at time: Double) {
        let samples = events.gamepad
        guard let i = samples.index(at: time) else { return }
        let now = samples[i]
        leftStick = CGPoint(x: now.lx, y: now.ly)
        rightStick = CGPoint(x: now.rx, y: now.ry)
        leftTrigger = now.lt
        rightTrigger = now.rt
        for (n, button) in GamepadButtons.all.enumerated() {
            if now.buttons.contains(button) {
                levels[n] = 1
                continue
            }
            // 離したばかりなら、少しのあいだ色を残す。さかのぼって、離した時刻を探す
            var j = i
            while j > 0, time - samples[j].t < Self.releaseFade {
                if samples[j - 1].buttons.contains(button) {
                    levels[n] = max(0, 1 - (time - samples[j].t) / Self.releaseFade)
                    break
                }
                j -= 1
            }
        }
    }

    public func level(_ button: GamepadButtons) -> Double {
        guard let n = GamepadButtons.all.firstIndex(of: button) else { return 0 }
        return levels[n]
    }

    /// 何も押しておらず、スティックもトリガーも動いていない
    public var isIdle: Bool {
        levels.allSatisfy { $0 == 0 } && leftStick == .zero && rightStick == .zero && leftTrigger == 0 && rightTrigger == 0
    }
}

/// ゲームコントローラーの図を画像にする（合成スレッドから使う）。
/// 左に十字キー、右に 4 つのボタン、下に 2 本のスティック、上に左右のボタンとトリガー。
/// 押したボタンを色で塗り、スティックは倒した向きへ動かし、トリガーは押し込んだぶんだけ塗る
final class GamepadGlyph {
    /// 高さに対する幅の割合
    static let aspect: CGFloat = 1.5

    /// 何もしていないときの図は毎フレーム同じなので、持っておく
    private var idle: (height: Int, color: RGBA, image: CIImage)?

    func image(state: GamepadIndicatorState, height: CGFloat, color: RGBA) -> CIImage? {
        let h = Int(height.rounded())
        guard h >= 12, h < 4000 else { return nil }
        if state.isIdle, let idle, idle.height == h, idle.color == color { return idle.image }
        guard let image = draw(state: state, height: CGFloat(h), color: color) else { return nil }
        if state.isIdle { idle = (h, color, image) }
        return image
    }

    /// 図の中での、部品の位置と大きさ（図の左下が原点、上が正）
    struct Layout {
        let width: CGFloat
        let height: CGFloat

        init(height: CGFloat) {
            self.height = height
            width = (height * GamepadGlyph.aspect).rounded()
        }

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: width * x, y: height * y) }

        /// 右手側の 4 つのボタンの中心
        func face(_ button: GamepadButtons) -> CGPoint {
            let c = point(0.80, 0.585)
            let d = width * 0.068
            switch button {
            case .south: return CGPoint(x: c.x, y: c.y - d)
            case .east: return CGPoint(x: c.x + d, y: c.y)
            case .west: return CGPoint(x: c.x - d, y: c.y)
            default: return CGPoint(x: c.x, y: c.y + d)
            }
        }
        var faceRadius: CGFloat { width * 0.033 }

        var dpadCenter: CGPoint { point(0.20, 0.585) }
        /// 十字キーの、中心から先までの長さと、腕の幅
        var dpadReach: CGFloat { width * 0.085 }
        var dpadWidth: CGFloat { width * 0.055 }
        /// 十字キーの腕 1 本ぶんの範囲
        func dpadArm(_ button: GamepadButtons) -> CGRect {
            let c = dpadCenter, r = dpadReach, w = dpadWidth
            switch button {
            case .up: return CGRect(x: c.x - w / 2, y: c.y + w / 2, width: w, height: r - w / 2)
            case .down: return CGRect(x: c.x - w / 2, y: c.y - r, width: w, height: r - w / 2)
            case .left: return CGRect(x: c.x - r, y: c.y - w / 2, width: r - w / 2, height: w)
            default: return CGRect(x: c.x + w / 2, y: c.y - w / 2, width: r - w / 2, height: w)
            }
        }

        func stick(left: Bool) -> CGPoint { point(left ? 0.36 : 0.64, 0.40) }
        /// スティックの土台と、つまみの半径。つまみは、倒すと stickTravel だけ動く
        var stickBase: CGFloat { width * 0.065 }
        var stickCap: CGFloat { width * 0.043 }
        var stickTravel: CGFloat { width * 0.028 }

        func shoulder(left: Bool) -> CGRect {
            CGRect(x: width * (left ? 0.08 : 0.68), y: height * 0.80, width: width * 0.24, height: height * 0.07)
        }
        func trigger(left: Bool) -> CGRect {
            CGRect(x: width * (left ? 0.12 : 0.72), y: height * 0.89, width: width * 0.16, height: height * 0.11)
        }
        /// 中央の小さなボタン（左が options、右が menu）。
        /// ホームボタンは図に入れない（macOS がシステムの操作に使い、アプリに届かないことが多い）
        func center(_ button: GamepadButtons) -> CGRect {
            let w = width * 0.08, h = height * 0.07
            let x = button == .options ? 0.42 : 0.58
            return CGRect(x: width * x - w / 2, y: height * 0.66 - h / 2, width: w, height: h)
        }

        /// 本体の形。中央の胴と、左右の握り
        var body: CGPath {
            let main = CGPath(
                roundedRect: CGRect(x: 0, y: height * 0.24, width: width, height: height * 0.54),
                cornerWidth: height * 0.17, cornerHeight: height * 0.17, transform: nil
            )
            let grip = CGSize(width: width * 0.27, height: height * 0.72)
            let corner = grip.width * 0.48
            let left = CGPath(roundedRect: CGRect(origin: .zero, size: grip), cornerWidth: corner, cornerHeight: corner, transform: nil)
            let right = CGPath(roundedRect: CGRect(origin: CGPoint(x: width - grip.width, y: 0), size: grip), cornerWidth: corner, cornerHeight: corner, transform: nil)
            return main.union(left).union(right)
        }
    }

    private func draw(state: GamepadIndicatorState, height H: CGFloat, color: RGBA) -> CIImage? {
        let layout = Layout(height: H)
        let W = layout.width
        let line = max(1.5, H * 0.022)
        let pad = ceil(line + 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: Int(W + pad * 2), height: Int(H + pad * 2), bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        ctx.translateBy(x: pad, y: pad)

        let dark = RGBA(0.08, 0.08, 0.1, 0.85)
        let white = RGBA(1, 1, 1, 0.92)
        ctx.setLineWidth(line)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        /// 形を、本体の色で塗り、level のぶんだけ色を重ねて、白い線で縁取る。
        /// portion は、下から塗る割合（トリガーの押し込み）
        func shape(_ path: CGPath, level: Double, portion: Double = 1, outline: Bool = true) {
            // 下にあるものの色が透けないよう、本体の色に置き換えてから塗る
            ctx.saveGState()
            ctx.setBlendMode(.copy)
            ctx.addPath(path)
            ctx.setFillColor(dark.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            if level > 0.01, portion > 0.01 {
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                let box = path.boundingBoxOfPath
                ctx.setFillColor(color.withAlpha(level).cgColor)
                ctx.fill(CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height * min(1, portion)))
                ctx.restoreGState()
            }
            if outline {
                ctx.addPath(path)
                ctx.setStrokeColor(white.cgColor)
                ctx.strokePath()
            }
        }
        func capsule(_ rect: CGRect) -> CGPath {
            let r = min(rect.width, rect.height) / 2
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }
        func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
        }

        // 上側のトリガーとボタン。本体の後ろにあるので、先に描く
        for left in [true, false] {
            let amount = left ? state.leftTrigger : state.rightTrigger
            let rect = layout.trigger(left: left)
            let corner = rect.width * 0.22
            shape(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil), level: amount > 0 ? 1 : 0, portion: amount)
            shape(capsule(layout.shoulder(left: left)), level: state.level(left ? .leftShoulder : .rightShoulder))
        }

        shape(layout.body, level: 0)

        // 十字キー：押した向きの腕だけを塗る
        let c = layout.dpadCenter, reach = layout.dpadReach, arm = layout.dpadWidth
        let cross = CGPath(rect: CGRect(x: c.x - arm / 2, y: c.y - reach, width: arm, height: reach * 2), transform: nil)
            .union(CGPath(rect: CGRect(x: c.x - reach, y: c.y - arm / 2, width: reach * 2, height: arm), transform: nil))
        for button in [GamepadButtons.up, .down, .left, .right] {
            let level = state.level(button)
            guard level > 0.01 else { continue }
            ctx.setFillColor(color.withAlpha(level).cgColor)
            ctx.fill(layout.dpadArm(button))
        }
        ctx.addPath(cross)
        ctx.setStrokeColor(white.cgColor)
        ctx.strokePath()

        for button in [GamepadButtons.south, .east, .west, .north] {
            shape(circle(layout.face(button), layout.faceRadius), level: state.level(button))
        }
        ctx.setLineWidth(line * 0.85)
        shape(capsule(layout.center(.options)), level: state.level(.options))
        shape(capsule(layout.center(.menu)), level: state.level(.menu))
        ctx.setLineWidth(line)

        // スティック：土台の輪の中で、つまみが倒した向きへ動く。倒すか、押し込むと、つまみを塗る
        for left in [true, false] {
            let tilt = left ? state.leftStick : state.rightStick
            let magnitude = (tilt.x * tilt.x + tilt.y * tilt.y).squareRoot()
            let center = layout.stick(left: left)
            ctx.addPath(circle(center, layout.stickBase))
            ctx.setStrokeColor(white.withAlpha(0.55).cgColor)
            ctx.setLineWidth(line * 0.75)
            ctx.strokePath()
            ctx.setLineWidth(line)
            // 斜めいっぱいに倒すと、傾きの大きさが 1 を超える。1 に縮めてから、動かす
            let k = (magnitude > 1 ? 1 / magnitude : 1) * layout.stickTravel
            let cap = CGPoint(x: center.x + tilt.x * k, y: center.y + tilt.y * k)
            let pressed = state.level(left ? .leftStick : .rightStick)
            shape(circle(cap, layout.stickCap), level: max(pressed, Double(min(1, magnitude))))
        }

        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }
}

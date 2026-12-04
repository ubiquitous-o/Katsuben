import CoreGraphics
import CoreImage
import Foundation

/// ある時刻の、マウスの図の状態。画面の隅に置く図は、これに合わせて塗り分ける
public struct MouseIndicatorState: Equatable, Sendable {
    /// 各ボタンを押した強さ。押した瞬間が 1 で、すぐに 0 へ戻る
    public var left = 0.0
    public var right = 0.0
    /// ホイールのクリック
    public var middle = 0.0
    /// 左・右・ホイール以外のボタン
    public var side = 0.0
    /// スクロールまたはピンチの最中なら、その動き
    public var wheel: Wheel?
    /// 図に添える文字（押していた修飾キー、続けて押した回数の「×2」）
    public var label = ""

    public struct Wheel: Equatable, Sendable {
        public var kind: ScrollEvent.Kind
        /// 0 = 上（拡大）, 1 = 下（縮小）, 2 = 左, 3 = 右
        public var direction: Int
        /// 繰り返す動きの中の位置（0...1）
        public var phase: Double
        /// 動かしているあいだは 1。止めると 0 へ戻る
        public var strength: Double
    }

    /// ボタンを塗ったままにする秒数と、そこから消えるまでの秒数
    static let pressHold = 0.1
    static let pressFade = 0.3
    /// 文字を出しておく秒数
    static let labelHold = 0.7
    /// スクロールを止めてから、表示が消えるまでの秒数
    static let wheelFade = 0.3
    /// 矢印の動き 1 回ぶんの秒数
    static let wheelCycle = 0.5

    public init() {}

    public init(events: RecordedEvents, at time: Double) {
        // 文字は、いちばん新しい操作のものを出す
        var labelTime = -Double.infinity
        let window = max(Self.pressHold + Self.pressFade, Self.labelHold)
        for click in events.clicks where click.t <= time && time - click.t < window {
            let age = time - click.t
            let level = age < Self.pressHold ? 1 : max(0, 1 - (age - Self.pressHold) / Self.pressFade)
            switch click.button {
            case 0: left = max(left, level)
            case 1: right = max(right, level)
            case 2: middle = max(middle, level)
            default: side = max(side, level)
            }
            if age < Self.labelHold, click.t >= labelTime {
                label = Self.label(modifiers: click.modifiers ?? [], count: click.count ?? 1)
                labelTime = click.t
            }
        }
        var wheelTime = -Double.infinity
        for scroll in events.scrolls where scroll.t <= time && time < scroll.end + Self.wheelFade && scroll.t >= wheelTime {
            wheelTime = scroll.t
            let cycles = (time - scroll.t) / Self.wheelCycle
            wheel = Wheel(
                kind: scroll.kind,
                direction: ScrollEvent.direction(dx: scroll.dx, dy: scroll.dy),
                phase: cycles - cycles.rounded(.down),
                strength: time <= scroll.end ? 1 : max(0, 1 - (time - scroll.end) / Self.wheelFade)
            )
            if scroll.t >= labelTime {
                label = Self.label(modifiers: scroll.modifiers, count: 1)
                labelTime = scroll.t
            }
        }
    }

    /// ボタンもホイールも動いていない
    public var isIdle: Bool { left == 0 && right == 0 && middle == 0 && side == 0 && wheel == nil }

    static func label(modifiers: [String], count: Int) -> String {
        var parts: [String] = []
        if !modifiers.isEmpty { parts.append(modifiers.joined()) }
        if count >= 2 { parts.append("×\(count)") }
        return parts.joined(separator: " ")
    }
}

/// マウスの図を画像にする（合成スレッドから使う）。
/// 上側の左右がボタン、そのあいだがホイール。押したボタンと回したホイールを色で塗り、
/// スクロールの向きとピンチは、下側（手のひらの部分）に動く矢印と虫めがねで示す
final class MouseGlyph {
    /// 何もしていないときの図は毎フレーム同じなので、持っておく
    private var idle: (height: Int, color: RGBA, image: CIImage)?

    func image(state: MouseIndicatorState, height: CGFloat, color: RGBA) -> CIImage? {
        let h = Int(height.rounded())
        guard h >= 12, h < 4000 else { return nil }
        if state.isIdle, let idle, idle.height == h, idle.color == color { return idle.image }
        guard let image = draw(state: state, height: CGFloat(h), color: color) else { return nil }
        if state.isIdle { idle = (h, color, image) }
        return image
    }

    private func draw(state: MouseIndicatorState, height H: CGFloat, color: RGBA) -> CIImage? {
        let W = (H * 0.64).rounded()
        let line = max(1.5, H * 0.024)
        let pad = ceil(line + 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: Int(W + pad * 2), height: Int(H + pad * 2), bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        let dark = RGBA(0.08, 0.08, 0.1, 0.85)
        let white = RGBA(1, 1, 1, 0.92)
        let body = CGRect(x: pad, y: pad, width: W, height: H)
        let bodyPath = CGPath(roundedRect: body, cornerWidth: W * 0.46, cornerHeight: W * 0.46, transform: nil)
        // ボタンと手のひらの境目
        let split = body.maxY - H * 0.42
        let wheel = CGRect(x: body.midX - W * 0.1, y: body.maxY - H * 0.31, width: W * 0.2, height: H * 0.2)
        let wheelPath = CGPath(roundedRect: wheel, cornerWidth: wheel.width / 2, cornerHeight: wheel.width / 2, transform: nil)

        ctx.addPath(bodyPath)
        ctx.setFillColor(dark.cgColor)
        ctx.fillPath()
        ctx.setStrokeColor(white.cgColor)
        ctx.setLineWidth(line)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // 押したボタンを塗る
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        func fill(_ rect: CGRect, _ level: Double) {
            guard level > 0.01 else { return }
            ctx.setFillColor(color.withAlpha(level).cgColor)
            ctx.fill(rect)
        }
        fill(CGRect(x: body.minX, y: split, width: W / 2, height: body.maxY - split), state.left)
        fill(CGRect(x: body.midX, y: split, width: W / 2, height: body.maxY - split), state.right)
        // そのほかのボタンは、側面のボタンとして見せる
        fill(CGRect(x: body.minX, y: split - H * 0.2, width: W * 0.14, height: H * 0.16), state.side)

        ctx.move(to: CGPoint(x: body.minX, y: split))
        ctx.addLine(to: CGPoint(x: body.maxX, y: split))
        ctx.move(to: CGPoint(x: body.midX, y: body.maxY))
        ctx.addLine(to: CGPoint(x: body.midX, y: wheel.maxY))
        ctx.move(to: CGPoint(x: body.midX, y: wheel.minY))
        ctx.addLine(to: CGPoint(x: body.midX, y: split))
        ctx.strokePath()
        ctx.restoreGState()

        ctx.addPath(bodyPath)
        ctx.strokePath()

        // ホイール：クリックしたとき、回しているときに塗る
        let scrolling = state.wheel.flatMap { $0.kind == .scroll ? $0 : nil }
        let wheelLevel = max(state.middle, scrolling?.strength ?? 0)
        // 押したボタンの色がホイールに重ならないよう、本体の色に戻してから塗る
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.addPath(wheelPath)
        ctx.setFillColor(dark.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        if wheelLevel > 0.01 {
            ctx.addPath(wheelPath)
            ctx.setFillColor(color.withAlpha(wheelLevel).cgColor)
            ctx.fillPath()
        }
        if let scrolling, scrolling.direction < 2 {
            // 回しているあいだ、ホイールの溝が回す向きへ流れる
            ctx.saveGState()
            ctx.addPath(wheelPath)
            ctx.clip()
            let step = wheel.height / 3
            let turn = scrolling.phase * 2
            let shift = CGFloat(turn - turn.rounded(.down)) * step * (scrolling.direction == 0 ? 1 : -1)
            ctx.setStrokeColor(RGBA(0.08, 0.08, 0.1, scrolling.strength).cgColor)
            ctx.setLineWidth(line * 0.9)
            for i in -1...3 {
                let y = wheel.minY + step * (CGFloat(i) + 0.5) + shift
                ctx.move(to: CGPoint(x: wheel.minX, y: y))
                ctx.addLine(to: CGPoint(x: wheel.maxX, y: y))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.setStrokeColor(white.cgColor)
        ctx.setLineWidth(line)
        ctx.addPath(wheelPath)
        ctx.strokePath()

        // 手のひらの部分：スクロールの向きの矢印、ピンチの虫めがね
        if let motion = state.wheel {
            let phase = CGFloat(motion.phase)
            let alpha = motion.strength * (0.3 + 0.7 * sin(Double.pi * motion.phase))
            ctx.saveGState()
            ctx.setStrokeColor(color.withAlpha(alpha).cgColor)
            ctx.setLineWidth(line * 1.3)
            ctx.translateBy(x: body.midX, y: (body.minY + split) / 2 + H * 0.01)
            switch motion.kind {
            case .scroll:
                // 上向きの矢印を描き、向きに合わせて回す。矢印は向いている方へ流れる
                let angles: [CGFloat] = [0, .pi, .pi / 2, -.pi / 2]
                ctx.rotate(by: angles[min(max(motion.direction, 0), 3)])
                let a = W * 0.19
                let h = a * 0.8
                let travel = (phase - 0.5) * H * 0.12
                for offset in [-h * 0.55, h * 0.55] {
                    let y = travel + offset
                    ctx.move(to: CGPoint(x: -a, y: y - h / 2))
                    ctx.addLine(to: CGPoint(x: 0, y: y + h / 2))
                    ctx.addLine(to: CGPoint(x: a, y: y - h / 2))
                }
            case .pinch:
                // 拡大なら大きくなっていく「＋」、縮小なら小さくなっていく「−」
                let zoomIn = motion.direction == 0
                let scale = zoomIn ? 0.8 + 0.4 * phase : 1.2 - 0.4 * phase
                ctx.scaleBy(x: scale, y: scale)
                let r = W * 0.18
                let c = CGPoint(x: -r * 0.25, y: r * 0.25)
                ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                let k = r * 0.7071
                ctx.move(to: CGPoint(x: c.x + k, y: c.y - k))
                ctx.addLine(to: CGPoint(x: c.x + k + r * 0.75, y: c.y - k - r * 0.75))
                ctx.move(to: CGPoint(x: c.x - r * 0.5, y: c.y))
                ctx.addLine(to: CGPoint(x: c.x + r * 0.5, y: c.y))
                if zoomIn {
                    ctx.move(to: CGPoint(x: c.x, y: c.y - r * 0.5))
                    ctx.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.5))
                }
            }
            ctx.strokePath()
            ctx.restoreGState()
        }

        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }
}

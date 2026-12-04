import CoreGraphics
import CoreImage
import Foundation

/// 標準キャラクターの絵。丸い体に目と口があり、口の開きとまばたきを描き分ける。
/// 素材を用意しなくても、アバターをすぐ使えるようにするためのもの
final class AvatarGlyph {
    /// 口の開きを何段階で描き分けるか
    static let mouthSteps = 6
    /// 高さに対する幅の割合
    static let aspect: CGFloat = 0.9

    private struct Key: Hashable {
        var height: Int
        var mouth: Int
        var blink: Bool
        var color: RGBA
    }

    /// 同じ絵を毎フレーム描き直さないように、持っておく
    private var cache: [Key: CIImage] = [:]

    /// openness は口の開き（0...1）
    func image(height: CGFloat, openness: Double, blink: Bool, color: RGBA) -> CIImage? {
        let h = Int(height.rounded())
        guard h >= 16, h < 4000 else { return nil }
        let step = Int((min(max(openness, 0), 1) * Double(Self.mouthSteps)).rounded())
        let key = Key(height: h, mouth: step, blink: blink, color: color)
        if let hit = cache[key] { return hit }
        guard let image = draw(height: CGFloat(h), openness: Double(step) / Double(Self.mouthSteps), blink: blink, color: color) else { return nil }
        // 大きさや色を変えているあいだに、たまり続けないようにする
        if cache.count >= 96 { cache.removeAll() }
        cache[key] = image
        return image
    }

    private func draw(height H: CGFloat, openness: Double, blink: Bool, color: RGBA) -> CIImage? {
        let W = (H * Self.aspect).rounded()
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        // 以下は、高さ 100・幅 90 の升目で描く（左下が原点）
        let s = H / 100
        ctx.scaleBy(x: W / 90, y: s)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let ink = RGBA(0.13, 0.12, 0.18)
        let outline = color.mixed(with: ink, 0.55)
        let line: CGFloat = 2.6

        // 体：上を明るく、下を少し濃くする
        let body = CGRect(x: 5, y: 3, width: 80, height: 94)
        let bodyPath = CGPath(roundedRect: body, cornerWidth: 38, cornerHeight: 38, transform: nil)
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()
        let colors = [color.mixed(with: .white, 0.28).cgColor, color.cgColor, color.mixed(with: ink, 0.12).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 45, y: body.maxY), end: CGPoint(x: 45, y: body.minY), options: [])
        } else {
            ctx.setFillColor(color.cgColor)
            ctx.fill(body)
        }
        // つや
        ctx.setFillColor(RGBA(1, 1, 1, 0.22).cgColor)
        ctx.fillEllipse(in: CGRect(x: 17, y: 78, width: 22, height: 10))
        ctx.restoreGState()
        ctx.addPath(bodyPath)
        ctx.setStrokeColor(outline.cgColor)
        ctx.setLineWidth(line)
        ctx.strokePath()

        // ほほ
        ctx.setFillColor(RGBA(1, 0.42, 0.52, 0.42).cgColor)
        ctx.fillEllipse(in: CGRect(x: 13.5, y: 43, width: 11, height: 6.5))
        ctx.fillEllipse(in: CGRect(x: 65.5, y: 43, width: 11, height: 6.5))

        // 目
        for cx in [CGFloat(31), 59] {
            let cy: CGFloat = 59
            if blink {
                ctx.move(to: CGPoint(x: cx - 5.2, y: cy + 0.5))
                ctx.addQuadCurve(to: CGPoint(x: cx + 5.2, y: cy + 0.5), control: CGPoint(x: cx, y: cy - 5))
                ctx.setStrokeColor(ink.cgColor)
                ctx.setLineWidth(line)
                ctx.strokePath()
            } else {
                ctx.setFillColor(ink.cgColor)
                ctx.fillEllipse(in: CGRect(x: cx - 4.4, y: cy - 6.4, width: 8.8, height: 12.8))
                ctx.setFillColor(RGBA(1, 1, 1, 0.95).cgColor)
                ctx.fillEllipse(in: CGRect(x: cx - 0.4, y: cy + 1.2, width: 3.8, height: 3.8))
            }
        }

        // 口：閉じているときは笑った線、開くほど縦に大きくなる
        let mx: CGFloat = 45
        if openness < 0.01 {
            ctx.move(to: CGPoint(x: mx - 5.5, y: 43.5))
            ctx.addQuadCurve(to: CGPoint(x: mx + 5.5, y: 43.5), control: CGPoint(x: mx, y: 38.5))
            ctx.setStrokeColor(ink.cgColor)
            ctx.setLineWidth(line * 0.9)
            ctx.strokePath()
        } else {
            let o = CGFloat(openness)
            let w = 10 + 5 * o
            let h = 3 + 14 * o
            let mouth = CGRect(x: mx - w / 2, y: 44.5 - h, width: w, height: h)
            ctx.saveGState()
            ctx.addEllipse(in: mouth)
            ctx.clip()
            ctx.setFillColor(RGBA(0.45, 0.11, 0.17).cgColor)
            ctx.fill(mouth)
            // 舌
            ctx.setFillColor(RGBA(0.98, 0.50, 0.56).cgColor)
            ctx.fillEllipse(in: CGRect(x: mx - w * 0.42, y: mouth.minY - h * 0.35, width: w * 0.84, height: h * 0.7))
            ctx.restoreGState()
            ctx.addEllipse(in: mouth)
            ctx.setStrokeColor(ink.cgColor)
            ctx.setLineWidth(line * 0.7)
            ctx.strokePath()
        }

        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }
}

extension RGBA {
    /// other を amount（0...1）だけ混ぜた色。濃さ（アルファ）はそのまま
    func mixed(with other: RGBA, _ amount: Double) -> RGBA {
        let t = min(max(amount, 0), 1)
        return RGBA(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t, a)
    }
}

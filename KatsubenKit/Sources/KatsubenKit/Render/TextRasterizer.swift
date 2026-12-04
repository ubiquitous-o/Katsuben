import AppKit
import CoreImage
import CoreText

/// 文字入りの角丸ラベルを画像にする。結果はキャッシュする（合成スレッドから使う）
final class TextRasterizer {
    struct Style: Hashable {
        var fontSize: CGFloat
        var bold: Bool
        var textColor: RGBA
        var background: RGBA
        /// 文字の折り返し幅。0 で折り返さない
        var maxWidth: CGFloat
        var paddingX: CGFloat
        var paddingY: CGFloat
        var cornerRadius: CGFloat
    }

    private struct Key: Hashable {
        var text: String
        var style: Style
    }

    private var cache: [Key: CIImage] = [:]

    func image(text: String, style: Style) -> CIImage? {
        guard !text.isEmpty, style.fontSize >= 1 else { return nil }
        let key = Key(text: text, style: style)
        if let hit = cache[key] { return hit }
        guard let image = draw(text: text, style: style) else { return nil }
        if cache.count > 300 { cache.removeAll() }
        cache[key] = image
        return image
    }

    private func draw(text: String, style: Style) -> CIImage? {
        let font = NSFont.systemFont(ofSize: style.fontSize, weight: style.bold ? .semibold : .medium)
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &alignment) { pointer in
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: pointer)], 1)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.textColor.cgColor,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let limit = CGSize(width: style.maxWidth > 0 ? style.maxWidth : .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let fitted = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil, limit, nil)
        let textSize = CGSize(width: ceil(fitted.width) + 2, height: ceil(fitted.height) + 2)
        let width = Int(ceil(textSize.width + style.paddingX * 2))
        let height = Int(ceil(textSize.height + style.paddingY * 2))
        guard width > 0, height > 0, width < 16_000, height < 16_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if style.background.a > 0 {
            let radius = min(style.cornerRadius, CGFloat(min(width, height)) / 2)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setFillColor(style.background.cgColor)
            context.fillPath()
        }
        let textRect = CGRect(x: style.paddingX, y: style.paddingY, width: textSize.width, height: textSize.height)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), CGPath(rect: textRect, transform: nil), nil)
        CTFrameDraw(frame, context)
        guard let cg = context.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }
}

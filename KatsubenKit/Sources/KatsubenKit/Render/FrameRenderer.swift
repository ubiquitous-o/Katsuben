import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

extension RGBA {
    var ciColor: CIColor {
        CIColor(red: r, green: g, blue: b, alpha: a, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) ?? CIColor(red: r, green: g, blue: b, alpha: a)
    }

    func withAlpha(_ alpha: Double) -> RGBA { RGBA(r, g, b, a * alpha) }
}

/// 1 フレームを組み立てる。プレビューと書き出しで同じものを使う
final class FrameRenderer {
    private let text = TextRasterizer()

    func render(screen: CIImage?, camera: CIImage?, time: Double, state: RenderState, canvas: CGSize) -> CIImage {
        let m = state.manifest
        let layout = FrameLayout(canvas: canvas, source: m.media.size, settings: m.canvas)
        let canvasRect = CGRect(origin: .zero, size: canvas)
        let unit = layout.unit

        var output = background(m.canvas, rect: canvasRect)

        if let screen {
            // 影
            if m.canvas.shadow > 0.01, layout.frame.width < canvas.width - 2 || layout.frame.height < canvas.height - 2 {
                let shadow = roundedRect(layout.frame, radius: layout.cornerRadius, color: RGBA(0, 0, 0, 0.55 * m.canvas.shadow))
                    .applyingGaussianBlur(sigma: unit * 0.022)
                    .transformed(by: CGAffineTransform(translationX: 0, y: -unit * 0.012))
                output = shadow.composited(over: output)
            }

            let zoom = state.zoom.state(at: time)
            let crop = zoom.cropRect
            var content = placeScreen(screen, crop: crop, into: layout.frame)

            // カーソルの強調
            if m.cursor.highlight, let p = state.events.cursorPosition(at: time) {
                let c = layout.canvasPoint(p, crop: crop)
                content = disc(center: c, radius: unit * m.cursor.highlightSize, color: m.cursor.highlightColor, softness: 2)
                    .composited(over: content)
            }

            // クリックの波紋
            if m.cursor.showClicks {
                let life = 0.55
                for click in state.events.clicks where click.t <= time && time - click.t < life {
                    let p = (time - click.t) / life
                    let eased = 1 - pow(1 - p, 3)
                    let radius = unit * m.cursor.clickSize * (0.25 + 0.75 * eased)
                    let alpha = 1 - p
                    let c = layout.canvasPoint(CGPoint(x: click.x, y: click.y), crop: crop)
                    let thickness = max(2, unit * 0.004)
                    let outer = disc(center: c, radius: radius, color: m.cursor.clickColor.withAlpha(alpha), softness: 1.5)
                    let inner = disc(center: c, radius: max(0, radius - thickness), color: RGBA(1, 1, 1, 1), softness: 1.5)
                    let ring = outer.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: inner])
                    let fill = disc(center: c, radius: radius, color: m.cursor.clickColor.withAlpha(alpha * 0.22), softness: 1.5)
                    content = ring.composited(over: fill.composited(over: content))
                }
            }

            let mask = roundedRect(layout.frame, radius: layout.cornerRadius, color: .white)
            output = content.cropped(to: layout.frame).applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: output,
                kCIInputMaskImageKey: mask,
            ])
        }

        // カメラのワイプ
        if m.camera.enabled, let camera {
            output = wipe(camera, settings: m.camera, layout: layout, over: output)
        }

        // 字幕
        var captionTop: CGFloat = 0
        if m.captions.enabled, let caption = m.captions.segments.first(where: { $0.start <= time && time < $0.end }) {
            let size = unit * m.captions.size
            let style = TextRasterizer.Style(
                fontSize: size, bold: true, textColor: m.captions.textColor, background: m.captions.backgroundColor,
                maxWidth: canvas.width * 0.82, paddingX: size * 0.55, paddingY: size * 0.3, cornerRadius: size * 0.35
            )
            if let image = text.image(text: caption.text.trimmingCharacters(in: .whitespacesAndNewlines), style: style) {
                let x = (canvas.width - image.extent.width) / 2
                let y = unit * m.captions.bottomMargin
                output = image.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded())).composited(over: output)
                captionTop = y + image.extent.height
            }
        }

        // キー表示
        if m.keys.enabled {
            output = keyBadges(state: state, time: time, layout: layout, captionTop: captionTop, over: output)
        }

        // 声のクレジット表記
        if let credit = m.creditText {
            // 「最初の 5 秒」「最後の 5 秒」は、書き出した動画の時間で数える
            let alpha = m.credit.opacity(at: state.timeMap.output(source: time), start: 0, end: state.timeMap.outputDuration)
            if alpha > 0.01 {
                let size = unit * m.credit.size
                let style = TextRasterizer.Style(
                    fontSize: size, bold: false, textColor: RGBA(1, 1, 1, 0.95), background: RGBA(0, 0, 0, 0.5),
                    maxWidth: canvas.width * 0.6, paddingX: size * 0.6, paddingY: size * 0.32, cornerRadius: size * 0.4
                )
                if let image = text.image(text: credit, style: style) {
                    let origin = anchoredOrigin(m.credit.anchor, size: image.extent.size, margin: unit * 0.025, canvas: canvas)
                    var placed = image.transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
                    if alpha < 0.99 {
                        placed = placed.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
                    }
                    output = placed.composited(over: output)
                }
            }
        }

        return output.cropped(to: canvasRect)
    }

    // MARK: - 部品

    private func background(_ settings: CanvasSettings, rect: CGRect) -> CIImage {
        switch settings.background {
        case .solid:
            return CIImage(color: settings.colorA.ciColor).cropped(to: rect)
        case .gradient:
            let f = CIFilter.linearGradient()
            f.point0 = CGPoint(x: rect.minX, y: rect.maxY)
            f.point1 = CGPoint(x: rect.maxX, y: rect.minY)
            f.color0 = settings.colorA.ciColor
            f.color1 = settings.colorB.ciColor
            return (f.outputImage ?? CIImage(color: settings.colorA.ciColor)).cropped(to: rect)
        }
    }

    private func roundedRect(_ rect: CGRect, radius: CGFloat, color: RGBA) -> CIImage {
        let f = CIFilter.roundedRectangleGenerator()
        f.extent = rect
        f.radius = Float(min(radius, min(rect.width, rect.height) / 2))
        f.color = color.ciColor
        return f.outputImage ?? CIImage.empty()
    }

    private func disc(center: CGPoint, radius: CGFloat, color: RGBA, softness: CGFloat) -> CIImage {
        guard radius > 0 else { return CIImage.empty() }
        let f = CIFilter.radialGradient()
        f.center = center
        f.radius0 = Float(max(0, radius - softness))
        f.radius1 = Float(radius)
        f.color0 = color.ciColor
        f.color1 = CIColor(red: color.r, green: color.g, blue: color.b, alpha: 0)
        let r = radius + 1
        return (f.outputImage ?? CIImage.empty()).cropped(to: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }

    /// 拡大縮小して target にぴったり収める。縮小時は Lanczos でにじみを抑える
    private func fit(_ image: CIImage, source: CGRect, into target: CGRect) -> CIImage {
        guard source.width > 0, source.height > 0 else { return CIImage.empty() }
        let sx = target.width / source.width
        let sy = target.height / source.height
        let cropped = image.clampedToExtent().cropped(to: source)
        let scaled: CIImage
        if sy < 0.98 {
            scaled = cropped.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: sy,
                kCIInputAspectRatioKey: sx / sy,
            ])
        } else {
            scaled = cropped.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        }
        let e = scaled.extent
        return scaled.transformed(by: CGAffineTransform(translationX: target.minX - e.minX, y: target.minY - e.minY))
    }

    private func placeScreen(_ screen: CIImage, crop: CGRect, into frame: CGRect) -> CIImage {
        let e = screen.extent
        let source = CGRect(
            x: e.minX + crop.minX * e.width,
            y: e.minY + (1 - crop.maxY) * e.height,
            width: crop.width * e.width,
            height: crop.height * e.height
        )
        return fit(screen, source: source, into: frame)
    }

    private func anchoredOrigin(_ anchor: OverlayAnchor, size: CGSize, margin: CGFloat, canvas: CGSize) -> CGPoint {
        let x: CGFloat
        if anchor.isLeft {
            x = margin
        } else if anchor.isRight {
            x = canvas.width - margin - size.width
        } else {
            x = (canvas.width - size.width) / 2
        }
        let y = anchor.isTop ? canvas.height - margin - size.height : margin
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// 左右を反転（鏡）した映像
    private func mirrored(_ image: CIImage) -> CIImage {
        let e = image.extent
        return image.transformed(by: CGAffineTransform(translationX: e.minX * 2 + e.width, y: 0).scaledBy(x: -1, y: 1))
    }

    /// 切り抜きワイプで、カメラ映像の枠全体を置く場所。
    /// 位置と大きさの基準は、映像の枠ではなく人物が映っている範囲（personBox）：
    /// その範囲の高さが size になり、その範囲の端が画面の端（からの距離）に合う。
    /// だから枠そのものは画面の外へはみ出してよい。personBox が無ければ枠全体が基準。
    /// 下の位置では、体の切れ目が見えないように画面の下端へ付ける
    static func cutoutRect(settings: CameraSettings, cameraSize: CGSize, unit: CGFloat, canvas: CGSize) -> CGRect {
        let box = settings.personBox ?? PersonBox(x: 0, y: 0, width: 1, height: 1)
        let h = unit * settings.size
        guard h >= 4, cameraSize.width > 0, cameraSize.height > 0, box.width > 0.02, box.height > 0.02 else { return .null }
        // 鏡にするときは、範囲も左右を入れ替える。縦は下からの距離に直す
        let boxLeft = settings.mirrored ? 1 - box.x - box.width : box.x
        let boxBottom = 1 - box.y - box.height
        let scale = h / (box.height * cameraSize.height)
        let w = box.width * cameraSize.width * scale
        let margin = unit * settings.margin
        let x: CGFloat
        if settings.anchor.isLeft {
            x = margin
        } else if settings.anchor.isRight {
            x = canvas.width - margin - w
        } else {
            x = (canvas.width - w) / 2
        }
        let y = settings.anchor.isTop ? canvas.height - margin - h : 0
        return CGRect(
            x: (x - boxLeft * cameraSize.width * scale).rounded(),
            y: (y - boxBottom * cameraSize.height * scale).rounded(),
            width: (cameraSize.width * scale).rounded(),
            height: (cameraSize.height * scale).rounded()
        )
    }

    /// 人物だけを切り抜いたワイプ。背景は消す
    private func cutout(_ camera: CIImage, settings: CameraSettings, layout: FrameLayout, over base: CIImage) -> CIImage {
        let unit = layout.unit
        let rect = Self.cutoutRect(settings: settings, cameraSize: camera.extent.size, unit: unit, canvas: layout.canvas)
        guard !rect.isNull else { return base }
        let image = settings.mirrored ? mirrored(camera) : camera

        // 人物の領域（赤チャンネルが人物らしさ）。映像より粗いので、置く大きさに合わせて伸ばす
        let segmentation = CIFilter.personSegmentation()
        segmentation.inputImage = image
        segmentation.qualityLevel = 1
        guard let raw = segmentation.outputImage, !raw.extent.isEmpty, !raw.extent.isInfinite else { return base }
        // 影・ふちどり・本体で 3 回使う。推論が 1 回で済むように途中結果として持つ
        var mask = fit(raw.insertingIntermediate(), source: raw.extent, into: rect).cropped(to: rect)

        if rect.minY > 0.5 {
            // 下端が宙に浮く位置では、体の切れ目をぼかして消す
            let gradient = CIFilter.linearGradient()
            gradient.point0 = CGPoint(x: rect.minX, y: rect.minY)
            gradient.point1 = CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.14)
            gradient.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)
            gradient.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
            if let fade = gradient.outputImage?.cropped(to: rect) {
                mask = mask.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: fade])
            }
        }

        func tinted(_ mask: CIImage, color: RGBA, in area: CGRect) -> CIImage {
            CIImage(color: color.ciColor).cropped(to: area).applyingFilter("CIBlendWithRedMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: mask,
            ]).cropped(to: area)
        }

        var out = base
        let shadow = tinted(mask, color: RGBA(0, 0, 0, 0.45), in: rect)
            .applyingGaussianBlur(sigma: unit * 0.012)
            .transformed(by: CGAffineTransform(translationX: 0, y: -unit * 0.006))
        out = shadow.composited(over: out)

        // ふちどり：人物の領域を太らせて、その色で塗る
        let b = unit * settings.border
        if b >= 0.5 {
            let outer = rect.insetBy(dx: -b, dy: -b)
            let grown = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: b]).cropped(to: outer)
            out = tinted(grown, color: settings.borderColor, in: outer).composited(over: out)
        }

        let person = fit(image, source: image.extent, into: rect).cropped(to: rect)
        return person.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: out,
            kCIInputMaskImageKey: mask,
        ])
    }

    private func wipe(_ camera: CIImage, settings: CameraSettings, layout: FrameLayout, over base: CIImage) -> CIImage {
        if settings.shape == .cutout {
            return cutout(camera, settings: settings, layout: layout, over: base)
        }
        let unit = layout.unit
        let d = (unit * settings.size).rounded()
        guard d >= 4 else { return base }
        let e = camera.extent
        let side = min(e.width, e.height)
        let square = CGRect(x: e.midX - side / 2, y: e.midY - side / 2, width: side, height: side)
        let origin = anchoredOrigin(settings.anchor, size: CGSize(width: d, height: d), margin: unit * settings.margin, canvas: layout.canvas)
        let rect = CGRect(origin: origin, size: CGSize(width: d, height: d))

        var image = camera
        var source = square
        if settings.mirrored {
            // 映像全体を左右反転してから、同じ中央の正方形を切り出す
            image = mirrored(camera)
            source = CGRect(x: image.extent.midX - side / 2, y: image.extent.midY - side / 2, width: side, height: side)
        }
        let placed = fit(image, source: source, into: rect).cropped(to: rect)

        let radius: CGFloat
        switch settings.shape {
        case .circle: radius = d / 2
        case .rounded: radius = d * 0.2
        case .square, .cutout: radius = 0
        }
        var out = base
        let shadow = roundedRect(rect, radius: radius, color: RGBA(0, 0, 0, 0.45))
            .applyingGaussianBlur(sigma: unit * 0.012)
            .transformed(by: CGAffineTransform(translationX: 0, y: -unit * 0.006))
        out = shadow.composited(over: out)
        let b = unit * settings.border
        if b >= 0.5 {
            let outer = rect.insetBy(dx: -b, dy: -b)
            out = roundedRect(outer, radius: radius > 0 ? radius + b : 0, color: settings.borderColor).composited(over: out)
        }
        let mask = roundedRect(rect, radius: radius, color: .white)
        return placed.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: out,
            kCIInputMaskImageKey: mask,
        ])
    }

    private func keyBadges(state: RenderState, time: Double, layout: FrameLayout, captionTop: CGFloat, over base: CIImage) -> CIImage {
        let settings = state.manifest.keys
        let hold = max(0.2, settings.hold)
        let fade = 0.25
        let visible = state.badges.filter { $0.start <= time && time < $0.end + hold }.suffix(4)
        guard !visible.isEmpty else { return base }

        let unit = layout.unit
        let size = unit * settings.size
        let style = TextRasterizer.Style(
            fontSize: size, bold: true, textColor: .white, background: RGBA(0.08, 0.08, 0.1, 0.82),
            maxWidth: 0, paddingX: size * 0.5, paddingY: size * 0.26, cornerRadius: size * 0.38
        )
        var images: [(CIImage, Double)] = []
        for badge in visible {
            guard let image = text.image(text: badge.text(at: time), style: style) else { continue }
            let remaining = badge.end + hold - time
            images.append((image, min(1, max(0, remaining / fade))))
        }
        guard !images.isEmpty else { return base }

        let gap = size * 0.3
        let totalWidth = images.reduce(0) { $0 + $1.0.extent.width } + gap * CGFloat(images.count - 1)
        let height = images.map { $0.0.extent.height }.max() ?? 0
        var origin = anchoredOrigin(settings.anchor, size: CGSize(width: totalWidth, height: height), margin: unit * 0.045, canvas: layout.canvas)
        // 字幕と重なる位置なら、その上へ逃がす
        if settings.anchor == .bottomCenter, captionTop > 0 {
            origin.y = max(origin.y, captionTop + size * 0.35)
        }
        var out = base
        var x = origin.x
        for (image, alpha) in images {
            var placed = image.transformed(by: CGAffineTransform(translationX: x.rounded(), y: origin.y))
            if alpha < 0.999 {
                placed = placed.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
            }
            out = placed.composited(over: out)
            x += image.extent.width + gap
        }
        return out
    }
}

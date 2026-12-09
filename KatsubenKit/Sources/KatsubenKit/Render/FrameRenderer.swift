import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO

extension RGBA {
    var ciColor: CIColor {
        CIColor(red: r, green: g, blue: b, alpha: a, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) ?? CIColor(red: r, green: g, blue: b, alpha: a)
    }

    func withAlpha(_ alpha: Double) -> RGBA { RGBA(r, g, b, a * alpha) }
}

/// 1 フレームを組み立てる。プレビューと書き出しで同じものを使う
final class FrameRenderer {
    private let text = TextRasterizer()
    private let mouse = MouseGlyph()
    private let gamepad = GamepadGlyph()

    /// model は、この時刻の 3D モデルの絵（背景は透明）。3D モデルのアバターのときだけ渡す
    func render(screen: CIImage?, camera: CIImage?, time: Double, state: RenderState, canvas: CGSize, model: CIImage? = nil) -> CIImage {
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

        // アバター、またはカメラのワイプ。アバターを出すあいだは、カメラ映像は出さない
        if m.avatar.enabled {
            output = avatar(time: time, state: state, layout: layout, model: model, over: output)
        } else if m.camera.enabled, let camera {
            output = wipe(camera, settings: m.camera, state: state, layout: layout, over: output)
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

        // マウス操作（画面の隅のマウスの図）、またはゲームコントローラーの操作（コントローラーの図）。
        // その操作の記録が無い録画では、出さない
        if m.mouse.enabled {
            switch m.mouse.device {
            case .mouse:
                if !(state.events.clicks.isEmpty && state.events.scrolls.isEmpty) {
                    output = mouseIndicator(state: state, time: time, layout: layout, over: output)
                }
            case .gamepad:
                if !state.events.gamepad.isEmpty {
                    output = gamepadIndicator(state: state, time: time, layout: layout, over: output)
                }
            }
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

    /// 人物の領域（赤チャンネルが人物らしさ）を、映像の source の範囲が rect に重なるように置く。
    /// 領域の境目はあいまいで、そのまま使うと背景がもやのように残る。
    /// あいまいな部分を切り捨て、輪郭を少し内側へ寄せて、背景の色が残らないようにする
    private func personMask(of image: CIImage, source: CGRect, into rect: CGRect, unit: CGFloat) -> CIImage? {
        let segmentation = CIFilter.personSegmentation()
        segmentation.inputImage = image
        segmentation.qualityLevel = 1
        let e = image.extent
        guard let raw = segmentation.outputImage, !raw.extent.isEmpty, !raw.extent.isInfinite, e.width > 0, e.height > 0 else { return nil }
        // 領域は映像より粗い。映像の中の範囲を、領域の中の範囲に読み替えて伸ばす
        let sx = raw.extent.width / e.width
        let sy = raw.extent.height / e.height
        let rawSource = CGRect(
            x: raw.extent.minX + (source.minX - e.minX) * sx, y: raw.extent.minY + (source.minY - e.minY) * sy,
            width: source.width * sx, height: source.height * sy
        )
        // 何度か使う。推論が 1 回で済むように途中結果として持つ
        let placed = fit(raw.insertingIntermediate(), source: rawSource, into: rect).cropped(to: rect)
        // 人物らしさが lo より低いところは 0、hi より高いところは 1 にする
        let lo = 0.5, hi = 0.75
        let gain = 1 / (hi - lo)
        let hard = placed
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: -lo * gain, y: 0, z: 0, w: 0),
            ])
            .applyingFilter("CIColorClamp")
        // 端で削れないよう、外側へ延ばしてから縮める。最後に、ぎざぎざにならない程度にだけなじませる
        return hard.clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: max(1, unit * 0.0015)])
            .applyingGaussianBlur(sigma: max(0.6, unit * 0.0007))
            .cropped(to: rect)
    }

    /// 人物だけを切り抜いたワイプ。背景は消す
    private func cutout(_ camera: CIImage, settings: CameraSettings, layout: FrameLayout, over base: CIImage) -> CIImage {
        let unit = layout.unit
        let rect = Self.cutoutRect(settings: settings, cameraSize: camera.extent.size, unit: unit, canvas: layout.canvas)
        guard !rect.isNull else { return base }
        let image = settings.mirrored ? mirrored(camera) : camera
        guard var mask = personMask(of: image, source: image.extent, into: rect, unit: unit) else { return base }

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

        // 影は付けない（人物のまわりに、もやのように見えるため）。区切りが要るときは、ふちどりを使う
        var out = base

        // ふちどり：人物の領域を太らせて、その色で塗る
        let b = unit * settings.border
        if b >= 0.5 {
            let outer = rect.insetBy(dx: -b, dy: -b)
            let grown = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: b]).cropped(to: outer)
            let outline = CIImage(color: settings.borderColor.ciColor).cropped(to: outer).applyingFilter("CIBlendWithRedMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: grown,
            ]).cropped(to: outer)
            out = outline.composited(over: out)
        }

        let person = fit(image, source: image.extent, into: rect).cropped(to: rect)
        return person.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: out,
            kCIInputMaskImageKey: mask,
        ])
    }

    /// 図形ワイプの中身。設定によって、人物の後ろを画像に差し替える・ぼかす
    private func wipeContent(_ image: CIImage, source: CGRect, rect: CGRect, settings: CameraSettings, backdrop: CIImage?, unit: CGFloat) -> CIImage {
        let placed = fit(image, source: source, into: rect).cropped(to: rect)
        let replacement = settings.backdropKind == .image ? backdrop : nil
        let blur = settings.backdropBlurAmount
        guard replacement != nil || blur > 0.001,
              let mask = personMask(of: image, source: source, into: rect, unit: unit) else { return placed }
        var back = placed
        if let replacement, replacement.extent.width > 0, replacement.extent.height > 0 {
            // 画像は、縦横比を保ったまま枠を埋める（はみ出す分は切る）
            let e = replacement.extent
            let scale = max(rect.width / e.width, rect.height / e.height)
            let w = rect.width / scale, h = rect.height / scale
            back = fit(replacement, source: CGRect(x: e.midX - w / 2, y: e.midY - h / 2, width: w, height: h), into: rect).cropped(to: rect)
        }
        if blur > 0.001 {
            back = back.clampedToExtent().applyingGaussianBlur(sigma: rect.width * 0.06 * blur).cropped(to: rect)
        }
        return placed.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: back,
            kCIInputMaskImageKey: mask,
        ]).cropped(to: rect)
    }

    /// ワイプの背景に使う画像。同じ画像を毎フレーム読み直さないように、持っておく
    private var backdropCache: (url: URL, stamp: Double, image: CIImage?)?

    private func backdropImage(_ state: RenderState) -> CIImage? {
        guard let url = state.backdropURL else { return nil }
        let stamp = state.manifest.camera.backdropStamp ?? 0
        if let cache = backdropCache, cache.url == url, cache.stamp == stamp { return cache.image }
        var image: CIImage?
        // 大きな写真でも重くならないよう、縮めて読む
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ]
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            image = CIImage(cgImage: cg)
        }
        backdropCache = (url, stamp, image)
        return image
    }

    private func wipe(_ camera: CIImage, settings: CameraSettings, state: RenderState, layout: FrameLayout, over base: CIImage) -> CIImage {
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
        let placed = wipeContent(image, source: source, rect: rect, settings: settings, backdrop: backdropImage(state), unit: unit)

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

    // MARK: - アバター

    /// キャラ素材の部品の絵。同じ絵を毎フレーム読み直さないように、持っておく
    private var partCache: (stamp: Double, images: [URL: CIImage]) = (0, [:])

    private func partImage(_ url: URL, stamp: Double) -> CIImage? {
        // 素材を読み込み直したら、捨てて読み直す。部品を次々に選び替えても、増えすぎないようにする
        if partCache.stamp != stamp || partCache.images.count > 400 { partCache = (stamp, [:]) }
        if let image = partCache.images[url] { return image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let image = CIImage(cgImage: cg)
        partCache.images[url] = image
        return image
    }

    /// キャラ素材の部品を重ねた絵。口の開きと目の閉じ具合に合うコマを選ぶ
    private func characterImage(_ look: AvatarCharacterLook, mouth: Double, blink: Double, talking: Bool, stamp: Double) -> CIImage? {
        let rect = CGRect(origin: .zero, size: look.size)
        var output: CIImage?
        for part in look.layers(mouth: mouth, blink: blink, talking: talking) {
            guard var layer = partImage(part.url, stamp: stamp) else { continue }
            // 大きさの違う絵が混じっていたら、絵の大きさに合わせる
            let e = layer.extent
            if e.size != look.size, e.width > 0, e.height > 0 {
                layer = layer.transformed(by: CGAffineTransform(scaleX: look.size.width / e.width, y: look.size.height / e.height))
            }
            if part.opacity < 0.999 {
                layer = layer.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(part.opacity, 0))])
            }
            guard let below = output else {
                output = layer
                continue
            }
            if let blend = part.blend, let filter = CIFilter(name: blend) {
                // 乗算などの重ね方。下の絵がある所にだけ効かせる（背景の透明な所に色が付かないようにする）
                filter.setValue(layer, forKey: kCIInputImageKey)
                filter.setValue(below, forKey: kCIInputBackgroundImageKey)
                let blended = (filter.outputImage ?? below).cropped(to: rect)
                output = blended.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: below])
                    .composited(over: below)
            } else {
                output = layer.composited(over: below)
            }
        }
        return output?.cropped(to: rect)
    }

    /// アバターを置く場所（動きを付ける前）。size は絵の大きさ
    static func avatarOrigin(settings: AvatarSettings, size: CGSize, unit: CGFloat, canvas: CGSize) -> CGPoint {
        let mx = unit * settings.marginX
        let my = unit * settings.marginY
        let x: CGFloat
        if settings.anchor.isLeft {
            x = mx
        } else if settings.anchor.isRight {
            x = canvas.width - mx - size.width
        } else {
            x = (canvas.width - size.width) / 2
        }
        let y = settings.anchor.isTop ? canvas.height - my - size.height : my
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// 3D モデルの絵を描く大きさ（ピクセル）。出せない大きさなら nil
    static func avatarModelSize(settings: AvatarSettings, canvas: CGSize) -> (width: Int, height: Int)? {
        let h = (min(canvas.width, canvas.height) * settings.size).rounded()
        guard h.isFinite, h >= 16, h <= 8192 else { return nil }
        return (max(Int((h * AvatarSettings.aspect(zoom: settings.zoom)).rounded()), 1), Int(h))
    }

    /// 3D モデルの絵の、表示範囲の外に足す余白（ピクセル）。腕を広げたり上げたりしても切れないようにする。
    /// 余白は、モデルの体つきからモデルが決める（腕の長いモデル、頭や手の大きいモデルは、広くなる）。
    /// 画面の外は映らないので、画面の大きさより広くはしない。
    /// hands は、手もとの動き。大きくした小道具・動かした小道具が切れないように、余白を広げる
    static func avatarModelPadding(model: (any AvatarModelSource)?, zoom: Double, width: Int, height: Int, canvas: CGSize, hands: AvatarHandMotion? = nil) -> (side: Int, top: Int) {
        let padding = model?.padding(zoom: zoom, width: width, height: height, hands: hands) ?? avatarModelPadding(zoom: zoom, width: width, height: height)
        let side = min(max(padding.side, 0), max(Int(canvas.width.rounded(.up)), 0))
        let top = min(max(padding.top, 0), max(Int(canvas.height.rounded(.up)), 0))
        return (side, top)
    }

    /// モデルの体つきがわからないときの余白。
    /// 人の体のおおよその寸法（両腕を広げた幅は身長くらい、上げた手は身長の 1.2 倍くらい）から決める。
    /// 顔に寄った範囲では余白が大きくなりすぎるので、表示範囲の大きさに応じて頭打ちにする
    static func avatarModelPadding(zoom: Double, width: Int, height: Int) -> (side: Int, top: Int) {
        guard width > 0, height > 0 else { return (0, 0) }
        let z = min(max(zoom, 0), 1)
        // 身長を 1 とした、映す範囲の下の端。3D の側の区切り（足もと・腰・胸・あごの下）と同じ
        let stops: [(Double, Double)] = [(0, -0.02), (0.5, 0.48), (0.75, 0.694), (1, 0.842)]
        var bottom = stops[stops.count - 1].1
        for (a, b) in zip(stops, stops.dropFirst()) where z <= b.0 {
            bottom = a.1 + (b.1 - a.1) * (z - a.0) / (b.0 - a.0)
            break
        }
        let upper = 1 + (1 - bottom) * 0.06
        // 身長のピクセル数
        let body = Double(height) / (upper - bottom)
        let side = min(max(0.52 * body - Double(width) / 2, 0), Double(height) * 1.2)
        let top = min(max((1.24 - upper) * body, 0), Double(height) * 0.8)
        return (Int(side.rounded()), Int(top.rounded()))
    }

    /// time の、カメラ映像から読み取った姿勢。口の開きには、口の感度を掛ける（感度 50% で、そのまま）。
    /// カメラ映像から動かさない（またはまだ調べ終えていない）なら nil
    static func avatarBodyPose(time: Double, state: RenderState) -> AvatarBodyPose? {
        let settings = state.manifest.avatar
        guard settings.motionMode == .camera, var pose = state.avatarBody?.pose(at: time) else { return nil }
        let gain = Float(pow(2, (min(max(settings.sensitivity, 0), 1) - 0.5) * 2))
        pose.mouth = min(pose.mouth * gain, 1)
        return pose
    }

    /// time の 3D モデルの絵の注文。3D モデルのアバターを出さないなら nil
    static func avatarModelRequest(time: Double, state: RenderState, canvas: CGSize) -> AvatarModelRequest? {
        let settings = state.manifest.avatar
        guard settings.enabled, settings.kind == .vrm, state.avatarModel != nil,
              let size = avatarModelSize(settings: settings, canvas: canvas)
        else { return nil }
        // 速度を変えたクリップは音を消している。口も動かさない
        let voiced = state.timeMap.rate(source: time) == 1
        let track = state.avatar
        let padding = avatarModelPadding(model: state.avatarModel, zoom: settings.zoom, width: size.width, height: size.height, canvas: canvas, hands: state.avatarHands)
        return AvatarModelRequest(
            time: time, width: size.width, height: size.height, side: padding.side, top: padding.top, zoom: settings.zoom,
            mouth: voiced ? track.mouthOpenness(at: time) : 0,
            blink: track.blinkAmount(at: time),
            hop: voiced ? track.hop(at: time) : 0,
            talk: voiced ? track.talkAmount(at: time) : 0,
            motion: settings.motionAmount,
            mode: settings.motionMode,
            cue: voiced ? track.cue(at: time) : .none,
            yaw: settings.yaw, pitch: settings.pitch, light: settings.light,
            body: avatarBodyPose(time: time, state: state),
            // 音を消している所（速度を変えたクリップ）では、待機の動きだけ
            gesture: settings.motionMode == .auto ? (voiced ? state.avatarMotion?.pose(at: time) : state.avatarMotion?.idlePose(at: time)) : nil,
            hands: state.avatarHands?.pose(at: time)
        )
    }

    /// 3D モデルの絵を、決まった大きさにして置く。体の途中で切れる範囲では、下の端をぼかして消す。
    /// 絵には、表示範囲の外の余白（左右に side ずつ、上に top）が付いている。返す絵の原点は、余白を含めた左下
    private func placedModel(_ source: CIImage, model: (any AvatarModelSource)?, hands: AvatarHandMotion?, settings: AvatarSettings, height h: CGFloat, canvas: CGSize) -> (image: CIImage, side: CGFloat)? {
        let e = source.extent
        guard e.width > 0, e.height > 0, !e.isInfinite else { return nil }
        let w = (h * AvatarSettings.aspect(zoom: settings.zoom)).rounded()
        let padding = Self.avatarModelPadding(model: model, zoom: settings.zoom, width: Int(w), height: Int(h), canvas: canvas, hands: hands)
        let side = CGFloat(padding.side)
        let rect = CGRect(x: 0, y: 0, width: w + side * 2, height: h + CGFloat(padding.top))
        var placed = fit(source, source: e, into: rect).cropped(to: rect)
        if settings.mirrored { placed = mirrored(placed) }
        // 全身に近いほど、ぼかす幅を小さくする（足もとは消さない）
        let fade = h * 0.1 * min(max(settings.zoom / 0.25, 0), 1)
        guard fade >= 1 else { return (placed, side) }
        let mask = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
            "inputPoint1": CIVector(x: 0, y: fade),
            "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
        ])?.outputImage?.cropped(to: rect)
        guard let mask else { return (placed, side) }
        return (placed.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: mask,
        ]).cropped(to: rect), side)
    }

    /// 声に合わせて口が動くキャラクター。カメラ映像の代わりに出す
    private func avatar(time: Double, state: RenderState, layout: FrameLayout, model: CIImage?, over base: CIImage) -> CIImage {
        let settings = state.manifest.avatar
        let unit = layout.unit
        let h = (unit * settings.size).rounded()
        guard h.isFinite, h >= 16, h <= 8192 else { return base }

        // 3D モデルは、動きも 3D の側で付けてある。置くだけ
        if settings.kind == .vrm, let model, let placed = placedModel(model, model: state.avatarModel, hands: state.avatarHands, settings: settings, height: h, canvas: layout.canvas) {
            // 置く場所は、表示範囲で決める。余白のぶんは、その外へはみ出す
            let area = CGSize(width: placed.image.extent.width - placed.side * 2, height: h)
            let origin = Self.avatarOrigin(settings: settings, size: area, unit: unit, canvas: layout.canvas)
            return placed.image.transformed(by: CGAffineTransform(translationX: origin.x - placed.side, y: origin.y)).composited(over: base)
        }

        // 速度を変えたクリップは音を消している。口も動かさない
        let voiced = state.timeMap.rate(source: time) == 1
        let track = state.avatar
        // カメラ映像から動かすときは、映っている人の口・目を写す。顔が映っていないあいだは、声から
        let body = Self.avatarBodyPose(time: time, state: state)
        let seenFace = Double(body?.face ?? 0)
        let voice = voiced ? track.mouthOpenness(at: time) : 0
        let openness = voice + (Double(body?.mouth ?? 0) - voice) * seenFace
        let blink = max(track.blinkAmount(at: time), Double(body?.eyes ?? 0) * seenFace)

        /// 素材の絵を、決まった高さにして置く
        func placed(_ source: CIImage) -> CIImage? {
            let e = source.extent
            guard e.width > 0, e.height > 0, !e.isInfinite else { return nil }
            let rect = CGRect(x: 0, y: 0, width: (e.width * h / e.height).rounded(), height: h)
            let fitted = fit(source, source: e, into: rect).cropped(to: rect)
            return settings.mirrored ? mirrored(fitted) : fitted
        }

        // 素材がまだ選ばれていない（または、この Mac に素材が無い）あいだは、何も出さない
        var image: CIImage?
        switch settings.kind {
        case .character:
            if var look = state.avatarLook {
                // 気分に合わせて、目や眉を差し替える（差し替えを設定した気分だけ）
                // 顔が映っているあいだは、映っている人の笑顔で決める
                var mood: AvatarMood.Kind? = voiced ? track.mood(at: time).dominant : nil
                if seenFace > 0.5 { mood = (body?.smile ?? 0) > 0.6 ? .joy : nil }
                if let mood, let changed = state.avatarMoodLooks[mood] { look = changed }
                let talking = voiced && track.isTalking(at: time)
                image = characterImage(look, mouth: openness, blink: blink, talking: talking, stamp: settings.stamp ?? 0)
                    .flatMap(placed)
            }
        case .vrm:
            break
        }
        guard var image else { return base }
        let size = image.extent.size

        // 動き：呼吸でわずかに伸び縮みし、話しているあいだは左右にゆれ、話し始めに 1 回弾む。
        // 強く言った所で小さく跳ね、問いかけでかしげ、喜びで弾み、悲しみで沈む。
        // 足もと（下端の中央）は動かさない
        let amount = settings.motionAmount
        var lift: CGFloat = 0
        var slide: CGFloat = 0
        if amount > 0.001 {
            let cue = voiced ? track.cue(at: time) : .none
            let mood = cue.mood
            let energy = 1 + 0.5 * mood.energy
            let talk = voiced ? track.talkAmount(at: time) : 0
            var breath = 1 + 0.012 * amount * sin(time * 2 * .pi / 3.4)
            var sway = 0.022 * amount * talk * energy * sin(time * 2 * .pi / 1.3)
            // 画面の上で、左右どちらへかしげるか（左右反転していたら逆）
            let flip: Double = settings.mirrored ? -1 : 1
            sway += 0.06 * amount * mood.question * flip
            breath *= 1 + amount * (0.02 * mood.surprise - 0.02 * mood.sorrow + 0.012 * cue.emphasis)
            if voiced {
                lift = unit * amount * (0.024 * track.hop(at: time) + 0.01 * cue.emphasis
                    + 0.014 * mood.joy * talk * abs(sin(time * 2 * .pi / 1.0)))
            }
            if let body {
                // カメラ映像の人の動き：体と頭の傾き、左右・上下への動き
                let follow = min(0.4 + amount, 1.4)
                let seen = Double(body.torso)
                let tilt = Double(body.lean) * 0.6 + Double(body.headRoll) * Double(body.head) * 0.4
                sway = sway * (1 - seen) + tilt * follow * seen * flip
                slide = size.width * 0.3 * CGFloat(Double(body.shiftX) * follow * seen * flip)
                lift = lift * (1 - seen) + size.height * 0.08 * CGFloat(Double(body.shiftY) * follow * seen)
            }
            image = image.transformed(by: CGAffineTransform(translationX: size.width / 2, y: 0)
                .rotated(by: sway)
                .scaledBy(x: 1 / breath, y: breath)
                .translatedBy(x: -size.width / 2, y: 0))
        }
        let origin = Self.avatarOrigin(settings: settings, size: size, unit: unit, canvas: layout.canvas)
        return image.transformed(by: CGAffineTransform(translationX: origin.x + slide, y: origin.y + lift)).composited(over: base)
    }

    /// 画面の隅にマウスの図を置く。押したボタンとホイールの動きを、その図の上で見せる
    private func mouseIndicator(state: RenderState, time: Double, layout: FrameLayout, over base: CIImage) -> CIImage {
        let settings = state.manifest.mouse
        let unit = layout.unit
        let status = MouseIndicatorState(events: state.events, at: time)
        guard let glyph = mouse.image(state: status, height: unit * settings.size, color: settings.color) else { return base }
        let size = glyph.extent.size
        let origin = anchoredOrigin(settings.anchor, size: size, margin: unit * 0.03, canvas: layout.canvas)
        var out = glyph.transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y)).composited(over: base)

        // 修飾キーと「×2」は、図の内側（画面の中央寄り）に添える
        let font = size.height * 0.17
        let style = TextRasterizer.Style(
            fontSize: font, bold: true, textColor: .white, background: RGBA(0.08, 0.08, 0.1, 0.82),
            maxWidth: 0, paddingX: font * 0.45, paddingY: font * 0.2, cornerRadius: font * 0.4
        )
        if let label = text.image(text: status.label, style: style) {
            let edge = unit * 0.01
            let centered = origin.x + (size.width - label.extent.width) / 2
            let x = min(max(centered, edge), layout.canvas.width - label.extent.width - edge)
            let gap = font * 0.35
            let y = settings.anchor.isTop ? origin.y - gap - label.extent.height : origin.y + size.height + gap
            out = label.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded())).composited(over: out)
        }
        return out
    }

    /// コントローラーの図の高さ。マウスの図と同じ「サイズ」でも、部品が細かいので、少し大きく描く
    static func gamepadHeight(settings: MouseOverlaySettings, unit: CGFloat) -> CGFloat {
        unit * settings.size * 1.3
    }

    /// 画面の隅にゲームコントローラーの図を置く。押したボタン、スティック、トリガーの動きを、その図の上で見せる
    private func gamepadIndicator(state: RenderState, time: Double, layout: FrameLayout, over base: CIImage) -> CIImage {
        let settings = state.manifest.mouse
        let unit = layout.unit
        let status = GamepadIndicatorState(events: state.events, at: time)
        guard let glyph = gamepad.image(state: status, height: Self.gamepadHeight(settings: settings, unit: unit), color: settings.color) else { return base }
        let origin = anchoredOrigin(settings.anchor, size: glyph.extent.size, margin: unit * 0.03, canvas: layout.canvas)
        return glyph.transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y)).composited(over: base)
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

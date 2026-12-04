import SwiftUI

/// タイムライン。上から 目盛り / 映像（クリップと空白）/ ズーム / 字幕 / 入力イベント。
/// 横軸は編集後の時間（書き出す動画の時間）。
/// ズーム・字幕・入力イベントは元の録画の時刻で持っているので、読み替えて置く
struct TimelineView: View {
    @ObservedObject var model: EditorModel
    @State private var magnification: Double = 1
    @State private var zoomDrag: (origin: ZoomSegment, mode: DragMode)?
    @State private var captionDrag: (origin: CaptionSegment, mode: DragMode)?
    /// 映像トラック上のポインタの位置（レーザーツールの分割線に使う）
    @State private var razorX: CGFloat?

    /// ブロックのどこをつかんだか。本体なら移動、端なら伸縮
    private enum DragMode { case move, left, right }

    private let rulerHeight: CGFloat = 20
    private let rowHeight: CGFloat = 26
    private let gap: CGFloat = 5
    private let labelWidth: CGFloat = 54
    private let handleWidth: CGFloat = 7

    private var clipY: CGFloat { rulerHeight + gap }
    private var zoomY: CGFloat { clipY + rowHeight + gap }
    private var captionY: CGFloat { zoomY + rowHeight + gap }
    private var eventY: CGFloat { captionY + rowHeight + gap }
    private var totalHeight: CGFloat { eventY + 14 }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            labels
            GeometryReader { geo in
                let width = max(100, geo.size.width) * magnification
                ScrollView(.horizontal, showsIndicators: magnification > 1) {
                    content(width: width)
                        .frame(width: width, height: totalHeight)
                        .coordinateSpace(name: "timeline")
                }
            }
            .frame(height: totalHeight + 10)
            VStack(spacing: 4) {
                Image(systemName: "plus.magnifyingglass").font(.caption).foregroundStyle(.secondary)
                Slider(value: $magnification, in: 1...12)
                    .frame(width: 70)
                    .controlSize(.mini)
            }
            .help(L("タイムラインの表示倍率", "Timeline zoom"))
        }
    }

    private var labels: some View {
        ZStack(alignment: .topLeading) {
            label(L("映像", "Video"), y: clipY)
            label(L("ズーム", "Zoom"), y: zoomY)
            label(L("字幕", "Captions"), y: captionY)
            label(L("入力", "Input"), y: eventY - 6)
        }
        .frame(width: labelWidth, height: totalHeight, alignment: .topLeading)
    }

    private func label(_ text: String, y: CGFloat) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: labelWidth, height: rowHeight, alignment: .trailing)
            .offset(y: y)
    }

    /// タイムライン上の時刻 → 横位置
    private func x(_ t: Double, _ width: CGFloat) -> CGFloat {
        CGFloat(t / model.duration) * width
    }

    /// 横位置 → タイムライン上の時刻
    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        min(max(0, Double(x / width) * model.duration), model.duration)
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        let duration = model.duration
        let map = model.timeMap
        ZStack(alignment: .topLeading) {
            // 目盛り＋入力イベント。ドラッグで再生位置を動かす
            Canvas { context, size in
                let step = Self.tickStep(duration: duration, width: size.width)
                var t = 0.0
                while t <= duration + 0.0001 {
                    let px = CGFloat(t / duration) * size.width
                    context.fill(Path(CGRect(x: px, y: rulerHeight - 6, width: 1, height: 6)), with: .color(.secondary.opacity(0.6)))
                    context.draw(Text(timecode(t, tenths: step < 1)).font(.system(size: 9)).foregroundColor(.secondary), at: CGPoint(x: px + 3, y: 6), anchor: .leading)
                    t += step
                }
                // 削除したクリップの中のイベントは出さない
                for click in model.events.clicks {
                    guard let out = map.visibleOutput(source: click.t) else { continue }
                    let px = CGFloat(out / duration) * size.width
                    context.fill(Path(ellipseIn: CGRect(x: px - 2.5, y: eventY + 1, width: 5, height: 5)), with: .color(click.button == 0 ? .yellow : .orange))
                }
                for scroll in model.events.scrolls {
                    guard let out = map.visibleOutput(source: scroll.t) else { continue }
                    let px = CGFloat(out / duration) * size.width
                    context.fill(Path(CGRect(x: px - 2, y: eventY + 2, width: 4, height: 3)), with: .color(.green))
                }
                for key in model.events.keys {
                    guard let out = map.visibleOutput(source: key.t) else { continue }
                    let px = CGFloat(out / duration) * size.width
                    context.fill(Path(CGRect(x: px - 1, y: eventY + 8, width: 2, height: 5)), with: .color(.cyan))
                }
            }
            .frame(width: width, height: totalHeight)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged { g in
                model.seek(to: time(g.location.x, width))
            })

            clipRow(width: width)
            zoomRow(width: width)
            captionRow(width: width)

            // 再生位置
            Rectangle()
                .fill(Color.red)
                .frame(width: 1.5, height: totalHeight)
                .offset(x: x(model.currentTime, width) - 0.75)
                .allowsHitTesting(false)
        }
    }

    private static func tickStep(duration: Double, width: CGFloat) -> Double {
        let candidates: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        let target = duration / max(1, Double(width) / 70)
        return candidates.first { $0 >= target } ?? 600
    }

    // MARK: 映像（クリップと空白）

    private var razor: Bool { model.tool == .razor }

    private func clipRow(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            // 選択ツール：クリックでクリップ・空白を選ぶ。レーザーツール：クリックした位置で分割する
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.secondary.opacity(0.1))
                .frame(width: width, height: rowHeight)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged { g in
                    if razor { razorX = g.location.x }
                }.onEnded { g in
                    guard abs(g.translation.width) < 4 else { return }
                    let t = time(g.location.x, width)
                    if razor {
                        model.split(at: t)
                    } else {
                        model.selectItem(at: t)
                    }
                })
                .onContinuousHover(coordinateSpace: .named("timeline")) { phase in
                    switch phase {
                    case .active(let point): razorX = point.x
                    case .ended: razorX = nil
                    }
                }
                .help(razor
                    ? L("クリックした位置でクリップを分割します（V で選択ツールに戻ります）", "Click to split the clip at that point (press V for the Selection Tool)")
                    : L("クリックでクリップまたは空白を選択します。Delete を押すと、クリップは空白になり、空白は詰められます（C でレーザーツール）", "Click to select a clip or a gap. Press Delete to turn a clip into a gap, or to close a gap (press C for the Razor Tool)"))
            ForEach(model.manifest.timelineLayout) { entry in
                itemBlock(entry, width: width)
                    .allowsHitTesting(false)
            }
            if razor, let razorX {
                // レーザーツールの分割位置
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 1.5, height: rowHeight + 8)
                    .overlay(alignment: .top) {
                        Image(systemName: "scissors")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .fixedSize()
                            .offset(y: -11)
                    }
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .offset(x: razorX - 0.75, y: -4)
                    .allowsHitTesting(false)
            }
        }
        .offset(y: clipY)
    }

    /// クリップまたは空白 1 つ。隣との境目が見えるよう、右端を 1 ポイント空ける
    @ViewBuilder
    private func itemBlock(_ entry: TimelineEntry, width: CGFloat) -> some View {
        let w = max(2, x(entry.end, width) - x(entry.start, width) - 1)
        let selected = model.selectedItemID == entry.item.id
        let shape = RoundedRectangle(cornerRadius: 4)
        if entry.item.isClip {
            shape
                .fill(Color.accentColor.opacity(selected ? 0.8 : 0.4))
                .overlay(shape.strokeBorder(selected ? Color.white : .clear, lineWidth: 1.5))
                .overlay(alignment: .leading) {
                    if entry.item.rate != 1 {
                        Label(rateLabel(entry.item.rate), systemImage: entry.item.rate > 1 ? "forward.fill" : "tortoise.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 5)
                    }
                }
                .frame(width: w, height: rowHeight)
                .clipped()
                .offset(x: x(entry.start, width))
        } else {
            shape
                .fill(Color.black.opacity(selected ? 0.5 : 0.25))
                .overlay(shape.strokeBorder(
                    selected ? Color.white : Color.secondary.opacity(0.7),
                    style: StrokeStyle(lineWidth: selected ? 1.5 : 1, dash: selected ? [] : [4, 3])
                ))
                .frame(width: w, height: rowHeight)
                .offset(x: x(entry.start, width))
        }
    }

    // MARK: ズーム・字幕のブロック

    /// ズーム・字幕のブロック 1 つ。本体はクリックで選択・ドラッグで移動、左右の端はドラッグで伸縮。
    /// start / end は元の録画の時刻。削除したクリップの中に全部入っているものは出さない
    @ViewBuilder
    private func rangeBlock(
        start: Double, end: Double, width: CGFloat, color: Color, selected: Bool, text: String, help: String,
        onSelect: @escaping () -> Void, onDrag: @escaping (DragMode, CGFloat) -> Void, onDragEnd: @escaping () -> Void
    ) -> some View {
        if let range = model.timeMap.outputRange(start: start, end: end) {
            let w = max(6, x(range.end, width) - x(range.start, width))
            // 短すぎるブロックには、つかむ端を出さない（移動だけ）
            let resizable = w > handleWidth * 3
            let shape = RoundedRectangle(cornerRadius: 4)
            ZStack {
                shape
                    .fill(color.opacity(selected ? 0.95 : 0.55))
                    .overlay(shape.strokeBorder(selected ? Color.white : .clear, lineWidth: 1.5))
                    .overlay(alignment: .leading) {
                        Text(text)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, resizable ? handleWidth + 1 : 3)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onSelect)
                    .gesture(blockDrag(.move, onDrag: onDrag, onDragEnd: onDragEnd))
                if resizable {
                    HStack(spacing: 0) {
                        edgeHandle(selected: selected)
                            .gesture(blockDrag(.left, onDrag: onDrag, onDragEnd: onDragEnd))
                        Spacer(minLength: 0)
                        edgeHandle(selected: selected)
                            .gesture(blockDrag(.right, onDrag: onDrag, onDragEnd: onDragEnd))
                    }
                }
            }
            .frame(width: w, height: rowHeight)
            .clipped()
            .offset(x: x(range.start, width))
            .help(help)
        }
    }

    /// ブロックの端。ここにポインタを乗せると、左右に伸縮するカーソルになる
    private func edgeHandle(selected: Bool) -> some View {
        Color.clear
            .frame(width: handleWidth, height: rowHeight)
            .overlay(Capsule().fill(Color.white.opacity(selected ? 0.95 : 0.55)).frame(width: 2, height: 11))
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
    }

    private func blockDrag(_ mode: DragMode, onDrag: @escaping (DragMode, CGFloat) -> Void, onDragEnd: @escaping () -> Void) -> some Gesture {
        // ブロック自体が動くので、動かないタイムラインの座標で測る
        DragGesture(minimumDistance: 2, coordinateSpace: .named("timeline"))
            .onChanged { onDrag(mode, $0.translation.width) }
            .onEnded { _ in onDragEnd() }
    }

    /// ドラッグ後の範囲（元の録画の時刻）。ドラッグの量はタイムライン上の長さなので、読み替える
    private func movedRange(start: Double, end: Double, mode: DragMode, translation: CGFloat, width: CGFloat, minimum: Double) -> (start: Double, end: Double) {
        let dt = Double(translation / width) * model.duration
        guard abs(dt) > 1e-6 else { return (start, end) }
        let map = model.timeMap
        let limit = model.sourceDuration
        switch mode {
        case .move:
            let length = end - start
            let moved = map.source(output: map.output(source: start) + dt)
            let s = min(max(0, moved), max(0, limit - length))
            return (s, s + length)
        case .left:
            let moved = map.source(output: map.output(source: start) + dt)
            return (min(max(0, moved), end - minimum), end)
        case .right:
            let moved = map.source(output: map.output(source: end) + dt)
            return (start, max(min(limit, moved), start + minimum))
        }
    }

    private static let blockHelp = (
        ja: "クリックで選択、ドラッグで移動、両端のドラッグで長さを変更します。Delete で削除します",
        en: "Click to select, drag to move, drag either edge to resize. Press Delete to remove"
    )

    // MARK: ズーム

    private func zoomRow(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.secondary.opacity(0.1))
                .frame(width: width, height: rowHeight)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { value in
                    model.addZoom(at: time(value.location.x, width))
                })
                .help(L("ダブルクリックでズームを追加", "Double-click to add a zoom"))
            ForEach(model.manifest.zoom.segments) { segment in
                rangeBlock(
                    start: segment.start, end: segment.end, width: width,
                    color: segment.auto ? .purple : .orange,
                    selected: model.selectedZoomID == segment.id,
                    text: String(format: "×%.1f", segment.scale),
                    help: L(Self.blockHelp.ja, Self.blockHelp.en),
                    onSelect: {
                        model.selectZoom(segment.id)
                        let now = model.sourceTime
                        if now < segment.start || now > segment.end {
                            model.seek(toSource: (segment.start + segment.end) / 2)
                        }
                    },
                    onDrag: { mode, translation in dragZoom(segment, mode, translation, width: width) },
                    onDragEnd: {
                        zoomDrag = nil
                        model.manifest.zoom.segments.sort { $0.start < $1.start }
                    }
                )
            }
        }
        .offset(y: zoomY)
    }

    private func dragZoom(_ segment: ZoomSegment, _ mode: DragMode, _ translation: CGFloat, width: CGFloat) {
        if zoomDrag?.origin.id != segment.id || zoomDrag?.mode != mode {
            zoomDrag = (segment, mode)
            model.selectZoom(segment.id)
        }
        guard let drag = zoomDrag, let index = model.manifest.zoom.segments.firstIndex(where: { $0.id == segment.id }) else { return }
        let range = movedRange(start: drag.origin.start, end: drag.origin.end, mode: mode, translation: translation, width: width, minimum: 0.3)
        var updated = model.manifest.zoom.segments[index]
        updated.start = range.start
        updated.end = range.end
        updated.auto = false
        if updated != model.manifest.zoom.segments[index] { model.manifest.zoom.segments[index] = updated }
    }

    // MARK: 字幕

    private func captionRow(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.secondary.opacity(0.1))
                .frame(width: width, height: rowHeight)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { value in
                    model.addCaption(at: time(value.location.x, width))
                })
                .help(L("ダブルクリックで字幕を追加", "Double-click to add a caption"))
            ForEach(model.manifest.captions.segments) { caption in
                rangeBlock(
                    start: caption.start, end: caption.end, width: width,
                    color: .teal,
                    selected: model.selectedCaptionID == caption.id,
                    text: caption.text,
                    help: L(Self.blockHelp.ja, Self.blockHelp.en),
                    onSelect: {
                        model.selectCaption(caption.id)
                        let now = model.sourceTime
                        if now < caption.start || now > caption.end {
                            model.seek(toSource: caption.start + 0.01)
                        }
                    },
                    onDrag: { mode, translation in dragCaption(caption, mode, translation, width: width) },
                    onDragEnd: {
                        captionDrag = nil
                        model.manifest.captions.segments.sort { $0.start < $1.start }
                    }
                )
            }
        }
        .offset(y: captionY)
    }

    private func dragCaption(_ caption: CaptionSegment, _ mode: DragMode, _ translation: CGFloat, width: CGFloat) {
        if captionDrag?.origin.id != caption.id || captionDrag?.mode != mode {
            captionDrag = (caption, mode)
            model.selectCaption(caption.id)
        }
        guard let drag = captionDrag, let index = model.manifest.captions.segments.firstIndex(where: { $0.id == caption.id }) else { return }
        let range = movedRange(start: drag.origin.start, end: drag.origin.end, mode: mode, translation: translation, width: width, minimum: 0.2)
        var updated = model.manifest.captions.segments[index]
        updated.start = range.start
        updated.end = range.end
        if updated != model.manifest.captions.segments[index] { model.manifest.captions.segments[index] = updated }
    }
}

import SwiftUI

/// タイムライン。上から 目盛り / 映像（トリム・カット・早送り）/ ズーム / 字幕 / 入力イベント。
/// 横軸は元の録画の時間。カットした場所も見えるままにして、あとで戻せるようにしている
struct TimelineView: View {
    @ObservedObject var model: EditorModel
    @State private var magnification: Double = 1
    @State private var zoomDrag: (origin: ZoomSegment, mode: DragMode)?
    @State private var trimDrag: (start: Double, end: Double)?
    /// 範囲選択のドラッグを始めた時刻
    @State private var selectionAnchor: Double?
    @State private var editDrag: (origin: TimeEdit, left: Bool)?

    private enum DragMode { case move, left, right }

    private let rulerHeight: CGFloat = 20
    private let rowHeight: CGFloat = 26
    private let gap: CGFloat = 5
    private let labelWidth: CGFloat = 46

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
            .help("タイムラインの拡大")
        }
    }

    private var labels: some View {
        ZStack(alignment: .topLeading) {
            label("映像", y: clipY)
            label("ズーム", y: zoomY)
            label("字幕", y: captionY)
            label("入力", y: eventY - 6)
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

    private func x(_ t: Double, _ width: CGFloat) -> CGFloat {
        CGFloat(t / model.duration) * width
    }

    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        min(max(0, Double(x / width) * model.duration), model.duration)
    }

    @ViewBuilder
    private func content(width: CGFloat) -> some View {
        let duration = model.duration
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
                for click in model.events.clicks {
                    let px = CGFloat(click.t / duration) * size.width
                    context.fill(Path(ellipseIn: CGRect(x: px - 2.5, y: eventY + 1, width: 5, height: 5)), with: .color(.yellow))
                }
                for key in model.events.keys {
                    let px = CGFloat(key.t / duration) * size.width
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

    // MARK: 映像（トリム・カット・早送り）

    private func clipRow(width: CGFloat) -> some View {
        let start = model.manifest.trimStart
        let end = model.manifest.trimEnd
        return ZStack(alignment: .topLeading) {
            // ドラッグで範囲を選ぶ。クリックだけなら、その位置へ移る
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.secondary.opacity(0.18))
                .frame(width: width, height: rowHeight)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged { g in
                    if selectionAnchor == nil {
                        guard abs(g.translation.width) >= 3 else { return }
                        selectionAnchor = time(g.startLocation.x, width)
                        model.selectedEditID = nil
                    }
                    guard let anchor = selectionAnchor else { return }
                    let now = time(g.location.x, width)
                    let low = max(start, min(anchor, now))
                    let high = min(end, max(anchor, now))
                    model.selection = high > low ? low...high : nil
                    model.seek(to: min(max(now, start), end))
                }.onEnded { g in
                    if selectionAnchor == nil {
                        model.selection = nil
                        model.selectedEditID = nil
                        model.seek(to: time(g.location.x, width))
                    } else if let s = model.selection, s.upperBound - s.lowerBound < EditSettings.minimumLength {
                        model.selection = nil
                    }
                    selectionAnchor = nil
                })
                .help("ドラッグで範囲を選ぶ。選んだ範囲は、上の「カット」「早送り」で編集できる")
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.accentColor.opacity(0.35))
                .frame(width: max(2, x(end, width) - x(start, width)), height: rowHeight)
                .offset(x: x(start, width))
                .allowsHitTesting(false)
            ForEach(model.manifest.edits.ranges) { edit in
                editBlock(edit, width: width)
            }
            if let s = model.selection {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.white.opacity(0.3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white, lineWidth: 1.5))
                    .frame(width: max(2, x(s.upperBound, width) - x(s.lowerBound, width)), height: rowHeight)
                    .offset(x: x(s.lowerBound, width))
                    .allowsHitTesting(false)
            }
            trimHandle(isStart: true, width: width)
            trimHandle(isStart: false, width: width)
        }
        .offset(y: clipY)
    }

    /// カット・早送りの区間。クリックで選ぶ。左右の端をドラッグすると長さを変えられる
    private func editBlock(_ edit: TimeEdit, width: CGFloat) -> some View {
        let w = max(4, x(edit.end, width) - x(edit.start, width))
        let selected = model.selectedEditID == edit.id
        let cut = edit.kind == .cut
        return RoundedRectangle(cornerRadius: 3)
            .fill(cut ? Color.black.opacity(selected ? 0.8 : 0.6) : Color.green.opacity(selected ? 0.9 : 0.6))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? Color.white : .clear, lineWidth: 1.5))
            .overlay(
                Label(edit.label, systemImage: cut ? "scissors" : "forward.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 4),
                alignment: .leading
            )
            .frame(width: w, height: rowHeight)
            .clipped()
            .offset(x: x(edit.start, width))
            .help(cut ? "カットした区間（書き出しに入らない）。クリックで選んで、Delete で元に戻す" : "早送りの区間（音は消える）。クリックで選んで、Delete で元に戻す")
            .onTapGesture {
                model.selectedEditID = edit.id
                model.selectedZoomID = nil
                model.selection = nil
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("timeline")).onChanged { g in
                if editDrag?.origin.id != edit.id {
                    // つかんだ位置に近いほうの端を動かす
                    let local = g.startLocation.x - x(edit.start, width)
                    editDrag = (edit, local < w / 2)
                    model.selectedEditID = edit.id
                    model.selectedZoomID = nil
                    model.selection = nil
                }
                let ranges = model.manifest.edits.ranges
                guard let drag = editDrag, let index = ranges.firstIndex(where: { $0.id == edit.id }) else { return }
                let dt = Double(g.translation.width / width) * model.duration
                // 隣の区間とは重ねない
                if drag.left {
                    let floor = index > 0 ? ranges[index - 1].end : 0
                    let value = min(max(floor, drag.origin.start + dt), drag.origin.end - EditSettings.minimumLength)
                    model.manifest.edits.ranges[index].start = value
                    model.seek(to: value)
                } else {
                    let ceiling = index < ranges.count - 1 ? ranges[index + 1].start : model.duration
                    let value = max(min(ceiling, drag.origin.end + dt), drag.origin.start + EditSettings.minimumLength)
                    model.manifest.edits.ranges[index].end = value
                    model.seek(to: value)
                }
            }.onEnded { _ in editDrag = nil })
    }

    private func trimHandle(isStart: Bool, width: CGFloat) -> some View {
        let t = isStart ? model.manifest.trimStart : model.manifest.trimEnd
        return RoundedRectangle(cornerRadius: 2)
            .fill(Color.accentColor)
            .frame(width: 7, height: rowHeight)
            .overlay(Rectangle().fill(.white.opacity(0.8)).frame(width: 1, height: 10))
            .offset(x: x(t, width) - (isStart ? 0 : 7))
            .help(isStart ? "ここから書き出す" : "ここまで書き出す")
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("timeline")).onChanged { g in
                if trimDrag == nil { trimDrag = (model.manifest.trimStart, model.manifest.trimEnd) }
                guard let origin = trimDrag else { return }
                let dt = Double(g.translation.width / width) * model.duration
                if isStart {
                    let value = min(max(0, origin.start + dt), origin.end - 0.2)
                    model.manifest.trim.start = value
                    model.seek(to: value)
                } else {
                    let value = max(min(model.duration, origin.end + dt), origin.start + 0.2)
                    model.manifest.trim.end = value >= model.duration - 0.01 ? nil : value
                    model.seek(to: value)
                }
            }.onEnded { _ in trimDrag = nil })
    }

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
                .help("ダブルクリックでズームを追加")
            ForEach(model.manifest.zoom.segments) { segment in
                zoomBlock(segment, width: width)
            }
        }
        .offset(y: zoomY)
    }

    private func zoomBlock(_ segment: ZoomSegment, width: CGFloat) -> some View {
        let w = max(6, x(segment.end, width) - x(segment.start, width))
        let selected = model.selectedZoomID == segment.id
        return RoundedRectangle(cornerRadius: 5)
            .fill(segment.auto ? Color.purple.opacity(selected ? 0.9 : 0.55) : Color.orange.opacity(selected ? 0.95 : 0.6))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? Color.white : .clear, lineWidth: 1.5))
            .overlay(
                Text(String(format: "×%.1f", segment.scale))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 5),
                alignment: .leading
            )
            .frame(width: w, height: rowHeight)
            .clipped()
            .offset(x: x(segment.start, width))
            .onTapGesture {
                model.selectedZoomID = segment.id
                model.selectedEditID = nil
                if model.currentTime < segment.start || model.currentTime > segment.end {
                    model.seek(to: (segment.start + segment.end) / 2)
                }
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("timeline")).onChanged { g in
                if zoomDrag?.origin.id != segment.id {
                    // つかんだ位置で 移動 / 左端 / 右端 を決める
                    let local = g.startLocation.x - x(segment.start, width)
                    let mode: DragMode = w > 18 && local < 7 ? .left : (w > 18 && local > w - 7 ? .right : .move)
                    zoomDrag = (segment, mode)
                    model.selectedZoomID = segment.id
                }
                guard let drag = zoomDrag, let index = model.manifest.zoom.segments.firstIndex(where: { $0.id == segment.id }) else { return }
                let dt = Double(g.translation.width / width) * model.duration
                let length = drag.origin.end - drag.origin.start
                var updated = model.manifest.zoom.segments[index]
                switch drag.mode {
                case .move:
                    let start = min(max(0, drag.origin.start + dt), model.duration - length)
                    updated.start = start
                    updated.end = start + length
                case .left:
                    updated.start = min(max(0, drag.origin.start + dt), drag.origin.end - 0.3)
                case .right:
                    updated.end = max(min(model.duration, drag.origin.end + dt), drag.origin.start + 0.3)
                }
                updated.auto = false
                model.manifest.zoom.segments[index] = updated
            }.onEnded { _ in
                zoomDrag = nil
                model.manifest.zoom.segments.sort { $0.start < $1.start }
            })
    }

    // MARK: 字幕

    private func captionRow(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.secondary.opacity(0.1))
                .frame(width: width, height: rowHeight)
                .allowsHitTesting(false)
            ForEach(model.manifest.captions.segments) { caption in
                let w = max(4, x(caption.end, width) - x(caption.start, width))
                let selected = model.selectedCaptionID == caption.id
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.teal.opacity(selected ? 0.9 : 0.5))
                    .overlay(
                        Text(caption.text)
                            .font(.system(size: 10))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 4),
                        alignment: .leading
                    )
                    .frame(width: w, height: rowHeight)
                    .clipped()
                    .offset(x: x(caption.start, width))
                    .onTapGesture {
                        model.selectedCaptionID = caption.id
                        model.seek(to: caption.start + 0.01)
                    }
            }
        }
        .offset(y: captionY)
    }
}

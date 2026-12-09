import AppKit
import AVFoundation
import SwiftUI

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    init(color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }
}

extension Binding where Value == RGBA {
    /// ColorPicker 用
    var color: Binding<Color> {
        Binding<Color>(get: { wrappedValue.color }, set: { wrappedValue = RGBA(color: $0) })
    }
}

func timecode(_ t: Double, tenths: Bool = true) -> String {
    let safe = max(0, t.isFinite ? t : 0)
    let minutes = Int(safe) / 60
    let seconds = safe - Double(minutes * 60)
    return tenths ? String(format: "%d:%04.1f", minutes, seconds) : String(format: "%d:%02d", minutes, Int(seconds))
}

/// 名前・スライダー・現在値を 1 行にまとめたもの
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var format: (Double) -> String = { String(format: "%.2f", $0) }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Slider(value: $value, in: range)
                Text(format(value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }
}

/// 再生速度の表示（×0.5、×2 など）
func rateLabel(_ rate: Double) -> String { String(format: "×%g", rate) }

func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

/// 符号付きのパーセント（0 は、符号なし）
func signedPercent(_ v: Double) -> String {
    let value = Int((v * 100).rounded())
    return value == 0 ? "0%" : String(format: "%+d%%", value)
}

/// 幅を指定できるプルダウン。
/// SwiftUI の Picker は、いちばん長い選択肢に合わせた幅にしかならず、並べると幅がそろわない。
/// これは置いた場所の幅いっぱいに広がり、収まらない名前は末尾を省略する
struct PopUpPicker<Value: Hashable>: NSViewRepresentable {
    /// 画面には出さない名前（VoiceOver が読み上げる）
    let label: String
    @Binding var selection: Value
    let items: [(value: Value, title: String)]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (button.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let titles = items.map(\.title)
        if button.itemTitles != titles {
            button.removeAllItems()
            // addItems(withTitles:) は同じ名前をまとめてしまう。同じ名前の機器が 2 つあっても、両方出す
            for title in titles { button.menu?.addItem(withTitle: title, action: nil, keyEquivalent: "") }
        }
        button.selectItem(at: items.firstIndex { $0.value == selection } ?? -1)
        button.setAccessibilityLabel(label)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        let fit = nsView.fittingSize
        return CGSize(width: proposal.width ?? fit.width, height: fit.height)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: PopUpPicker

        init(_ parent: PopUpPicker) { self.parent = parent }

        @objc func changed(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard parent.items.indices.contains(index) else { return }
            parent.selection = parent.items[index].value
        }
    }
}

/// カメラのライブプレビュー
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// 合成結果を映すプレイヤー
struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.clear.cgColor
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView.layer as? AVPlayerLayer)?.player = player
    }
}

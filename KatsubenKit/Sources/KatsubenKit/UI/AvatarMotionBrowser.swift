import AppKit
import CoreImage
import QuartzCore
import SwiftUI

/// 一覧に出す、体のアニメーション 1 本
struct AvatarMotionEntry: Identifiable {
    let id: String
    let clip: AvatarMotionClip
    /// 一覧に出す名前
    let title: String
}

/// 選んだアニメーションを、3D モデルに付けて繰り返し描く
@MainActor
final class AvatarMotionPlayer: ObservableObject {
    @Published private(set) var image: CGImage?
    /// アニメーションの中の時刻（秒）
    @Published private(set) var time = 0.0
    @Published var isPlaying = true
    private(set) var clip: AvatarMotionClip?
    private var source: (any AvatarModelSource)?
    private var timer: Timer?
    private var busy = false
    private var last: CFTimeInterval?
    /// 髪や服のゆれを進めるための時刻。アニメーションを繰り返しても、止めても、進み続ける
    private var clock = 1000.0

    /// 描く大きさ（ピクセル）。全身を映す
    static let height = 760
    static var width: Int { Int((Double(height) * AvatarSettings.aspect(zoom: 0)).rounded()) }

    var duration: Double { clip?.duration ?? 0 }

    func start(source: (any AvatarModelSource)?) {
        self.source = source
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        last = nil
    }

    func show(_ clip: AvatarMotionClip?) {
        self.clip = clip
        time = 0
        isPlaying = true
        if clip == nil { image = nil }
    }

    /// つまみで時刻を動かす。動かしたら、再生は止める
    func seek(to value: Double) {
        isPlaying = false
        time = min(max(value, 0), duration)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let step = min(max(now - (last ?? now), 0), 0.1)
        last = now
        clock += step
        guard let clip else { return }
        if isPlaying {
            var next = time + step
            if clip.duration > 0, next >= clip.duration { next = next.truncatingRemainder(dividingBy: clip.duration) }
            time = next
        }
        draw(clip)
    }

    private func draw(_ clip: AvatarMotionClip) {
        guard !busy, let source else { return }
        busy = true
        let padding = FrameRenderer.avatarModelPadding(zoom: 0, width: Self.width, height: Self.height)
        var request = AvatarModelRequest(
            time: clock, width: Self.width, height: Self.height, side: padding.side, top: padding.top, zoom: 0,
            mouth: 0, blink: 0, hop: 0, talk: 0, motion: 0.6
        )
        request.gesture = clip.pose(at: time)
        source.render(request) { [weak self] drawn in
            let converted = drawn.flatMap { KatsubenCompositor.context.createCGImage($0, from: $0.extent) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.busy = false
                    if let converted, self.clip != nil { self.image = converted }
                }
            }
        }
    }
}

/// 体のアニメーションを、1 本ずつ再生して確かめる画面。
/// いまは、設定パネルからは開かない（開くボタンは外してある）。画面そのものは残してある
struct AvatarMotionBrowser: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = AvatarMotionPlayer()
    @State private var selection: String?

    var body: some View {
        let entries = model.avatarMotionEntries
        VStack(alignment: .leading, spacing: 12) {
            Text(L("体のアニメーション", "Body Animations")).font(.title3.bold())
            HStack(alignment: .top, spacing: 14) {
                List(selection: $selection) {
                    ForEach(entries) { row($0) }
                }
                .listStyle(.bordered)
                .frame(width: 250)

                VStack(spacing: 10) {
                    stage
                    controls(entries)
                }
            }
            HStack {
                Text(L("話していないあいだは待機、話しているあいだは会話のアニメーションを順不同で使用します。動画の最後には、最後のあいさつのどちらかを使用します。", "The idle animation is used while not speaking, and the talking animations in random order while speaking. One of the closing greetings is used at the end of the video."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("閉じる", "Close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 760, height: 600)
        .onAppear {
            if model.isPlaying { model.togglePlay() }
            player.start(source: model.avatarModelSource)
            if selection == nil { selection = entries.first?.id }
            player.show(entries.first { $0.id == selection }?.clip)
        }
        .onChange(of: selection) { _, id in
            player.show(model.avatarMotionEntries.first { $0.id == id }?.clip)
        }
        .onDisappear {
            player.stop()
            // モデルの姿勢を、編集中の時刻のものに戻す
            model.redrawFrame()
        }
    }

    private func row(_ entry: AvatarMotionEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.title)
            Text(L("\(entry.clip.category.label)・\(seconds(entry.clip.duration)) 秒", "\(entry.clip.category.label), \(seconds(entry.clip.duration)) s"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .tag(entry.id)
    }

    /// 選んだアニメーションを映す所
    private var stage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .underPageBackgroundColor))
            if model.avatarModelSource == nil {
                Text(L("3D モデルを選択すると、アニメーションを確認できます。", "Choose a 3D model to preview the animations."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
            } else if let image = player.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(.top, 6)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 前へ・再生と一時停止・次へ、時刻のつまみ
    private func controls(_ entries: [AvatarMotionEntry]) -> some View {
        let index = entries.firstIndex { $0.id == selection }
        return HStack(spacing: 10) {
            Button {
                if let index, index > 0 { selection = entries[index - 1].id }
            } label: {
                Image(systemName: "backward.end.fill")
            }
            .disabled(index.map { $0 <= 0 } ?? true)
            .help(L("前のアニメーション", "Previous Animation"))
            Button {
                player.isPlaying.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 14)
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(index == nil)
            .help(player.isPlaying ? L("一時停止", "Pause") : L("再生", "Play"))
            Button {
                if let index, index + 1 < entries.count { selection = entries[index + 1].id }
            } label: {
                Image(systemName: "forward.end.fill")
            }
            .disabled(index.map { $0 + 1 >= entries.count } ?? true)
            .help(L("次のアニメーション", "Next Animation"))
            Slider(
                value: Binding(get: { player.time }, set: { player.seek(to: $0) }),
                in: 0...max(player.duration, 0.01)
            )
            .disabled(index == nil)
            Text(L("\(seconds(player.time)) / \(seconds(player.duration)) 秒", "\(seconds(player.time)) / \(seconds(player.duration)) s"))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .trailing)
        }
    }

    private func seconds(_ value: Double) -> String { String(format: "%.1f", value) }
}

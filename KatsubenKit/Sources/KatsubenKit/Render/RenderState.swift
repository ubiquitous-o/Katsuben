import CoreGraphics
import Foundation

/// 画面に出すキー表示 1 つ。続けて打った文字は 1 つにまとめる
public struct KeyBadge: Equatable, Sendable {
    public var parts: [Part]
    public var isTyping: Bool

    public struct Part: Equatable, Sendable {
        public var t: Double
        public var text: String
    }

    public var start: Double { parts.first?.t ?? 0 }
    public var end: Double { parts.last?.t ?? 0 }

    public func text(at t: Double) -> String {
        parts.filter { $0.t <= t }.map(\.text).joined()
    }

    public static func build(keys: [KeyEvent], mode: KeyDisplayMode) -> [KeyBadge] {
        var badges: [KeyBadge] = []
        for key in keys.sorted(by: { $0.t < $1.t }) {
            if key.isShortcut {
                badges.append(KeyBadge(parts: [Part(t: key.t, text: key.display)], isTyping: false))
            } else if mode == .all {
                if var last = badges.last, last.isTyping, key.t - last.end < 1.0, last.parts.count < 28 {
                    last.parts.append(Part(t: key.t, text: key.key))
                    badges[badges.count - 1] = last
                } else {
                    badges.append(KeyBadge(parts: [Part(t: key.t, text: key.key)], isTyping: true))
                }
            }
        }
        return badges
    }
}

/// 1 フレームを描くのに必要な情報のスナップショット
public struct RenderState: Sendable {
    public var manifest: ProjectManifest
    public var events: RecordedEvents
    public var zoom: ZoomTimeline
    public var badges: [KeyBadge]
    /// 元の録画の時刻と、編集後の時刻の対応
    public var timeMap: TimeMap
    /// ワイプの背景に使う画像の場所。使わないなら nil
    public var backdropURL: URL?
    /// アバターの口・まばたきの予定表
    public var avatar: AvatarTrack
    /// キャラ素材の、重ねる絵。使わない（またはこの Mac に素材が無い）なら nil
    public var avatarLook: AvatarCharacterLook?
    /// キャラ素材の、気分ごとに差し替える絵。差し替えを設定した気分だけ入る
    public var avatarMoodLooks: [AvatarMood.Kind: AvatarCharacterLook] = [:]
    /// 3D モデルのアバターを描くもの。使わない（またはまだ読み込めていない）なら nil
    public var avatarModel: (any AvatarModelSource)?
    /// カメラ映像から読み取った姿勢。カメラ映像の動きを写さない（またはまだ調べ終えていない）なら nil
    public var avatarBody: AvatarBodyTrack?
    /// 3D モデルの、体のアニメーションの予定表。自動で動かさない（または体のアニメーションを渡されていない）なら nil
    public var avatarMotion: AvatarMotionPlan?
    /// 3D モデルの、手もとの動き（キーボード・ゲームコントローラー）。標準のモードなら nil
    public var avatarHands: AvatarHandMotion?

    /// directory はプロジェクトのフォルダ。ワイプの背景画像を探すのに使う。
    /// voice は動画で鳴る声の大きさ。アバターの口を動かすのに使う（無ければ口は動かない）。
    /// model は読み込み済みの 3D モデル。3D モデルのアバターを出すときだけ使う。
    /// character は調べ終えたキャラ素材。キャラ素材のアバターを出すときだけ使う。
    /// body はカメラ映像から読み取った姿勢。カメラ映像の動きを写すときだけ使う。
    /// motions は体のアニメーション（アプリに入っているもの）。3D モデルを自動で動かすときだけ使う
    /// （手もとの動きのモードでは、腕を使わないものを渡す：AvatarMotionLibrary.clips(for:)）
    public init(manifest: ProjectManifest, events: RecordedEvents, directory: URL? = nil, voice: VoiceLevels? = nil, model: (any AvatarModelSource)? = nil, character: AvatarCharacter? = nil, body: AvatarBodyTrack? = nil, motions: [AvatarMotionClip] = []) {
        self.manifest = manifest
        self.events = events
        timeMap = manifest.timeMap
        backdropURL = directory.flatMap { manifest.cameraBackdropURL(in: $0) }
        if manifest.avatar.enabled {
            // 音量を 0 にした声では、口を動かさない
            let audible = (manifest.usesCharacterVoice ? manifest.voice.volume : manifest.audio.micVolume) > 0.001
            avatar = AvatarTrack(
                levels: audible ? voice : nil, duration: manifest.media.duration, sensitivity: manifest.avatar.sensitivity,
                captions: audible ? manifest.captions.segments : []
            )
            avatarBody = manifest.avatar.motionMode == .camera ? body : nil
            avatarModel = manifest.avatar.kind == .vrm ? model : nil
            if let avatarModel {
                // 手もとの動きは、アニメーションの付け方（自動・カメラ映像から）に関係なく付ける
                avatarHands = AvatarHandMotion(activity: manifest.avatar.handActivity, keys: events.keys, arms: avatarModel.arms, offset: manifest.avatar.propOffset)
            }
            if avatarModel != nil, manifest.avatar.motionMode == .auto, !motions.isEmpty {
                avatarMotion = AvatarMotionPlan(
                    clips: motions, track: avatar, duration: manifest.media.duration, end: timeMap.pieces.last?.sourceEnd
                )
            }
            avatarLook = manifest.avatar.kind == .character && character?.name == manifest.avatar.character
                ? character?.look(for: manifest.avatar) : nil
            if avatarLook != nil, let character {
                for kind in AvatarMood.Kind.allCases {
                    guard let parts = manifest.avatar.moodParts[kind.rawValue], !parts.isEmpty else { continue }
                    var changed = manifest.avatar
                    changed.parts.merge(parts) { _, new in new }
                    avatarMoodLooks[kind] = character.look(for: changed)
                }
            }
        } else {
            avatar = .still
            avatarLook = nil
            avatarModel = nil
        }
        zoom = ZoomTimeline(segments: manifest.zoom.segments, transition: manifest.zoom.transition, mouse: events.mouse)
        badges = KeyBadge.build(keys: events.keys, mode: manifest.keys.mode)
    }
}

/// 合成スレッドと編集画面で共有する入れ物。編集のたびに中身を差し替える
public final class RenderStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: RenderState

    public init(_ state: RenderState) {
        value = state
    }

    public var state: RenderState {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }
}

/// キャンバス上の配置。Core Image の座標（左下原点・ピクセル）で持つ
public struct FrameLayout: Sendable {
    public let canvas: CGSize
    /// 画面映像を置く矩形
    public let frame: CGRect
    /// キャンバスの短辺。各種サイズの基準
    public let unit: CGFloat
    public let cornerRadius: CGFloat

    public init(canvas: CGSize, source: CGSize, settings: CanvasSettings) {
        self.canvas = canvas
        unit = min(canvas.width, canvas.height)
        let pad = unit * CGFloat(min(max(settings.padding, 0), 0.4))
        let area = CGRect(origin: .zero, size: canvas).insetBy(dx: pad, dy: pad)
        let sourceRatio = source.height > 0 ? source.width / source.height : 16.0 / 9.0
        var w = area.width
        var h = w / sourceRatio
        if h > area.height {
            h = area.height
            w = h * sourceRatio
        }
        frame = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h).integral
        cornerRadius = unit * CGFloat(max(0, settings.cornerRadius))
    }

    /// 録画対象の正規化座標（左上原点）→ キャンバス座標（左下原点）
    public func canvasPoint(_ p: CGPoint, crop: CGRect) -> CGPoint {
        let u = (p.x - crop.minX) / crop.width
        let v = (p.y - crop.minY) / crop.height
        return CGPoint(x: frame.minX + u * frame.width, y: frame.maxY - v * frame.height)
    }

    /// キャンバス上の割合位置（左上原点・0...1）→ 録画対象の正規化座標。映像の外なら nil
    public func sourcePoint(canvasFraction p: CGPoint, crop: CGRect) -> CGPoint? {
        let x = p.x * canvas.width
        let y = (1 - p.y) * canvas.height
        guard frame.contains(CGPoint(x: x, y: y)) else { return nil }
        let u = (x - frame.minX) / frame.width
        let v = (frame.maxY - y) / frame.height
        return CGPoint(x: crop.minX + u * crop.width, y: crop.minY + v * crop.height)
    }
}

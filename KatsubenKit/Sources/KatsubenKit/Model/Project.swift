import CoreGraphics
import Foundation

// MARK: - 基本型

public struct RGBA: Codable, Equatable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

    public static let white = RGBA(1, 1, 1)
    public static let black = RGBA(0, 0, 0)
    public static let yellow = RGBA(1.0, 0.82, 0.1)
}

// MARK: - メディア情報

public struct MediaInfo: Codable, Equatable, Sendable {
    public var screenFile: String = "screen.mov"
    public var micFile: String?
    public var cameraFile: String?
    public var eventsFile: String = "events.json"
    /// 画面映像のピクセルサイズ
    public var width: Int = 1920
    public var height: Int = 1080
    public var duration: Double = 0
    public var fps: Int = 60
    /// 画面映像の先頭に対するマイク / カメラの開始ずれ（秒）
    public var micOffset: Double = 0
    public var cameraOffset: Double = 0
    public var hasSystemAudio: Bool = false
    public var sourceTitle: String = ""
    /// ほかで録画した動画を読み込んで作ったプロジェクトなら true。無い（nil）のは、Katsuben で録画したもの。
    /// 読み込んだ動画には、マウス・キー入力の記録が無い。動画の音声は、マイクの音声（micFile）として持つ
    public var imported: Bool?

    public init() {}

    public var size: CGSize { CGSize(width: width, height: height) }
    public var isImported: Bool { imported == true }
}

// MARK: - キャンバス（背景・余白）

public enum CanvasAspect: String, Codable, CaseIterable, Sendable {
    case source, r16x9, r4x3, r1x1, r9x16

    public var label: String {
        switch self {
        case .source: L("オリジナル", "Original")
        case .r16x9: "16:9"
        case .r4x3: "4:3"
        case .r1x1: "1:1"
        case .r9x16: "9:16"
        }
    }

    public func ratio(source: CGSize) -> Double {
        switch self {
        case .source: source.height > 0 ? source.width / source.height : 16.0 / 9.0
        case .r16x9: 16.0 / 9.0
        case .r4x3: 4.0 / 3.0
        case .r1x1: 1
        case .r9x16: 9.0 / 16.0
        }
    }
}

public enum BackgroundKind: String, Codable, CaseIterable, Sendable {
    case solid, gradient

    public var label: String { self == .solid ? L("単色", "Solid") : L("グラデーション", "Gradient") }
}

public struct CanvasSettings: Codable, Equatable, Sendable {
    public var aspect: CanvasAspect = .source
    public var background: BackgroundKind = .gradient
    public var colorA = RGBA(0.36, 0.30, 0.90)
    public var colorB = RGBA(0.95, 0.45, 0.60)
    /// キャンバス短辺に対する余白の割合 (0...0.25)
    public var padding: Double = 0
    /// キャンバス短辺に対する角丸半径の割合 (0...0.1)
    public var cornerRadius: Double = 0
    /// 影の濃さ (0...1)
    public var shadow: Double = 0.5

    public init() {}
}

// MARK: - カーソル / キー表示

public struct CursorSettings: Codable, Equatable, Sendable {
    public var showClicks: Bool = true
    public var clickColor: RGBA = .yellow
    /// キャンバス短辺に対するクリック波紋の最大半径の割合
    public var clickSize: Double = 0.045
    public var highlight: Bool = false
    public var highlightColor = RGBA(1.0, 0.82, 0.1, 0.35)
    public var highlightSize: Double = 0.03

    public init() {}
}

public enum KeyDisplayMode: String, Codable, CaseIterable, Sendable {
    case shortcuts, all

    public var label: String { self == .shortcuts ? L("ショートカットのみ", "Shortcuts Only") : L("すべてのキー", "All Keys") }
}

public enum OverlayAnchor: String, Codable, CaseIterable, Sendable {
    case bottomCenter, bottomLeft, bottomRight, topCenter, topLeft, topRight

    public var label: String {
        switch self {
        case .bottomCenter: L("中央下", "Bottom Center")
        case .bottomLeft: L("左下", "Bottom Left")
        case .bottomRight: L("右下", "Bottom Right")
        case .topCenter: L("中央上", "Top Center")
        case .topLeft: L("左上", "Top Left")
        case .topRight: L("右上", "Top Right")
        }
    }

    public var isTop: Bool { self == .topCenter || self == .topLeft || self == .topRight }
    public var isLeft: Bool { self == .bottomLeft || self == .topLeft }
    public var isRight: Bool { self == .bottomRight || self == .topRight }
}

public struct KeyOverlaySettings: Codable, Equatable, Sendable {
    public var enabled: Bool = true
    public var mode: KeyDisplayMode = .all
    public var anchor: OverlayAnchor = .topCenter
    /// キャンバス短辺に対する文字サイズの割合
    public var size: Double = 0.035
    /// 表示し続ける秒数
    public var hold: Double = 1.4

    public init() {}
}

/// 操作を図で見せる機器
public enum PointerDevice: String, Codable, CaseIterable, Sendable {
    case mouse, gamepad

    public var label: String {
        switch self {
        case .mouse: L("マウス", "Mouse")
        case .gamepad: L("ゲームコントローラー", "Game Controller")
        }
    }

    /// 知らない機器（あとの版で増えたもの）が保存されていたら、マウスにする
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PointerDevice(rawValue: raw) ?? .mouse
    }
}

/// マウス操作の表示。画面の隅にマウスの図を置き、押したボタンとホイールの動きをそこで見せる。
/// 機器をゲームコントローラーにすると、コントローラーの図で、押したボタンとスティックの動きを見せる
public struct MouseOverlaySettings: Codable, Equatable, Sendable {
    public var enabled: Bool = true
    /// 図にする機器
    public var device: PointerDevice = .mouse
    public var anchor: OverlayAnchor = .topRight
    /// キャンバス短辺に対する、マウスの図の高さの割合
    public var size: Double = 0.11
    /// 押したボタンや、回したホイールを塗る色
    public var color: RGBA = .yellow

    /// 置ける場所（画面の四隅）
    public static let anchors: [OverlayAnchor] = [.bottomLeft, .bottomRight, .topLeft, .topRight]

    public init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, device, anchor, size, color
    }

    /// 機器の項目が無い、以前のプロジェクトは、マウス。それ以外の項目は、以前と同じく必ず要る
    /// （無ければ、さらに前の形式として、プロジェクトの読み込み側で読み替える）
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        device = try c.decodeIfPresent(PointerDevice.self, forKey: .device) ?? .mouse
        anchor = try c.decode(OverlayAnchor.self, forKey: .anchor)
        size = try c.decode(Double.self, forKey: .size)
        color = try c.decode(RGBA.self, forKey: .color)
    }
}

// MARK: - カメラのワイプ

public enum WipeShape: String, Codable, CaseIterable, Sendable {
    /// cutout は図形に入れず、人物の形に切り抜く（背景は消える）
    case circle, rounded, square, cutout

    public var label: String {
        switch self {
        case .circle: L("円形", "Circle")
        case .rounded: L("角丸", "Rounded")
        case .square: L("四角形", "Square")
        case .cutout: L("切り抜き", "Cutout")
        }
    }
}

/// カメラ映像の中の範囲（0...1、左上原点、左右を反転する前）
public struct PersonBox: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct CameraSettings: Codable, Equatable, Sendable {
    public var enabled: Bool = true
    public var shape: WipeShape = .circle
    public var anchor: OverlayAnchor = .bottomRight
    /// キャンバス短辺に対する直径の割合（切り抜きでは、人物の高さの割合）
    public var size: Double = 0.24
    /// キャンバス短辺に対する端からの距離の割合（切り抜きでは負の値で画面の外へ出せる）
    public var margin: Double = 0.035
    public var mirrored: Bool = true
    /// キャンバス短辺に対する枠線の太さの割合
    public var border: Double = 0.004
    public var borderColor: RGBA = .white
    /// 切り抜きで、人物がふだん映っている範囲。位置と大きさの基準にする。
    /// nil のあいだは映像の枠全体が基準（編集画面が録画を調べて入れる）
    public var personBox: PersonBox?
    /// 図形ワイプ（円形・角丸・四角形）で、人物の後ろに映すもの。nil はカメラ映像そのまま
    public var backdrop: CameraBackdrop?
    /// 背景に使う画像のファイル名（プロジェクトのフォルダの中）
    public var backdropFile: String?
    /// 画像を選び直したときに変わる値。同じファイル名でも、中身が変わったことがわかるようにする
    public var backdropStamp: Double?
    /// 背景のぼかしの強さ（0...1）。nil または 0 は、ぼかさない
    public var backdropBlur: Double?

    public init() {}

    public var backdropKind: CameraBackdrop { backdrop ?? .original }
    public var backdropBlurAmount: Double { min(max(backdropBlur ?? 0, 0), 1) }
}

/// 図形ワイプで、人物の後ろに映すもの
public enum CameraBackdrop: String, Codable, CaseIterable, Sendable {
    /// カメラに映っている背景そのまま
    case original
    /// 選んだ画像に差し替える
    case image

    public var label: String {
        switch self {
        case .original: L("カメラ映像", "Camera")
        case .image: L("画像", "Image")
        }
    }
}

public extension ProjectManifest {
    /// ワイプの背景に使う画像の場所。使わない、またはフォルダの外を指す名前なら nil
    func cameraBackdropURL(in directory: URL) -> URL? {
        guard camera.backdropKind == .image, let file = camera.backdropFile, Project.isContained(file, in: directory) else { return nil }
        return directory.appendingPathComponent(file)
    }
}

// MARK: - ズーム

public struct ZoomSegment: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var scale: Double
    /// ズーム中心（録画対象に対する正規化座標、左上原点）
    public var centerX: Double
    public var centerY: Double
    /// 自動生成されたズームか
    public var auto: Bool
    /// ズーム中、映す範囲をカーソルの動きに追従させるか。
    /// false のときは、中心（centerX・centerY）に固定する
    public var follow: Bool

    public init(start: Double, end: Double, scale: Double, centerX: Double, centerY: Double, auto: Bool, follow: Bool = true) {
        self.start = start
        self.end = end
        self.scale = scale
        self.centerX = centerX
        self.centerY = centerY
        self.auto = auto
        self.follow = follow
    }

    enum CodingKeys: String, CodingKey {
        case id, start, end, scale, centerX, centerY, auto, follow
    }

    /// follow が無い（以前の）プロジェクトは、追従するものとして読む
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
        scale = try c.decode(Double.self, forKey: .scale)
        centerX = try c.decode(Double.self, forKey: .centerX)
        centerY = try c.decode(Double.self, forKey: .centerY)
        auto = try c.decode(Bool.self, forKey: .auto)
        follow = try c.decodeIfPresent(Bool.self, forKey: .follow) ?? true
    }
}

public struct AutoZoomParams: Codable, Equatable, Sendable {
    /// クリックした場所へ、押す少し前からズームする
    public var onClick: Bool = true
    /// カーソルを小さく回したり振ったりして示した場所へズームする
    public var onWiggle: Bool = true
    /// きっかけの操作のあと、ズームしたままにする秒数
    public var hold: Double = 1.0
    public var scale: Double = 2.0

    public init() {}

    enum CodingKeys: String, CodingKey {
        case onClick, onWiggle, hold, scale
    }

    /// 無い項目は既定値にする。以前のプロジェクト（カーソルが止まった場所へズームしていた）も読める
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        onClick = try c.decodeIfPresent(Bool.self, forKey: .onClick) ?? true
        onWiggle = try c.decodeIfPresent(Bool.self, forKey: .onWiggle) ?? true
        hold = try c.decodeIfPresent(Double.self, forKey: .hold) ?? 1.0
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 2.0
    }
}

public struct ZoomSettings: Codable, Equatable, Sendable {
    public var segments: [ZoomSegment] = []
    public var auto = AutoZoomParams()
    /// ズームの出入りにかける秒数
    public var transition: Double = 0.6

    public init() {}
}

// MARK: - 字幕

public struct CaptionSegment: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct CaptionSettings: Codable, Equatable, Sendable {
    public var enabled: Bool = true
    public var segments: [CaptionSegment] = []
    public var model: String = "large-v3-v20240930_626MB"
    public var language: String = "ja"
    /// キャンバス短辺に対する文字サイズの割合
    public var size: Double = 0.042
    public var textColor: RGBA = .white
    public var backgroundColor = RGBA(0, 0, 0, 0.6)
    /// キャンバス短辺に対する下端からの距離の割合
    public var bottomMargin: Double = 0.07

    public init() {}
}

// MARK: - 音声

public struct AudioSettings: Codable, Equatable, Sendable {
    public var micVolume: Double = 1.0
    public var systemVolume: Double = 1.0

    public init() {}
}

public enum VoiceMode: String, Codable, CaseIterable, Sendable {
    case original, character

    public var label: String { self == .original ? L("収録音声", "Recorded Audio") : L("キャラクター音声", "Character Voice") }
}

public enum VoiceEngineKind: String, Codable, CaseIterable, Sendable {
    /// 並びは、設定画面のメニューに出す順
    case qwen, voicevox, aquestalk

    public var label: String {
        switch self {
        case .voicevox: L("VOICEVOX（キャラクター）", "VOICEVOX (Character)")
        case .qwen: L("AI 音声（Qwen3-TTS・ローカル）", "AI Voice (Qwen3-TTS, On-Device)")
        case .aquestalk: "AquesTalk"
        }
    }

    /// 無くなったエンジン（macOS 標準音声は利用条件の都合で外した）が保存されていたら、既定に戻す
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = VoiceEngineKind(rawValue: raw) ?? .voicevox
    }
}

/// 字幕 1 つぶんの合成音声ファイル
public struct VoiceClip: Codable, Equatable, Sendable {
    public var captionID: UUID
    public var file: String
    public var duration: Double
    /// 合成したときの字幕テキストと声の設定（変更検知用）
    public var text: String
    public var signature: String

    public init(captionID: UUID, file: String, duration: Double, text: String, signature: String) {
        self.captionID = captionID
        self.file = file
        self.duration = duration
        self.text = text
        self.signature = signature
    }
}

public struct VoiceSettings: Codable, Equatable, Sendable {
    public var mode: VoiceMode = .original
    public var engine: VoiceEngineKind = .voicevox
    public var voicevoxURL: String = "http://127.0.0.1:50021"
    public var voicevoxSpeaker: Int = 48
    public var voicevoxSpeakerName: String = "ナースロボ＿タイプＴ（楽々）"
    public var qwenSpeaker: String = "ono-anna"
    /// AquesTalkPlayer のプリセット名。無ければ、AquesTalkPlayer で最後に選んだプリセットで読み上げる。
    /// 声の種類・話速・高さは、AquesTalkPlayer のプリセットが持っている
    public var aquestalkPreset: String?
    public var speed: Double = 1.0
    public var volume: Double = 1.0
    public var clips: [VoiceClip] = []

    public init() {}

    /// 声の設定を表す文字列。これが変わったら作り直しが必要
    public var signature: String {
        switch engine {
        case .voicevox: "voicevox:\(voicevoxSpeaker):\(speed)"
        case .qwen: "qwen:\(qwenSpeaker)"
        case .aquestalk: "aquestalk:\(aquestalkPresetName ?? "")"
        }
    }

    /// AquesTalkPlayer に渡すプリセット名（前後の空白を除いたもの）。指定が無ければ nil
    public var aquestalkPresetName: String? {
        let name = aquestalkPreset?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }
}

// MARK: - クレジット表記

public enum CreditTiming: String, Codable, CaseIterable, Sendable {
    case always, start, end

    public var label: String {
        switch self {
        case .always: L("常時", "Always")
        case .start: L("冒頭 5 秒", "First 5 Seconds")
        case .end: L("末尾 5 秒", "Last 5 Seconds")
        }
    }
}

/// 声のクレジット（例：VOICEVOX:ずんだもん）を動画の中に入れる設定
public struct CreditSettings: Codable, Equatable, Sendable {
    /// 既定では入れない。入れないときは、概要欄などに書くよう画面で案内する
    public var enabled: Bool = false
    public var anchor: OverlayAnchor = .topLeft
    public var timing: CreditTiming = .always
    /// 空なら、選んでいる声から自動で決める
    public var customText: String = ""
    /// キャンバス短辺に対する文字サイズの割合
    public var size: Double = 0.022

    public init() {}

    /// 一部の時間だけ出すときの長さとフェード（秒）
    public static let span = 5.0
    public static let fade = 0.4

    /// 時刻 time での濃さ（0...1）。start / end は書き出す範囲の端。
    /// 動画の端では最初から（最後まで）出したままにし、内側の端だけフェードする
    public func opacity(at time: Double, start: Double, end: Double) -> Double {
        switch timing {
        case .always:
            return 1
        case .start:
            let off = start + Self.span
            return min(1, max(0, (off - time) / Self.fade))
        case .end:
            let on = end - Self.span
            return min(1, max(0, (time - on) / Self.fade))
        }
    }
}

// MARK: - 書き出し（映像トラックの編集は Timeline.swift）

public enum ExportCodec: String, Codable, CaseIterable, Sendable {
    case h264, hevc

    public var label: String { self == .h264 ? "H.264" : "HEVC (H.265)" }
}

public enum ExportResolution: Int, Codable, CaseIterable, Sendable {
    case source = 0, p720 = 720, p1080 = 1080, p1440 = 1440, p2160 = 2160

    public var label: String {
        switch self {
        case .source: L("オリジナル", "Original")
        case .p720: "720p"
        case .p1080: "1080p"
        case .p1440: "1440p"
        case .p2160: "4K (2160p)"
        }
    }
}

public enum ExportQuality: String, Codable, CaseIterable, Sendable {
    case low, medium, high

    public var label: String {
        switch self {
        case .low: L("軽量", "Low")
        case .medium: L("標準", "Standard")
        case .high: L("高画質", "High")
        }
    }

    var bitsPerPixel: Double {
        switch self {
        case .low: 0.045
        case .medium: 0.08
        case .high: 0.13
        }
    }
}

public struct ExportSettings: Codable, Equatable, Sendable {
    public var codec: ExportCodec = .h264
    public var resolution: ExportResolution = .p1080
    public var fps: Int = 60
    public var quality: ExportQuality = .medium

    public init() {}

    public func bitrate(for size: CGSize) -> Int {
        let base = size.width * size.height * Double(fps) * quality.bitsPerPixel
        let scaled = codec == .hevc ? base * 0.6 : base
        return max(1_000_000, Int(scaled))
    }
}

// MARK: - マニフェスト

public struct ProjectManifest: Codable, Equatable, Sendable {
    public var version: Int = 1
    public var name: String = ""
    public var createdAt = Date()
    public var media = MediaInfo()
    public var canvas = CanvasSettings()
    public var cursor = CursorSettings()
    public var keys = KeyOverlaySettings()
    public var mouse = MouseOverlaySettings()
    public var camera = CameraSettings()
    public var avatar = AvatarSettings()
    public var zoom = ZoomSettings()
    public var captions = CaptionSettings()
    public var audio = AudioSettings()
    public var voice = VoiceSettings()
    public var credit = CreditSettings()
    public var edits = EditSettings()
    public var export = ExportSettings()

    public init() {}

    enum CodingKeys: String, CodingKey {
        case version, name, createdAt, media, canvas, cursor, keys, mouse, camera, avatar, zoom, captions, audio, voice, credit, edits, export
    }

    /// 以前の形式にだけあった節
    private enum LegacyKeys: String, CodingKey {
        case trim
    }

    /// 以前の形式の、キー表示の設定の中のマウス操作の切り替え
    private struct LegacyKeyOverlay: Decodable {
        var showMouse: Bool?
    }

    /// 項目が増減しても古いプロジェクトを開けるよう、読めなかった節は既定値にする
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        media = try c.decode(MediaInfo.self, forKey: .media)
        canvas = (try? c.decode(CanvasSettings.self, forKey: .canvas)) ?? .init()
        cursor = (try? c.decode(CursorSettings.self, forKey: .cursor)) ?? .init()
        keys = (try? c.decode(KeyOverlaySettings.self, forKey: .keys)) ?? .init()
        if let saved = try? c.decode(MouseOverlaySettings.self, forKey: .mouse) {
            mouse = saved
        } else if let legacy = try? c.decode(LegacyKeyOverlay.self, forKey: .keys), legacy.showMouse == false {
            // 以前は、キー表示の設定の中にマウス操作の切り替えがあった
            mouse.enabled = false
        }
        camera = (try? c.decode(CameraSettings.self, forKey: .camera)) ?? .init()
        avatar = (try? c.decode(AvatarSettings.self, forKey: .avatar)) ?? .init()
        zoom = (try? c.decode(ZoomSettings.self, forKey: .zoom)) ?? .init()
        captions = (try? c.decode(CaptionSettings.self, forKey: .captions)) ?? .init()
        audio = (try? c.decode(AudioSettings.self, forKey: .audio)) ?? .init()
        voice = (try? c.decode(VoiceSettings.self, forKey: .voice)) ?? .init()
        credit = (try? c.decode(CreditSettings.self, forKey: .credit)) ?? .init()
        edits = (try? c.decode(EditSettings.self, forKey: .edits)) ?? .init()
        if edits.items.isEmpty {
            // 以前の形式（トリム、カット・早送りの区間、分割位置）をクリップの並びに直す
            let legacy = (try? c.decode(LegacyEdits.self, forKey: .edits)) ?? LegacyEdits()
            let trim = try? decoder.container(keyedBy: LegacyKeys.self).decode(LegacyEdits.Trim.self, forKey: .trim)
            edits.items = legacy.items(trim: trim, duration: media.duration)
        }
        export = (try? c.decode(ExportSettings.self, forKey: .export)) ?? .init()
    }

    /// 書き出し / プレビューのキャンバスサイズ（偶数ピクセル）
    public func canvasSize(shortSide requested: Int? = nil) -> CGSize {
        let source = media.size
        let ratio = canvas.aspect.ratio(source: source)
        let sourceShort = min(source.width, source.height)
        var short = Double(requested ?? export.resolution.rawValue)
        if short <= 0 { short = sourceShort }
        let w: Double
        let h: Double
        if ratio >= 1 {
            h = short
            w = short * ratio
        } else {
            w = short
            h = short / ratio
        }
        func even(_ v: Double) -> Double { max(2, (v / 2).rounded() * 2) }
        return CGSize(width: even(w), height: even(h))
    }
}

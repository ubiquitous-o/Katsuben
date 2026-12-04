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

    public init() {}

    public var size: CGSize { CGSize(width: width, height: height) }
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
    public var padding: Double = 0.06
    /// キャンバス短辺に対する角丸半径の割合 (0...0.1)
    public var cornerRadius: Double = 0.018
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
    public var anchor: OverlayAnchor = .bottomCenter
    /// キャンバス短辺に対する文字サイズの割合
    public var size: Double = 0.035
    /// 表示し続ける秒数
    public var hold: Double = 1.4

    public init() {}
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

    public init() {}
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

    public init(start: Double, end: Double, scale: Double, centerX: Double, centerY: Double, auto: Bool) {
        self.start = start
        self.end = end
        self.scale = scale
        self.centerX = centerX
        self.centerY = centerY
        self.auto = auto
    }
}

public struct AutoZoomParams: Codable, Equatable, Sendable {
    /// カーソルがこの秒数以上とどまったらズームする
    public var dwell: Double = 1.2
    /// 「とどまった」とみなす範囲（録画対象の幅に対する割合）
    public var radius: Double = 0.07
    public var scale: Double = 2.0

    public init() {}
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
    case voicevox, qwen

    public var label: String {
        switch self {
        case .voicevox: L("VOICEVOX（キャラクター）", "VOICEVOX (Character)")
        case .qwen: L("AI 音声（Qwen3-TTS・ローカル）", "AI Voice (Qwen3-TTS, On-Device)")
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
    public var voicevoxSpeaker: Int = 3
    public var voicevoxSpeakerName: String = "ずんだもん（ノーマル）"
    public var qwenSpeaker: String = "ono-anna"
    public var speed: Double = 1.0
    public var volume: Double = 1.0
    public var clips: [VoiceClip] = []

    public init() {}

    /// 声の設定を表す文字列。これが変わったら作り直しが必要
    public var signature: String {
        switch engine {
        case .voicevox: "voicevox:\(voicevoxSpeaker):\(speed)"
        case .qwen: "qwen:\(qwenSpeaker)"
        }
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
    public var enabled: Bool = true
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

// MARK: - トリム / 書き出し

public struct TrimSettings: Codable, Equatable, Sendable {
    public var start: Double = 0
    /// nil = 最後まで
    public var end: Double?

    public init() {}
}

/// 時間の編集の種類
public enum TimeEditKind: String, Codable, Sendable {
    /// その区間を取り除く
    case cut
    /// その区間を rate 倍の速さにする（音は消す）
    case speed
}

/// カット・早送りする区間 1 つ。時刻は元の録画の時刻
public struct TimeEdit: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var kind: TimeEditKind
    /// 早送りの倍率。カットでは使わない
    public var rate: Double

    public init(start: Double, end: Double, kind: TimeEditKind, rate: Double = 4) {
        self.start = start
        self.end = end
        self.kind = kind
        self.rate = rate
    }

    public var label: String { kind == .cut ? L("削除", "Deleted") : "×\(Int(rate))" }
}

public struct EditSettings: Codable, Equatable, Sendable {
    /// 重ならない区間。開始時刻の順
    public var ranges: [TimeEdit] = []
    /// レーザーツールで入れた分割位置（元の録画の時刻、昇順）。
    /// クリップの境目になるだけで、書き出しの内容は変わらない
    public var splits: [Double] = []

    public static let minimumLength = 0.1
    public static let rates: [Double] = [2, 4, 8, 16]

    public init() {}

    /// 分割位置が無い古いプロジェクトも読める
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ranges = try c.decodeIfPresent([TimeEdit].self, forKey: .ranges) ?? []
        splits = try c.decodeIfPresent([Double].self, forKey: .splits) ?? []
    }

    /// 分割する。削除・速度変更の区間の中なら、その区間を 2 つに分ける。
    /// すでにある境目に近すぎるときは何もしない（false を返す）
    @discardableResult
    public mutating func split(at t: Double) -> Bool {
        let near = splits + ranges.flatMap { [$0.start, $0.end] }
        guard !near.contains(where: { abs($0 - t) < Self.minimumLength }) else { return false }
        if let index = ranges.firstIndex(where: { $0.start < t && t < $0.end }) {
            var right = ranges[index]
            right.id = UUID()
            right.start = t
            ranges[index].end = t
            ranges.insert(right, at: index + 1)
        } else {
            splits.append(t)
            splits.sort()
        }
        return true
    }

    /// start〜end（トリムの範囲）の中で、時刻 t を含むクリップ。
    /// クリップは、分割位置と、削除・速度変更の区間の端で区切られる。
    /// 削除・速度変更の区間そのものなら editID が入る
    public func clip(at t: Double, start: Double, end: Double) -> (range: ClosedRange<Double>, editID: UUID?)? {
        guard end > start, t >= start, t <= end else { return nil }
        if let edit = ranges.first(where: { $0.start <= t && t < $0.end }) {
            let low = max(start, edit.start), high = min(end, edit.end)
            return high > low ? (low...high, edit.id) : nil
        }
        let bounds = (splits + ranges.flatMap { [$0.start, $0.end] }).filter { $0 > start && $0 < end }
        let low = bounds.filter { $0 <= t }.max() ?? start
        let high = bounds.filter { $0 > t }.min() ?? end
        return high > low ? (low...high, nil) : nil
    }

    /// 画面に出す分割位置。削除・速度変更の区間の中や端にあるものは、区間の表示で足りるので除く
    public func visibleSplits(start: Double, end: Double) -> [Double] {
        splits.filter { s in
            s > start && s < end && !ranges.contains { $0.start - 1e-6 <= s && s <= $0.end + 1e-6 }
        }
    }

    /// 区間を足す。重なる既存の区間は、新しい区間のぶんだけ削る（またぐものは 2 つに分かれる）
    public mutating func add(_ edit: TimeEdit) {
        var result: [TimeEdit] = []
        for old in ranges {
            if old.end <= edit.start || old.start >= edit.end {
                result.append(old)
                continue
            }
            if edit.start - old.start >= Self.minimumLength {
                var left = old
                left.end = edit.start
                result.append(left)
            }
            if old.end - edit.end >= Self.minimumLength {
                var right = old
                right.id = UUID()
                right.start = edit.end
                result.append(right)
            }
        }
        result.append(edit)
        ranges = result.sorted { $0.start < $1.start }
        // 新しい区間の内側にあった分割位置は、もう境目ではない
        splits.removeAll { $0 > edit.start + 1e-6 && $0 < edit.end - 1e-6 }
    }
}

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
    public var camera = CameraSettings()
    public var zoom = ZoomSettings()
    public var captions = CaptionSettings()
    public var audio = AudioSettings()
    public var voice = VoiceSettings()
    public var credit = CreditSettings()
    public var trim = TrimSettings()
    public var edits = EditSettings()
    public var export = ExportSettings()

    public init() {}

    enum CodingKeys: String, CodingKey {
        case version, name, createdAt, media, canvas, cursor, keys, camera, zoom, captions, audio, voice, credit, trim, edits, export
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
        camera = (try? c.decode(CameraSettings.self, forKey: .camera)) ?? .init()
        zoom = (try? c.decode(ZoomSettings.self, forKey: .zoom)) ?? .init()
        captions = (try? c.decode(CaptionSettings.self, forKey: .captions)) ?? .init()
        audio = (try? c.decode(AudioSettings.self, forKey: .audio)) ?? .init()
        voice = (try? c.decode(VoiceSettings.self, forKey: .voice)) ?? .init()
        credit = (try? c.decode(CreditSettings.self, forKey: .credit)) ?? .init()
        trim = (try? c.decode(TrimSettings.self, forKey: .trim)) ?? .init()
        edits = (try? c.decode(EditSettings.self, forKey: .edits)) ?? .init()
        export = (try? c.decode(ExportSettings.self, forKey: .export)) ?? .init()
    }

    public var trimStart: Double { min(max(0, trim.start), max(0, media.duration - 0.1)) }
    public var trimEnd: Double { min(media.duration, max(trimStart + 0.1, trim.end ?? media.duration)) }

    /// トリム・カット・早送りを反映した時間の対応
    public var timeMap: TimeMap { TimeMap(start: trimStart, end: trimEnd, edits: edits.ranges) }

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

import CoreGraphics
import Foundation

// MARK: - アバター（カメラ映像の代わりに出すキャラクター）

public enum AvatarKind: String, Codable, CaseIterable, Sendable {
    /// 部品（体・顔・目・口など）を重ねて作る立ち絵。nicotalk の「キャラ素材」か、YMM4 の「動く立ち絵」の形のフォルダ
    case character
    /// 3D モデル（VRM 形式）
    case vrm

    /// 名前は、読み込める素材の形式での呼び方に合わせる
    public var label: String {
        switch self {
        case .character: L("キャラ素材・動く立ち絵", "2D Character")
        case .vrm: L("3D モデル（VRM）", "3D Model (VRM)")
        }
    }

    /// 知らない種類（あとの版で増えたものや、無くなった標準キャラクター・画像）が保存されていたら、キャラ素材にする。
    /// 素材が選ばれていなければ、何も出ない
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AvatarKind(rawValue: raw) ?? .character
    }
}

/// キャラ素材の部品の種類。フォルダの名前で決まっている
public enum AvatarPart: String, Codable, CaseIterable, Sendable {
    case back, body, face, hair, mouth, eye, brow, other

    /// 素材のフォルダの名前
    public var folder: String {
        switch self {
        case .back: "後"
        case .body: "体"
        case .face: "顔"
        case .hair: "髪"
        case .mouth: "口"
        case .eye: "目"
        case .brow: "眉"
        case .other: "他"
        }
    }

    /// 設定画面での呼び方。素材の形式での呼び方（フォルダの名前）をそのまま使う。顔は、YMM4 では「顔色」
    public func label(ymm4: Bool = false) -> String {
        let name = self == .face && ymm4 ? "顔色" : folder
        let english: String
        switch self {
        case .back: english = "Back"
        case .body: english = "Body"
        case .face: english = ymm4 ? "Complexion" : "Face"
        case .hair: english = "Hair"
        case .mouth: english = "Mouth"
        case .eye: english = "Eyes"
        case .brow: english = "Brows"
        case .other: english = "Other"
        }
        return L(name, "\(english) (\(name))")
    }

    /// 素材のフォルダの名前として読むもの。顔は、YMM4 では「顔色」
    public var folders: [String] { self == .face ? ["顔", "顔色"] : [folder] }

    /// 設定画面に並べる順
    public static let menuOrder: [AvatarPart] = [.body, .face, .hair, .brow, .eye, .mouth, .back, .other]
}

/// 3D モデルの、映す範囲の以前の選び方（3 つから選ぶ）。以前のプロジェクトを読むときだけ使う
enum AvatarFraming: String, Codable {
    case bust, upperBody, fullBody

    /// いまの設定（寄り具合）での値
    var zoom: Double {
        switch self {
        case .fullBody: 0
        case .upperBody: 0.5
        case .bust: 0.75
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AvatarFraming(rawValue: raw) ?? .upperBody
    }
}

/// アバターのアニメーションの付け方
public enum AvatarMotionMode: String, Codable, CaseIterable, Sendable {
    /// 顔（口・目・表情）は、声と字幕の言葉から。体は、声と言葉に合わせて自動で動かす
    /// （3D モデルは、読み込んだ体のアニメーションがあれば、それを使う）
    case auto
    /// 顔も体も、カメラ映像に映っている人の動きを写す
    case camera

    public var label: String {
        switch self {
        case .auto: L("自動", "Automatic")
        case .camera: L("カメラ映像から", "From Camera")
        }
    }

    /// 知らない方式（以前あった「顔のみ」など）が保存されていたら、自動にする
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AvatarMotionMode(rawValue: raw) ?? .auto
    }
}

/// 3D モデルの、手もとの動きのモード。カメラ映像に何が映っているかには関係なく、選んだ動きをする
/// 小道具（キーボード・ゲームコントローラー）の位置と大きさの調整。
/// 位置は、はじめの位置からのずれ（−1...1）。1 は、腕の長さ（肩から手首まで）の半分。手は、小道具に合わせて動く
public struct AvatarPropOffset: Codable, Equatable, Sendable {
    /// 左右。正は、モデルの左（左右反転していない絵では、画面の右）
    public var x: Double = 0
    /// 上下。正は、上
    public var y: Double = 0
    /// 前後。正は、体から離れる向き
    public var z: Double = 0
    /// 大きさ。はじめの大きさ（体つきから決めた大きさ）に掛ける値
    public var size: Double = 1

    public static let range: ClosedRange<Double> = -1...1
    public static let sizeRange: ClosedRange<Double> = 0.5...2.5

    public init(x: Double = 0, y: Double = 0, z: Double = 0, size: Double = 1) {
        self.x = Self.clamped(x)
        self.y = Self.clamped(y)
        self.z = Self.clamped(z)
        self.size = Self.clampedSize(size)
    }

    /// 調整していないか（はじめの位置・はじめの大きさ）
    public var isInitial: Bool { x == 0 && y == 0 && z == 0 && size == 1 }

    private static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : 0
    }

    private static func clampedSize(_ value: Double) -> Double {
        value.isFinite ? min(max(value, sizeRange.lowerBound), sizeRange.upperBound) : 1
    }

    enum CodingKeys: String, CodingKey { case x, y, z, size }

    /// 無い項目・数でない項目は、調整なし（位置は 0、大きさは 1）。範囲の外の値は、範囲に収める
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Double? { try? c.decodeIfPresent(Double.self, forKey: key) }
        x = Self.clamped(number(.x) ?? 0)
        y = Self.clamped(number(.y) ?? 0)
        z = Self.clamped(number(.z) ?? 0)
        size = Self.clampedSize(number(.size) ?? 1)
    }
}

public enum AvatarActivity: String, Codable, CaseIterable, Sendable {
    /// 手もとの動きを付けない（アニメーションの付け方どおりに動く）
    case standard
    /// キーボードを打つ
    case keyboard
    /// ゲームコントローラーを持って操作する
    case controller

    public var label: String {
        switch self {
        case .standard: L("標準", "Standard")
        case .keyboard: L("キーボード", "Keyboard")
        case .controller: L("ゲームコントローラー", "Game Controller")
        }
    }

    /// 知らないモード（あとの版で増えたもの）が保存されていたら、標準にする
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AvatarActivity(rawValue: raw) ?? .standard
    }
}

/// アバターを置く場所と大きさ。種類（キャラ素材・3D モデル）ごとに、別々に持つ。
/// 絵のまわりの余白が種類で違うので、同じ値では同じ見え方にならない
public struct AvatarPlacement: Encodable, Equatable, Sendable {
    public var anchor: OverlayAnchor
    /// キャンバス短辺に対する高さの割合
    public var size: Double
    /// キャンバス短辺に対する、左右の端からの距離の割合（負の値で画面の外へ出せる）
    public var marginX: Double
    /// キャンバス短辺に対する、上下の端からの距離の割合（負の値で画面の外へ出せる）
    public var marginY: Double
    public var mirrored: Bool

    public init(anchor: OverlayAnchor, size: Double, marginX: Double, marginY: Double, mirrored: Bool = false) {
        self.anchor = anchor
        self.size = size
        self.marginX = marginX
        self.marginY = marginY
        self.mirrored = mirrored
    }

    /// 種類ごとの、はじめの値
    public static func initial(for kind: AvatarKind) -> AvatarPlacement {
        switch kind {
        case .character: AvatarPlacement(anchor: .bottomRight, size: 0.40, marginX: -0.01, marginY: -0.05)
        case .vrm: AvatarPlacement(anchor: .bottomRight, size: 0.38, marginX: -0.03, marginY: -0.01)
        }
    }

    /// 種類ごとに分ける前の、はじめの値。以前のプロジェクトが、手を付けていないままかを見分けるのに使う
    static let former = AvatarPlacement(anchor: .bottomRight, size: 0.34, marginX: 0.03, marginY: 0.02)

    enum CodingKeys: String, CodingKey {
        case anchor, size, marginX, marginY, mirrored
    }

    /// 無い項目は fallback の値にする。数値は範囲に収める
    init<Key: CodingKey>(from c: KeyedDecodingContainer<Key>, keys: (anchor: Key, size: Key, marginX: Key, marginY: Key, mirrored: Key), fallback: AvatarPlacement) throws {
        func number(_ key: Key, _ fallback: Double, _ range: ClosedRange<Double>) throws -> Double {
            guard let value = try c.decodeIfPresent(Double.self, forKey: key), value.isFinite else { return fallback }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        anchor = try c.decodeIfPresent(OverlayAnchor.self, forKey: keys.anchor) ?? fallback.anchor
        size = try number(keys.size, fallback.size, 0.02...2)
        marginX = try number(keys.marginX, fallback.marginX, -2...2)
        marginY = try number(keys.marginY, fallback.marginY, -2...2)
        mirrored = try c.decodeIfPresent(Bool.self, forKey: keys.mirrored) ?? fallback.mirrored
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(anchor, forKey: .anchor)
        try c.encode(size, forKey: .size)
        try c.encode(marginX, forKey: .marginX)
        try c.encode(marginY, forKey: .marginY)
        try c.encode(mirrored, forKey: .mirrored)
    }
}

public struct AvatarSettings: Codable, Equatable, Sendable {
    /// 入れると、カメラ映像の代わりにアバターを出す
    public var enabled: Bool = false
    public var kind: AvatarKind = .character
    /// 素材を選び直したときに変わる値。同じファイル名でも、中身が変わったことがわかるようにする
    public var stamp: Double?
    /// キャラ素材の名前（この Mac の素材置き場の中のフォルダ名）。素材そのものは、プロジェクトに入れない
    public var character: String?
    /// キャラ素材の、部品ごとの番号（"00" など）。キーは AvatarPart の名前。無い部品は重ねない
    public var parts: [String: String] = [:]
    /// キャラ素材の、話しているあいだだけ差し替える体の番号。差し替えないなら nil
    public var talkingBody: String?
    /// キャラ素材の、気分ごとに差し替える部品。キーは AvatarMood.Kind の名前、値は部品ごとの番号。
    /// 差し替えない気分は入れない
    public var moodParts: [String: [String: String]] = [:]
    /// 3D モデルのファイル名（プロジェクトの avatar フォルダの中）
    public var model: String?
    /// アプリに入っているサンプルの 3D モデルの名前。サンプルを使っているときだけ入る
    public var sample: String?
    /// 3D モデルの作者が求めているクレジット表記。モデルを読み込んだときに、モデルの中の利用条件から入れる
    public var credit: String?
    /// 3D モデルの寄り具合（0...1）。0 は全身、0.5 は腰から上、0.75 は胸から上、1 は顔
    public var zoom: Double = 0.34
    /// 3D モデルの向き（ラジアン）。yaw は画面の右を向くと正、pitch は上から見下ろすと正。
    /// はじめは、少し斜め（左右 -23°、上下 +4°）
    public var yaw: Double = -23 * Double.pi / 180
    public var pitch: Double = 4 * Double.pi / 180
    /// 3D モデルに当てるライトの明るさ。1 が標準。下げると、白っぽいモデルの白飛びが収まる
    public var light: Double = 0.8
    public static let lightRange: ClosedRange<Double> = 0.3...1.5
    /// 置く場所と大きさ。種類ごとに持ち、種類を切り替えると、その種類の値になる
    public var characterPlacement = AvatarPlacement.initial(for: .character)
    public var vrmPlacement = AvatarPlacement.initial(for: .vrm)

    /// いまの種類の、置く場所と大きさ
    public var placement: AvatarPlacement {
        get { kind == .vrm ? vrmPlacement : characterPlacement }
        set {
            if kind == .vrm { vrmPlacement = newValue } else { characterPlacement = newValue }
        }
    }
    public var anchor: OverlayAnchor {
        get { placement.anchor }
        set { placement.anchor = newValue }
    }
    /// キャンバス短辺に対する高さの割合
    public var size: Double {
        get { placement.size }
        set { placement.size = newValue }
    }
    /// キャンバス短辺に対する、左右の端からの距離の割合（負の値で画面の外へ出せる）
    public var marginX: Double {
        get { placement.marginX }
        set { placement.marginX = newValue }
    }
    /// キャンバス短辺に対する、上下の端からの距離の割合（負の値で画面の外へ出せる）
    public var marginY: Double {
        get { placement.marginY }
        set { placement.marginY = newValue }
    }
    public var mirrored: Bool {
        get { placement.mirrored }
        set { placement.mirrored = newValue }
    }
    /// 口の感度（0...1）。大きいほど、小さな声でも口が開く
    public var sensitivity: Double = 0.5
    /// 体の動きの感度（0...1）。カメラ映像から動かすときは、映像の人の動きをどれだけ大きく写すか。
    /// キャラ素材を自動で動かすときは、声に合わせた動き（ゆれ・弾み・かしげ）の大きさ
    public var motion: Double = 0.6
    /// アニメーションの付け方（自動・カメラ映像から）
    public var motionMode: AvatarMotionMode = .auto
    /// 3D モデルの、手もとの動きのモード（標準・キーボード・ゲームコントローラー）。キャラ素材では使わない
    public var activity: AvatarActivity = .standard

    /// 小道具（キーボード・ゲームコントローラー）の位置と大きさの調整。モードごとに持つ
    public var keyboardOffset = AvatarPropOffset()
    public var controllerOffset = AvatarPropOffset()

    /// いまのモードの、小道具の位置と大きさの調整。標準のモードでは、調整なし
    public var propOffset: AvatarPropOffset {
        get {
            switch activity {
            case .keyboard: keyboardOffset
            case .controller: controllerOffset
            case .standard: AvatarPropOffset()
            }
        }
        set {
            switch activity {
            case .keyboard: keyboardOffset = newValue
            case .controller: controllerOffset = newValue
            case .standard: break
            }
        }
    }

    /// いまの種類で使う、手もとの動きのモード。キャラ素材では、いつも標準
    public var handActivity: AvatarActivity { kind == .vrm ? activity : .standard }
    /// 手もとの動きで、手が表示範囲の下に切れはじめる寄り具合。これより寄せると、手もとが映らない
    public static let handsVisibleZoom = 0.55

    /// 3D モデルを自動で動かすときの、動きの大きさ。体の動きの感度の、はじめの値と同じ
    public static let automaticMotion = 0.6
    /// 体の動きの感度を選べるか。カメラ映像から動かすときと、キャラ素材を自動で動かすとき。
    /// 3D モデルを自動で動かすときは、体のアニメーションで動かすので、選べない
    public var usesMotionSetting: Bool { motionMode == .camera || kind == .character }
    /// いまの付け方での、動きの大きさ（0...1）
    public var motionAmount: Double { usesMotionSetting ? min(max(motion, 0), 1) : Self.automaticMotion }

    public init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, kind, stamp, character, parts, talkingBody, moodParts, model, sample, credit, framing, zoom, yaw, pitch, light, characterPlacement, vrmPlacement, anchor, size, marginX, marginY, mirrored, sensitivity, motion, motionMode, activity, keyboardOffset, controllerOffset
    }

    /// 無い項目は既定値にする。項目が増えても、以前のプロジェクトを読める
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AvatarSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        kind = try c.decodeIfPresent(AvatarKind.self, forKey: .kind) ?? d.kind
        stamp = try c.decodeIfPresent(Double.self, forKey: .stamp)
        character = try c.decodeIfPresent(String.self, forKey: .character)
        parts = try c.decodeIfPresent([String: String].self, forKey: .parts) ?? d.parts
        talkingBody = try c.decodeIfPresent(String.self, forKey: .talkingBody)
        moodParts = try c.decodeIfPresent([String: [String: String]].self, forKey: .moodParts) ?? d.moodParts
        model = try c.decodeIfPresent(String.self, forKey: .model)
        sample = try c.decodeIfPresent(String.self, forKey: .sample)
        credit = try c.decodeIfPresent(String.self, forKey: .credit)
        // 数値は範囲に収める。手で書き換えたファイルの極端な値で、描画が壊れないようにする
        func number(_ key: CodingKeys, _ fallback: Double, _ range: ClosedRange<Double>) throws -> Double {
            guard let value = try c.decodeIfPresent(Double.self, forKey: key), value.isFinite else { return fallback }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        // 置く場所と大きさを種類ごとに分ける前のプロジェクトか。
        // そのプロジェクトでは、無い項目は、そのころのはじめの値（正面・標準の明るさなど）として読む
        let current = c.contains(.characterPlacement) || c.contains(.vrmPlacement)
        // 寄り具合が無ければ、以前の選び方（胸から上・腰から上・全身）から決める
        let legacy = try c.decodeIfPresent(AvatarFraming.self, forKey: .framing)?.zoom
        zoom = try number(.zoom, legacy ?? (current ? d.zoom : Self.former.zoom), 0...1)
        yaw = try number(.yaw, current ? d.yaw : Self.former.yaw, -Double.pi...Double.pi)
        pitch = try number(.pitch, current ? d.pitch : Self.former.pitch, -Self.pitchLimit...Self.pitchLimit)
        light = try number(.light, current ? d.light : Self.former.light, Self.lightRange)
        if current {
            func stored(_ key: CodingKeys, _ kind: AvatarKind) throws -> AvatarPlacement {
                guard c.contains(key) else { return .initial(for: kind) }
                let nested = try c.nestedContainer(keyedBy: AvatarPlacement.CodingKeys.self, forKey: key)
                return try AvatarPlacement(from: nested, keys: (.anchor, .size, .marginX, .marginY, .mirrored), fallback: .initial(for: kind))
            }
            characterPlacement = try stored(.characterPlacement, .character)
            vrmPlacement = try stored(.vrmPlacement, .vrm)
        } else {
            // 置く場所と大きさは 1 組だけ。選んでいる種類の値として読む
            let stored = try AvatarPlacement(from: c, keys: (.anchor, .size, .marginX, .marginY, .mirrored), fallback: .former)
            // アバターを出しておらず、どの値もそのころのはじめの値のままなら、手を付けていないプロジェクト。
            // いまのはじめの値にする。出しているか、値を変えてあれば、保存してある値をそのまま使う
            let untouched = !enabled && legacy == nil && stored == .former
                && zoom == Self.former.zoom && yaw == Self.former.yaw && pitch == Self.former.pitch && light == Self.former.light
            if untouched {
                zoom = d.zoom
                yaw = d.yaw
                pitch = d.pitch
                light = d.light
            } else {
                placement = stored
            }
        }
        sensitivity = try number(.sensitivity, d.sensitivity, 0...1)
        motion = try number(.motion, d.motion, 0...1)
        motionMode = try c.decodeIfPresent(AvatarMotionMode.self, forKey: .motionMode) ?? d.motionMode
        // 無ければ標準（いままでの動き）。文字列でない値が入っていても、読み込みを止めない
        activity = (try? c.decodeIfPresent(AvatarActivity.self, forKey: .activity)) ?? d.activity
        // 無ければ調整なし。壊れた値が入っていても、読み込みを止めない
        keyboardOffset = (try? c.decodeIfPresent(AvatarPropOffset.self, forKey: .keyboardOffset)) ?? d.keyboardOffset
        controllerOffset = (try? c.decodeIfPresent(AvatarPropOffset.self, forKey: .controllerOffset)) ?? d.controllerOffset
    }

    /// 以前の選び方（framing）は、書き出さない
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(stamp, forKey: .stamp)
        try c.encodeIfPresent(character, forKey: .character)
        try c.encode(parts, forKey: .parts)
        try c.encodeIfPresent(talkingBody, forKey: .talkingBody)
        try c.encode(moodParts, forKey: .moodParts)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(sample, forKey: .sample)
        try c.encodeIfPresent(credit, forKey: .credit)
        try c.encode(zoom, forKey: .zoom)
        try c.encode(yaw, forKey: .yaw)
        try c.encode(pitch, forKey: .pitch)
        try c.encode(light, forKey: .light)
        try c.encode(characterPlacement, forKey: .characterPlacement)
        try c.encode(vrmPlacement, forKey: .vrmPlacement)
        try c.encode(sensitivity, forKey: .sensitivity)
        try c.encode(motion, forKey: .motion)
        try c.encode(motionMode, forKey: .motionMode)
        try c.encode(activity, forKey: .activity)
        try c.encode(keyboardOffset, forKey: .keyboardOffset)
        try c.encode(controllerOffset, forKey: .controllerOffset)
    }

    /// 上下に傾けられる角度の上限（ラジアン）
    public static let pitchLimit = 0.6

    /// 置く場所と大きさを種類ごとに分ける前の、3D モデルのはじめの値（腰から上・正面・標準の明るさ）
    static let former = (zoom: 0.5, yaw: 0.0, pitch: 0.0, light: 1.0)

    /// 3D モデルの絵の、高さに対する幅の割合。全身は細く、寄るほど正方形に近づける
    public static func aspect(zoom: Double) -> Double {
        let z = min(max(zoom, 0), 1)
        if z < 0.5 { return 0.55 + (0.9 - 0.55) * z / 0.5 }
        if z < 0.75 { return 0.9 + (1.0 - 0.9) * (z - 0.5) / 0.25 }
        return 1
    }

    /// 横を示す体のアニメーションで、体の右の手を上げるか。画面の内側を示すようにする：
    /// アバターが画面の右側にいれば、向かって左の手。そのほかは、向かって右の手。左右反転していれば、逆の手になる
    public var pointsWithRightHand: Bool { anchor.isRight != mirrored }

    /// キャラ素材の、選んでいる部品の番号。重ねないなら nil
    public func part(_ part: AvatarPart) -> String? { parts[part.rawValue] }
}

public extension Project {
    /// 3D モデルを、プロジェクトの中に置くときのファイル名
    static let avatarModelFileName = "model.vrm"

    /// アバターの画像と 3D モデルを置くフォルダ
    var avatarDirectory: URL { Self.avatarDirectory(in: url) }

    static func avatarDirectory(in directory: URL) -> URL {
        directory.appendingPathComponent("avatar", isDirectory: true)
    }
}

public extension ProjectManifest {
    /// 収録した声の代わりに、キャラクター音声を鳴らすか
    var usesCharacterVoice: Bool { voice.mode == .character && !voice.clips.isEmpty }

    /// 3D モデルの場所。フォルダの外を指す名前や、無いファイルなら nil
    func avatarModelURL(in directory: URL) -> URL? {
        guard avatar.enabled, avatar.kind == .vrm else { return nil }
        // サンプルは、アプリの中のファイルを使う
        if let sample = avatar.sample { return AvatarSample.named(sample)?.url }
        guard let name = avatar.model else { return nil }
        let folder = Project.avatarDirectory(in: directory)
        guard Project.isContained(name, in: folder) else { return nil }
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

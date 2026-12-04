import CoreGraphics
import Foundation
import ImageIO

// MARK: - キャラ素材（部品を重ねて作る立ち絵）

/// キャラ素材 1 体ぶんの目録。フォルダの中の部品を調べたもの。2 つの形のフォルダを読める。
///
/// 1. nicotalk（開発元：nicotalk＆キャラ素材配布所）の「キャラ素材」の形。
///    「体」「顔」「髪」「眉」「目」「口」「後」「他」のフォルダに、同じ大きさの PNG が 2 桁の番号で入っている。
///    目と口は、番号のあとに a〜j が付いた絵がコマになる（目は開→閉、口は閉→開の順）。
///    読めるのは、この基本の形（キャラ素材スクリプト Ver4 のころの構成）。
///    Ver5 で増えた色変えや服の着せ替え（「服上」「服下」、色の違いを表す文字の付く絵）は読まない。
/// 2. ゆっくり MovieMaker4（YMM4）の「動く立ち絵」の形。
///    「体」「顔色」「髪」「眉」「目」「口」「後」「他」のフォルダに、好きな名前の PNG が入っている。
///    目と口は、「名前.0.png」が閉じた絵、「名前.1.png」…が途中、「名前.png」が開いた絵。
///
/// どちらも、読むのは絵と設定のファイルだけ。「キャラ素材スクリプト」そのものは使っていない
public struct AvatarCharacter: Sendable, Equatable {
    public enum Format: String, Sendable {
        case nicotalk, ymm4

        public var label: String {
            switch self {
            case .nicotalk: L("キャラ素材（nicotalk）の形式", "nicotalk character material format")
            case .ymm4: L("動く立ち絵（YMM4）の形式", "YMM4 animated character format")
            }
        }
    }

    /// 部品 1 つ（番号や名前 1 つぶん）
    public struct Item: Sendable, Equatable, Identifiable {
        /// 番号（"00" など）か、名前
        public var id: String
        /// 重ねる絵。目と口は、動きのコマの順（目は開→閉、口は閉→開）。ほかの部品は、ふつう 1 枚
        public var files: [URL]
        /// いちばん手前の側に重ねる絵（半透明の前髪、手前に置く「後」の絵）と、その不透明度
        public var front: [URL] = []
        public var frontOpacity = 1.0
        /// 重ね方（Core Image のフィルター名）。あれば、ほかの部品より手前に、この重ね方で描く
        public var blend: String?
        /// 眉も描いてある目の絵。眉の部品は重ねない
        public var includesBrow = false
        /// 口も描いてある目の絵。口の部品は重ねない
        public var includesMouth = false

        public var isAnimated: Bool { files.count > 1 }
    }

    /// 素材に付いている、部品の組み合わせ（全/セット.txt）
    public struct Preset: Sendable, Equatable, Identifiable {
        public var id: String
        public var parts: [String: String]
    }

    public var name: String
    public var directory: URL
    public var format: Format
    /// 絵の大きさ（ピクセル）
    public var size: CGSize
    public var items: [AvatarPart: [Item]]
    public var presets: [Preset]
    /// 素材に付いている説明や規約の文書
    public var documents: [URL]

    public func items(_ part: AvatarPart) -> [Item] { items[part] ?? [] }

    public func item(_ part: AvatarPart, _ id: String?) -> Item? {
        guard let id else { return nil }
        return items(part).first { $0.id == id }
    }

    /// はじめに選んでおく部品。素材に付いている最初のセットと、各部品の最初のもの
    public var defaultParts: [String: String] {
        var parts: [String: String] = [:]
        for part in [AvatarPart.body, .face, .hair, .brow, .eye, .mouth] {
            // 目と口は、動くものを先に選ぶ
            if let first = items(part).first(where: \.isAnimated) ?? items(part).first { parts[part.rawValue] = first.id }
        }
        // YMM4 の顔色は、重ねなくても成り立つ。はじめは重ねない
        if format == .ymm4 { parts[AvatarPart.face.rawValue] = nil }
        if let preset = presets.first { parts = applying(preset, to: parts) }
        return parts
    }

    /// セットを当てた部品。セットに書かれない髪は、そのままにする
    public func applying(_ preset: Preset, to parts: [String: String]) -> [String: String] {
        var parts = parts
        for part in AvatarPart.allCases where part != .hair {
            parts[part.rawValue] = preset.parts[part.rawValue]
        }
        return parts
    }

    // MARK: 調べる

    /// directory の中を調べる。部品が 1 つも無ければ nil
    public static func scan(directory: URL) -> AvatarCharacter? {
        let files = FileManager.default
        let format = format(of: directory)
        var items: [AvatarPart: [Item]] = [:]
        var size = CGSize.zero
        for part in AvatarPart.allCases {
            guard let folder = part.folders.lazy.compactMap({ subfolder(named: $0, in: directory) }).first else { continue }
            let found = format == .nicotalk ? nicotalkItems(in: folder, part: part) : ymm4Items(in: folder, part: part)
            guard !found.isEmpty else { continue }
            items[part] = found
            // 絵の大きさは、体の絵から取る（無ければ、最初に見つかった部品）
            if size == .zero || part == .body, let url = found.first?.files.first, let s = pixelSize(of: url) { size = s }
        }
        guard !items.isEmpty, size.width >= 1, size.height >= 1 else { return nil }

        var presets: [Preset] = []
        if let all = subfolder(named: "全", in: directory),
           let names = try? files.contentsOfDirectory(atPath: all.path),
           let name = names.first(where: { $0.lowercased() == "セット.txt" }),
           isPlainFile(all.appendingPathComponent(name)) {
            presets = Self.presets(at: all.appendingPathComponent(name), items: items)
        }

        let names = (try? files.contentsOfDirectory(atPath: directory.path)) ?? []
        let documents = names.filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".txt") }.sorted()
            .map { directory.appendingPathComponent($0) }
            .filter(isPlainFile)
        return AvatarCharacter(name: directory.lastPathComponent, directory: directory, format: format, size: size, items: items, presets: presets, documents: documents)
    }

    /// フォルダの形を見分ける。「顔色」があれば YMM4、「全」か「顔」があれば nicotalk。
    /// どちらも無ければ、目と口の絵の名前で決める（番号と英字だけなら nicotalk）
    static func format(of directory: URL) -> Format {
        if subfolder(named: "顔色", in: directory) != nil { return .ymm4 }
        if subfolder(named: "全", in: directory) != nil || subfolder(named: "顔", in: directory) != nil { return .nicotalk }
        for part in [AvatarPart.eye, .mouth] {
            guard let folder = subfolder(named: part.folder, in: directory) else { continue }
            for name in pngNames(in: folder) {
                let stem = String(name.dropLast(4))
                guard let (number, suffix) = split(fileName: name), number.count == 2,
                      !stem.contains("."), suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
                else { return .ymm4 }
            }
        }
        return .nicotalk
    }

    /// ふつうのファイルか（フォルダでも、リンクでもない）。
    /// 素材は人から受け取ることがある。リンクを使って、素材の外のファイルを読ませるものは受け付けない
    static func isPlainFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    /// ふつうのフォルダか（リンクでない）
    static func isPlainFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    /// 付いている文書を開いてよいか。素材のフォルダの直下にある、ふつうのファイルだけ
    public func canOpen(_ document: URL) -> Bool {
        documents.contains(document) && document.pathExtension.lowercased() == "txt"
            && Self.isPlainFile(document) && Project.isContained(document.lastPathComponent, in: directory)
    }

    /// 名前が name のフォルダ
    static func subfolder(named name: String, in directory: URL) -> URL? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path),
              let match = names.first(where: { $0 == name })
        else { return nil }
        let url = directory.appendingPathComponent(match, isDirectory: true)
        return isPlainFolder(url) ? url : nil
    }

    /// フォルダの中の PNG の名前。ふつうのファイルだけ
    static func pngNames(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".png") && isPlainFile(folder.appendingPathComponent($0)) }
    }

    /// ファイル名を、番号と、そのあとの文字に分ける。"00a.png" → ("00", "a")。番号で始まらない名前は nil
    static func split(fileName: String) -> (number: String, suffix: String)? {
        guard fileName.lowercased().hasSuffix(".png") else { return nil }
        let stem = String(fileName.dropLast(4))
        let number = String(stem.prefix { $0.isASCII && $0.isNumber })
        guard !number.isEmpty else { return nil }
        return (number, String(stem.dropFirst(number.count)).lowercased())
    }

    // MARK: nicotalk の形

    private static func nicotalkItems(in folder: URL, part: AvatarPart) -> [Item] {
        var groups: [String: [(suffix: String, url: URL)]] = [:]
        for name in pngNames(in: folder) {
            guard let (number, suffix) = split(fileName: name) else { continue }
            groups[number, default: []].append((suffix, folder.appendingPathComponent(name)))
        }
        let numbers = groups.keys.sorted { ($0.count, $0) < ($1.count, $1) }

        // 髪は選ぶものではなく、2 枚で 1 組。00 が眉・目・口の奥の前髪、01 がその手前に重ねる半透明の前髪
        if part == .hair {
            let bare = numbers.compactMap { number in groups[number]?.first { $0.suffix.isEmpty }.map { (number, $0.url) } }
            guard let under = bare.first else { return [] }
            var item = Item(id: under.0, files: [under.1])
            if bare.count > 1 { item.front = [bare[1].1] }
            return [item]
        }

        return numbers.compactMap { number in
            // 番号だけの絵が先頭。そのあとに、付いている文字の順
            let sorted = (groups[number] ?? []).sorted { $0.suffix < $1.suffix }
            let bare = sorted.first { $0.suffix.isEmpty }
            switch part {
            case .eye, .mouth:
                // もとになる絵は、番号だけのもの。無ければ、眉や口も描いてある目の絵（x, y, z）
                let base = bare ?? sorted.first { ["x", "y", "z"].contains($0.suffix) }
                // コマは a〜j の 1 文字。そのほか（ゆっくり閉じる k〜t、繰り返しの aa〜zz など）は使わない
                let frames = sorted.filter { $0.suffix.count == 1 && ("a"..."j").contains($0.suffix) }
                let files = (base.map { [$0.url] } ?? []) + frames.map(\.url)
                guard !files.isEmpty else { return nil }
                var item = Item(id: number, files: files)
                if part == .eye {
                    item.includesBrow = base?.suffix == "z" || base?.suffix == "x"
                    item.includesMouth = base?.suffix == "y" || base?.suffix == "x"
                }
                return item
            case .face:
                // a は奥に重ねる絵（赤面など）。b は、いちばん手前に乗算で重ねる絵（青ざめた顔など）
                if let base = bare ?? sorted.first(where: { $0.suffix == "a" }) { return Item(id: number, files: [base.url]) }
                guard let over = sorted.first(where: { $0.suffix == "b" }) else { return nil }
                var item = Item(id: number, files: [over.url])
                item.blend = "CIMultiplyBlendMode"
                return item
            case .back:
                // u1〜u9 はいちばん奥、m1〜m9 はいちばん手前。同じ番号のものは、すべて重ねる
                func numbered(_ letter: Character) -> [URL] {
                    sorted.filter { $0.suffix.count == 2 && $0.suffix.first == letter && $0.suffix.last?.isNumber == true }.map(\.url)
                }
                let behind = (bare.map { [$0.url] } ?? []) + numbered("u")
                let front = numbered("m")
                guard !behind.isEmpty || !front.isEmpty else { return nil }
                var item = Item(id: number, files: behind)
                item.front = front
                return item
            default:
                // 動かない部品は 1 枚だけ使う（番号だけの絵が無ければ、最初のもの）
                return (bare ?? sorted.first).map { Item(id: number, files: [$0.url]) }
            }
        }
    }

    /// セットの定義を読む。「01=顔00-眉00-目00-口00-体00-後00-他00」の形。素材に無い番号は入れない
    static func presets(at url: URL, items: [AvatarPart: [Item]]) -> [Preset] {
        guard isPlainFile(url), let data = try? Data(contentsOf: url), data.count < 1_000_000 else { return [] }
        // 古い素材は Shift_JIS、新しいものは UTF-8 のことがある
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS) else { return [] }
        var presets: [Preset] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let id = pair[0].trimmingCharacters(in: .whitespaces)
            var parts: [String: String] = [:]
            for token in pair[1].split(separator: "-") {
                let token = token.trimmingCharacters(in: .whitespaces)
                let folder = String(token.prefix { !($0.isASCII && $0.isNumber) })
                let number = String(token.dropFirst(folder.count))
                guard let part = AvatarPart.allCases.first(where: { $0.folders.contains(folder) }),
                      items[part]?.contains(where: { $0.id == number }) == true
                else { continue }
                parts[part.rawValue] = number
            }
            if !id.isEmpty, !parts.isEmpty { presets.append(Preset(id: id, parts: parts)) }
            if presets.count >= 2000 { break }
        }
        return presets
    }

    // MARK: YMM4 の形

    private static func ymm4Items(in folder: URL, part: AvatarPart) -> [Item] {
        // 「名前.png」がもとの絵。「名前.0.png」「名前.1.png」…がコマ
        var bases: [String: URL] = [:]
        var frames: [String: [(index: Int, url: URL)]] = [:]
        for name in pngNames(in: folder) {
            let stem = String(name.dropLast(4))
            let url = folder.appendingPathComponent(name)
            if let dot = stem.lastIndex(of: ".") {
                let tag = stem[stem.index(after: dot)...]
                // あいうえお口パクの絵（.a .i .u .e .o）は使わない。口は声の大きさで開く
                if let index = Int(tag), index >= 0, index < 100 { frames[String(stem[..<dot]), default: []].append((index, url)) }
            } else {
                bases[stem] = url
            }
        }
        return bases.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
            guard let base = bases[name] else { return Item(id: name, files: []) }
            var item = Item(id: name, files: [base])
            let settings = ini(at: folder.appendingPathComponent("\(name).ini"))
            switch part {
            case .eye:
                // .0 が閉じた絵。開→閉の順に並べる
                item.files = [base] + (frames[name] ?? []).sorted { $0.index > $1.index }.map(\.url)
            case .mouth:
                // .0 が閉じた絵。閉→開の順に並べる
                item.files = (frames[name] ?? []).sorted { $0.index < $1.index }.map(\.url) + [base]
            case .hair:
                // 不透明度が書いてあれば、同じ絵を、眉・目・口の手前にも半透明で重ねる（眉が髪に透けて見える）
                if let opacity = settings["opacity"].flatMap(Double.init), opacity.isFinite, opacity > 0.001 {
                    item.front = [base]
                    item.frontOpacity = min(opacity, 1)
                }
            case .face:
                // 顔色の重ね方。通常（0）以外は、ほかの部品より手前に描く
                item.blend = settings["blend"].flatMap(Int.init).flatMap(blendFilter)
            default:
                break
            }
            return item
        }.filter { !$0.files.isEmpty }
    }

    /// YMM4 の合成モードの番号に当たる、Core Image のフィルター名。通常や、対応していない番号は nil
    private static func blendFilter(_ mode: Int) -> String? {
        switch mode {
        case 1: "CIAdditionCompositing"
        case 2: "CISubtractBlendMode"
        case 3: "CIMultiplyBlendMode"
        case 4: "CIScreenBlendMode"
        case 5: "CIOverlayBlendMode"
        case 6: "CILightenBlendMode"
        case 7: "CIDarkenBlendMode"
        case 8: "CILuminosityBlendMode"
        case 9: "CIColorBlendMode"
        case 12: "CIDifferenceBlendMode"
        default: nil
        }
    }

    /// 「名前=値」の行を読む。無いファイルなら空
    private static func ini(at url: URL) -> [String: String] {
        guard isPlainFile(url), let data = try? Data(contentsOf: url), data.count < 100_000,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS)
        else { return [:] }
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            values[pair[0].trimmingCharacters(in: .whitespaces).lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
        }
        return values
    }

    private static func pixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Double,
              let h = properties[kCGImagePropertyPixelHeight] as? Double,
              w >= 1, h >= 1, w <= 16384, h <= 16384
        else { return nil }
        return CGSize(width: w, height: h)
    }
}

/// キャラ素材の、いまの設定で重ねる絵
public struct AvatarCharacterLook: Sendable, Equatable {
    public struct Layer: Sendable, Equatable {
        public var url: URL
        public var opacity = 1.0
        /// 重ね方（Core Image のフィルター名）。nil ならふつうに重ねる
        public var blend: String?

        public init(_ url: URL, opacity: Double = 1, blend: String? = nil) {
            self.url = url
            self.opacity = opacity
            self.blend = blend
        }
    }

    public var size: CGSize
    /// 眉・目・口より奥に重ねる絵（後ろ・体・顔・髪）
    public var back: [Layer]
    /// 話しているあいだの体に差し替えたときの、奥の絵。差し替えないなら nil
    public var talkingBack: [Layer]?
    public var brow: [Layer]
    /// 目のコマ（開→閉）。1 枚なら動かない
    public var eyes: [URL]
    /// 口のコマ（閉→開）。1 枚なら動かない
    public var mouth: [URL]
    /// 眉・目・口を重ねる順。nicotalk は眉→目→口、YMM4 は口→目→眉
    public var browFirst: Bool
    /// 眉・目・口より手前に重ねる絵（半透明の前髪・重ね方を指定した顔・その他）
    public var front: [Layer]

    /// 口の開き（0...1）と目の閉じ具合（0...1）に合う絵を、奥から順に並べる
    public func layers(mouth openness: Double, blink: Double, talking: Bool) -> [Layer] {
        let eye = Self.frame(eyes, blink).map { [Layer($0)] } ?? []
        let lips = Self.frame(mouth, openness).map { [Layer($0)] } ?? []
        let middle = browFirst ? brow + eye + lips : lips + eye + brow
        return (talking ? (talkingBack ?? back) : back) + middle + front
    }

    static func frame(_ frames: [URL], _ amount: Double) -> URL? {
        guard !frames.isEmpty else { return nil }
        let clamped = amount.isFinite ? min(max(amount, 0), 1) : 0
        return frames[min(Int((clamped * Double(frames.count - 1)).rounded()), frames.count - 1)]
    }
}

public extension AvatarCharacter {
    /// settings で選んでいる部品を重ねる順に並べる。重ねる絵が無ければ nil
    func look(for settings: AvatarSettings) -> AvatarCharacterLook? {
        typealias Layer = AvatarCharacterLook.Layer
        func chosen(_ part: AvatarPart) -> Item? { item(part, settings.part(part)) }
        func plain(_ item: Item?) -> [Layer] { (item?.files ?? []).map { Layer($0) } }

        let face = chosen(.face)
        let hair = chosen(.hair)
        let behind = chosen(.back)
        func back(body: Item?) -> [Layer] {
            plain(behind) + plain(body) + (face?.blend == nil ? plain(face) : []) + plain(hair)
        }
        var talking: [Layer]?
        if let gesture = settings.talkingBody, gesture != settings.part(.body), let body = item(.body, gesture) {
            talking = back(body: body)
        }
        // 眉や口も描いてある目の絵を選んでいたら、その部品は重ねない
        let eye = chosen(.eye)
        var front: [Layer] = (hair?.front ?? []).map { Layer($0, opacity: hair?.frontOpacity ?? 1) }
        if let face, let blend = face.blend { front += face.files.map { Layer($0, blend: blend) } }
        front += plain(chosen(.other))
        front += (behind?.front ?? []).map { Layer($0) }

        let look = AvatarCharacterLook(
            size: size, back: back(body: chosen(.body)), talkingBack: talking,
            brow: eye?.includesBrow == true ? [] : plain(chosen(.brow)),
            eyes: eye?.files ?? [],
            mouth: eye?.includesMouth == true ? [] : (chosen(.mouth)?.files ?? []),
            browFirst: format == .nicotalk,
            front: front
        )
        return look.back.isEmpty && look.brow.isEmpty && look.eyes.isEmpty && look.mouth.isEmpty && look.front.isEmpty ? nil : look
    }
}

// MARK: - この Mac の素材置き場

/// 読み込んだキャラ素材を置く場所（~/Library/Application Support/Katsuben/characters）。
/// 素材はここにだけ置き、プロジェクトには入れない。プロジェクトを人に渡しても、素材を配ることにならないようにする
/// （キャラ素材の多くは、再配布を禁じている）
public enum AvatarCharacterLibrary {
    public static var directory: URL {
        // テストでは、別の場所を素材置き場にする
        if let path = ProcessInfo.processInfo.environment["KATSUBEN_CHARACTERS"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Katsuben/characters", isDirectory: true)
    }

    public enum ImportError: LocalizedError {
        case noParts
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .noParts:
                L("キャラ素材のフォルダではありません。「体」「目」「口」などのフォルダが入ったフォルダを選択してください。", "This is not a 2D character folder. Choose a folder that contains part folders such as 体, 目 and 口.")
            case .tooLarge:
                L("素材が大きすぎるため、読み込めません。", "The material is too large to import.")
            }
        }
    }

    /// 置いてある素材の名前
    public static func names(in root: URL = directory) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { !$0.hasPrefix(".") && character(named: $0, in: root) != nil }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 名前が name の素材。置き場の外を指す名前や、無い素材なら nil
    public static func character(named name: String?, in root: URL = directory) -> AvatarCharacter? {
        guard let name, !name.isEmpty, !name.hasPrefix("."), Project.isContained(name, in: root) else { return nil }
        return AvatarCharacter.scan(directory: root.appendingPathComponent(name, isDirectory: true))
    }

    /// source のフォルダを、素材置き場にコピーする。同じ名前の素材があれば、置き換える。
    /// コピーするのは、部品の絵と、その設定と、セットの定義と、付いている文書だけ
    @discardableResult
    public static func importFolder(_ source: URL, into root: URL = directory) throws -> String {
        guard let scanned = AvatarCharacter.scan(directory: source) else { throw ImportError.noParts }
        let name = source.lastPathComponent
        // まだ無いフォルダの名前なので、名前そのものが安全か（区切りや「..」を含まないか）だけを見る
        guard !name.isEmpty, !name.hasPrefix("."), Project.isSafeFileName(name) else { throw ImportError.noParts }

        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let temporary = root.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        do {
            var total = 0
            var count = 0
            func copy(_ url: URL, to folder: URL) throws {
                // フォルダやリンクは、コピーしない（リンクの先の、素材と関係ないファイルを取り込まないように）
                guard AvatarCharacter.isPlainFile(url) else { return }
                total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                count += 1
                guard total <= 2_000_000_000, count <= 20000 else { throw ImportError.tooLarge }
                try files.copyItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
            }
            func copyFolder(_ folder: URL, as name: String, where wanted: (String) -> Bool) throws {
                let target = temporary.appendingPathComponent(name, isDirectory: true)
                try files.createDirectory(at: target, withIntermediateDirectories: true)
                for name in try files.contentsOfDirectory(atPath: folder.path) where !name.hasPrefix(".") && wanted(name.lowercased()) {
                    try copy(folder.appendingPathComponent(name), to: target)
                }
            }
            for part in AvatarPart.allCases {
                for name in part.folders {
                    guard let folder = AvatarCharacter.subfolder(named: name, in: source) else { continue }
                    try copyFolder(folder, as: name) { $0.hasSuffix(".png") || $0.hasSuffix(".ini") }
                }
            }
            if let all = AvatarCharacter.subfolder(named: "全", in: source) {
                try copyFolder(all, as: "全") { $0.hasSuffix(".txt") }
            }
            for document in scanned.documents { try copy(document, to: temporary) }

            let target = root.appendingPathComponent(name, isDirectory: true)
            if files.fileExists(atPath: target.path) {
                _ = try files.replaceItemAt(target, withItemAt: temporary)
            } else {
                try files.moveItem(at: temporary, to: target)
            }
        } catch {
            try? files.removeItem(at: temporary)
            throw error
        }
        return name
    }
}

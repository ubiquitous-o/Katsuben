import Foundation

/// ディスク上のプロジェクト（`.katsuben` フォルダ）。
/// 中身: project.json / screen.mov / mic.m4a / camera.mov / events.json / voice/ / avatar/
public struct Project: Sendable {
    public static let fileExtension = "katsuben"
    public static let manifestName = "project.json"

    public var url: URL
    public var manifest: ProjectManifest
    public var events: RecordedEvents

    public init(url: URL, manifest: ProjectManifest, events: RecordedEvents) {
        self.url = url
        self.manifest = manifest
        self.events = events
    }

    public var screenURL: URL { url.appendingPathComponent(manifest.media.screenFile) }
    public var micURL: URL? { manifest.media.micFile.map { url.appendingPathComponent($0) } }
    public var cameraURL: URL? { manifest.media.cameraFile.map { url.appendingPathComponent($0) } }
    public var voiceDirectory: URL { url.appendingPathComponent("voice", isDirectory: true) }

    /// フォルダ直下のファイル名として安全か（区切りや「..」を含まない、1 つの名前）
    public static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return false }
        return name == (name as NSString).lastPathComponent
    }

    /// name が directory の中のファイルを指しているか。
    /// プロジェクトは人から受け取ることがある。「../」やシンボリックリンクで、
    /// フォルダの外のファイルを読ませるものは受け付けない
    public static func isContained(_ name: String, in directory: URL) -> Bool {
        guard isSafeFileName(name) else { return false }
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let target = directory.appendingPathComponent(name).resolvingSymlinksInPath().standardizedFileURL.path
        return target.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}

public enum ProjectStoreError: LocalizedError {
    case notAProject(URL)

    public var errorDescription: String? {
        switch self {
        case .notAProject(let url): L("プロジェクトとして開けません: \(url.lastPathComponent)", "Not a valid project: \(url.lastPathComponent)")
        }
    }
}

public enum ProjectStore {
    private static let recentsKey = "recentProjects"

    public static var defaultDirectory: URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies")
        return movies.appendingPathComponent("Katsuben", isDirectory: true)
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// 新しい録画用の空フォルダを作る
    public static func createProjectDirectory(name: String, in parent: URL? = nil) throws -> URL {
        let parent = parent ?? defaultDirectory
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        var candidate = parent.appendingPathComponent("\(name).\(Project.fileExtension)", isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(name) \(n).\(Project.fileExtension)", isDirectory: true)
            n += 1
        }
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
        return candidate
    }

    public static func defaultName(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return L("録画 \(f.string(from: date))", "Recording \(f.string(from: date))")
    }

    public static func load(_ url: URL) throws -> Project {
        let manifestURL = url.appendingPathComponent(Project.manifestName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw ProjectStoreError.notAProject(url)
        }
        var manifest = try decoder().decode(ProjectManifest.self, from: Data(contentsOf: manifestURL))
        // ファイル名はプロジェクトのフォルダの中だけを指せる。外を指すものは使わない
        guard Project.isContained(manifest.media.screenFile, in: url) else {
            throw ProjectStoreError.notAProject(url)
        }
        if let name = manifest.media.micFile, !Project.isContained(name, in: url) { manifest.media.micFile = nil }
        if let name = manifest.media.cameraFile, !Project.isContained(name, in: url) { manifest.media.cameraFile = nil }
        if !Project.isContained(manifest.media.eventsFile, in: url) { manifest.media.eventsFile = MediaInfo().eventsFile }
        let voiceDirectory = url.appendingPathComponent("voice", isDirectory: true)
        manifest.voice.clips.removeAll { !Project.isContained($0.file, in: voiceDirectory) }
        let avatarDirectory = Project.avatarDirectory(in: url)
        if let name = manifest.avatar.model, !Project.isContained(name, in: avatarDirectory) { manifest.avatar.model = nil }
        let eventsURL = url.appendingPathComponent(manifest.media.eventsFile)
        let events = (try? decoder().decode(RecordedEvents.self, from: Data(contentsOf: eventsURL))) ?? RecordedEvents()
        return Project(url: url, manifest: manifest, events: events)
    }

    public static func saveManifest(_ manifest: ProjectManifest, to url: URL) throws {
        let data = try encoder().encode(manifest)
        try data.write(to: url.appendingPathComponent(Project.manifestName), options: .atomic)
    }

    public static func saveEvents(_ events: RecordedEvents, to url: URL, fileName: String = "events.json") throws {
        let e = JSONEncoder()
        let data = try e.encode(events)
        try data.write(to: url.appendingPathComponent(fileName), options: .atomic)
    }

    // MARK: 最近使ったプロジェクト

    /// 最近使ったプロジェクト。並びは録画した日時の新しい順。
    /// 開いた順には並べない（開くたびに行が入れ替わると、押したい行の位置が変わってしまう）
    public static func recentProjects(defaults: UserDefaults = .standard) -> [URL] {
        let paths = defaults.stringArray(forKey: recentsKey) ?? []
        let dated: [(url: URL, date: Date)] = paths.map { URL(fileURLWithPath: $0) }.filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent(Project.manifestName).path)
        }.map { ($0, recordedAt($0)) }
        return dated.sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.path < $1.url.path }.map(\.url)
    }

    /// プロジェクトを録画した日時。読めなければ、フォルダを作った日時
    static func recordedAt(_ url: URL) -> Date {
        struct Head: Decodable { var createdAt: Date }
        if let data = try? Data(contentsOf: url.appendingPathComponent(Project.manifestName)),
           let head = try? decoder().decode(Head.self, from: data) {
            return head.createdAt
        }
        return (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    /// 開いたプロジェクトを覚える。覚えるのは 20 件まで。あふれたら、開いたのがいちばん古いものから外す
    public static func noteRecent(_ url: URL, defaults: UserDefaults = .standard) {
        var paths = defaults.stringArray(forKey: recentsKey) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        defaults.set(Array(paths.prefix(20)), forKey: recentsKey)
    }

    /// フォルダの直下にあるプロジェクト。並びは録画した日時の新しい順
    public static func projects(in directory: URL) -> [URL] {
        let children = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let dated: [(url: URL, date: Date)] = children.map { URL(fileURLWithPath: $0.path) }.filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent(Project.manifestName).path)
        }.map { ($0, recordedAt($0)) }
        return dated.sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.path < $1.url.path }.map(\.url)
    }

    /// 複数のプロジェクトをまとめて覚える。先頭にあるものほど、あとまで残る
    public static func noteRecent(contentsOf urls: [URL], defaults: UserDefaults = .standard) {
        for url in urls.prefix(20).reversed() { noteRecent(url, defaults: defaults) }
    }
}

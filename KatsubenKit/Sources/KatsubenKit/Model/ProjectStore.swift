import Foundation

/// ディスク上のプロジェクト（`.katsuben` フォルダ）。
/// 中身: project.json / screen.mov / mic.m4a / camera.mov / events.json / voice/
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
}

public enum ProjectStoreError: LocalizedError {
    case notAProject(URL)

    public var errorDescription: String? {
        switch self {
        case .notAProject(let url): "プロジェクトとして開けない: \(url.lastPathComponent)"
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
        return "録画 \(f.string(from: date))"
    }

    public static func load(_ url: URL) throws -> Project {
        let manifestURL = url.appendingPathComponent(Project.manifestName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw ProjectStoreError.notAProject(url)
        }
        let manifest = try decoder().decode(ProjectManifest.self, from: Data(contentsOf: manifestURL))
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

    public static func recentProjects() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
        return paths.map { URL(fileURLWithPath: $0) }.filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent(Project.manifestName).path)
        }
    }

    public static func noteRecent(_ url: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(20)), forKey: recentsKey)
    }
}

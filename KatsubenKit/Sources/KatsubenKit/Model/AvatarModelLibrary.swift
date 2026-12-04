import Foundation

/// 読み込んだ 3D モデル（VRM）を置く場所。一度読み込んだモデルを、元のファイルを動かしたり消したりしたあとでも、
/// ほかのプロジェクトでも選べるようにする。プロジェクトには、選んだモデルのコピーが別に入る
public enum AvatarModelLibrary {
    public static var directory: URL {
        // テストでは、別の場所を置き場にする
        if let path = ProcessInfo.processInfo.environment["KATSUBEN_AVATAR_MODELS"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Katsuben/avatar-models", isDirectory: true)
    }

    public enum ImportError: LocalizedError {
        case notAModel

        public var errorDescription: String? {
            L("VRM 形式のファイルではないか、大きすぎるため、読み込めません。", "The file is not in VRM format or is too large to import.")
        }
    }

    /// 1 つのファイルの大きさの上限と、一覧に出す個数の上限
    static let maxFileSize = 512 * 1024 * 1024
    static let maxFiles = 200

    /// ふつうのファイル（フォルダでもリンクでもない）の VRM で、大きすぎないか
    static func isUsable(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "vrm", Project.isSafeFileName(url.lastPathComponent), !url.lastPathComponent.hasPrefix("."),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= maxFileSize
        else { return false }
        return true
    }

    /// 置いてあるモデルの名前（ファイル名から拡張子を除いたもの）。名前の順
    public static func names(in root: URL = directory) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return files
            .filter { Project.isContained($0, in: root) && isUsable(root.appendingPathComponent($0)) }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .prefix(maxFiles)
            .map { $0 }
    }

    /// name のモデルのファイル。無ければ nil
    public static func url(named name: String, in root: URL = directory) -> URL? {
        let file = name + ".vrm"
        guard Project.isContained(file, in: root) else { return nil }
        let url = root.appendingPathComponent(file)
        return isUsable(url) ? url : nil
    }

    /// モデルのファイルを、置き場にコピーする。同じ名前のものは置き換える。置いたモデルの名前を返す
    @discardableResult
    public static func importFile(_ source: URL, into root: URL = directory) throws -> String {
        guard isUsable(source) else { throw ImportError.notAModel }
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let name = source.deletingPathExtension().lastPathComponent
        let target = root.appendingPathComponent(name + ".vrm")
        // 置き場の中のファイルを選び直したときは、そのまま使う
        if source.resolvingSymlinksInPath().standardizedFileURL == target.resolvingSymlinksInPath().standardizedFileURL { return name }
        // いったん別名でコピーしてから置き換える。途中で失敗しても、前のファイルを残す
        let temporary = root.appendingPathComponent(".\(UUID().uuidString).vrm")
        do {
            try files.copyItem(at: source, to: temporary)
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

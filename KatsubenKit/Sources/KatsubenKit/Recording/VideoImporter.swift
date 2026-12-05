@preconcurrency import AVFoundation
import Foundation
import UniformTypeIdentifiers

public enum VideoImportError: LocalizedError, Equatable {
    /// 動画として開けない（壊れている、対応していない形式）。2 つめは macOS が返した理由
    case unreadable(String, String)
    case noVideo(String)
    case protected(String)
    case undecodable(String)
    case empty(String)
    /// 音声を変換できない。2 つめは macOS が返した理由
    case audioFailed(String, String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let file, let reason):
            L("動画として読み込めません: \(file)（\(reason)）", "Cannot read the file as a video: \(file) (\(reason))")
        case .noVideo(let file):
            L("映像トラックがありません: \(file)", "No video track was found: \(file)")
        case .protected(let file):
            L("コピー保護された動画は読み込めません: \(file)", "Copy-protected videos cannot be imported: \(file)")
        case .undecodable(let file):
            L("この Mac で再生できない形式の映像です: \(file)", "The video uses a format that this Mac cannot play: \(file)")
        case .empty(let file):
            L("映像の長さ、または大きさが 0 です: \(file)", "The video has no duration or no size: \(file)")
        case .audioFailed(let file, let reason):
            L("動画の音声を変換できませんでした: \(file)（\(reason)）", "Could not convert the video's audio: \(file) (\(reason))")
        }
    }
}

/// すでにある動画ファイル（ほかのアプリで録画したものなど）から、プロジェクトを作る。
/// 映像は screen.mov、音声は mic.m4a として、プロジェクトのフォルダの中に写す。
/// Katsuben で録画したプロジェクト（マイクあり・システム音声なし・カメラなし）と同じ形になるので、
/// 編集と書き出しは、録画したものと同じ道を通る。
/// 元のファイルは変更しない。マウス・キー入力の記録（events.json）は作らない
public enum VideoImporter {
    /// 選べるファイルの種類（.mov、.mp4、.m4v）
    public static var contentTypes: [UTType] {
        [.quickTimeMovie, .mpeg4Movie] + [UTType("com.apple.m4v-video")].compactMap { $0 }
    }

    static let screenFile = "screen.mov"
    static let audioFile = "mic.m4a"

    /// source の動画から、parent（既定は ~/Movies/Katsuben/）の中に新しいプロジェクトを作り、その場所を返す。
    /// progress は 0...1。メインスレッド以外から呼ばれる。
    /// 途中でやめるには、呼び出したタスクを取り消す。失敗したとき、やめたときは、作りかけのフォルダを残さない
    public static func importVideo(
        from source: URL, into parent: URL? = nil,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        let file = source.lastPathComponent
        let asset = AVURLAsset(url: source)
        let material: Material
        do {
            material = try await inspect(asset, file: file)
        } catch let error as VideoImportError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw VideoImportError.unreadable(file, error.localizedDescription)
        }
        try Task.checkCancellation()

        let name = projectName(for: source)
        let directory = try ProjectStore.createProjectDirectory(name: name, in: parent)
        do {
            // 進行は、映像を写すところが大半。音声があるときは、終わりの 1 割を音声にあてる
            let videoShare = material.audio == nil ? 1.0 : 0.9
            let screenURL = directory.appendingPathComponent(screenFile)
            try await writeScreen(material, to: screenURL) { progress(min(max($0, 0), 1) * videoShare) }

            var micOffset: Double?
            if let audio = material.audio {
                let micURL = directory.appendingPathComponent(audioFile)
                micOffset = try await writeAudio(audio, videoRange: material.range, file: file, to: micURL) {
                    progress(videoShare + min(max($0, 0), 1) * (1 - videoShare))
                }
            }

            // 写した映像を読み直して、大きさと長さを決める（読めないものを作っていたら、ここで分かる）
            let written = AVURLAsset(url: screenURL)
            guard let track = try await written.loadTracks(withMediaType: .video).first else {
                throw VideoImportError.noVideo(file)
            }
            let (size, range, rate) = try await track.load(.naturalSize, .timeRange, .nominalFrameRate)
            let width = Int(abs(size.width).rounded()), height = Int(abs(size.height).rounded())
            let duration = range.duration.seconds
            guard width >= 1, height >= 1, duration.isFinite, duration > 0 else {
                throw VideoImportError.empty(file)
            }
            try Task.checkCancellation()

            var manifest = ProjectManifest()
            manifest.name = name
            manifest.createdAt = Date()
            manifest.media.screenFile = screenFile
            manifest.media.width = width
            manifest.media.height = height
            manifest.media.duration = duration
            manifest.media.fps = frameRate(for: rate)
            manifest.media.hasSystemAudio = false
            manifest.media.sourceTitle = file
            manifest.media.imported = true
            if let micOffset {
                manifest.media.micFile = audioFile
                manifest.media.micOffset = micOffset
            }
            manifest.camera.enabled = false
            manifest.export.fps = manifest.media.fps
            try ProjectStore.saveManifest(manifest, to: directory)
            progress(1)
            return directory
        } catch {
            try? FileManager.default.removeItem(at: directory)
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw error
        }
    }

    /// プロジェクトの名前。動画のファイル名（拡張子を除く）を使う
    static func projectName(for source: URL) -> String {
        let base = source.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        // 先頭が「.」の名前は、Finder で見えないフォルダになる。長すぎる名前は、フォルダを作れない
        guard !base.isEmpty, !base.hasPrefix("."), Project.isSafeFileName(base) else { return ProjectStore.defaultName() }
        return String(base.prefix(80))
    }

    /// 書き出しとプレビューに使うフレームレート（24・30・60 のどれか）。
    /// 画面を録画した動画は、動きの無いあいだコマを省いていて、平均のコマ数が小さく出ることがある。
    /// 小さい値や読めない値は 30 にする
    static func frameRate(for nominal: Float) -> Int {
        guard nominal.isFinite else { return 30 }
        if nominal >= 45 { return 60 }
        if nominal >= 23, nominal < 24.5 { return 24 }
        return 30
    }

    // MARK: - 調べる

    /// 読み込む動画の、使うトラックと性質
    private struct Material {
        var video: AVAssetTrack
        var audio: AVAssetTrack?
        var range: CMTimeRange
        var transform: CGAffineTransform
        var naturalSize: CGSize
        var nominalFrameRate: Float
    }

    private static func inspect(_ asset: AVURLAsset, file: String) async throws -> Material {
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoImportError.noVideo(file)
        }
        if try await asset.load(.hasProtectedContent) { throw VideoImportError.protected(file) }
        guard try await video.load(.isDecodable) else { throw VideoImportError.undecodable(file) }
        let (range, transform, size, rate) = try await video.load(.timeRange, .preferredTransform, .naturalSize, .nominalFrameRate)
        guard range.start.isNumeric, range.duration.isNumeric, range.duration.seconds > 0,
              size.width.isFinite, size.height.isFinite, abs(size.width) >= 1, abs(size.height) >= 1 else {
            throw VideoImportError.empty(file)
        }
        // 音声トラックが複数あるときは、先頭のもの（再生アプリが既定で鳴らすもの）を使う
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        return Material(video: video, audio: audio, range: range, transform: transform, naturalSize: size, nominalFrameRate: rate)
    }

    // MARK: - 写す

    /// 映像だけを screen.mov に写す
    private static func writeScreen(_ material: Material, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "Katsuben", code: 21, userInfo: [NSLocalizedDescriptionKey: L("トラックを作成できませんでした。", "Could not create a track.")])
        }
        try track.insertTimeRange(material.range, of: material.video, at: .zero)

        let session: AVAssetExportSession?
        if material.transform.isIdentity {
            // 向きの指定が無い映像は、作り直さずにそのまま写す（画質は変わらない）
            session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        } else {
            // 回転の指定がある映像（スマートフォンで撮ったものなど）。
            // 編集と書き出しは、映像を記録されたままの向きで読む。正しい向きに直した映像を作っておく
            let transform = material.transform
            let bounds = CGRect(origin: .zero, size: material.naturalSize).applying(transform)
            func even(_ v: CGFloat) -> CGFloat { max(2, (abs(v) / 2).rounded(.down) * 2) }
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)), at: .zero)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: material.range.duration)
            instruction.layerInstructions = [layer]
            let video = AVMutableVideoComposition()
            video.renderSize = CGSize(width: even(bounds.width), height: even(bounds.height))
            video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(frameRate(for: material.nominalFrameRate)))
            video.instructions = [instruction]
            session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
            session?.videoComposition = video
        }
        guard let session else {
            throw NSError(domain: "Katsuben", code: 50, userInfo: [NSLocalizedDescriptionKey: L("動画の読み込みを準備できませんでした。", "Could not prepare the import.")])
        }
        try await run(session, to: url, as: .mov, progress: progress)
    }

    /// 動画の音声を mic.m4a に写す。映像と重なる所だけを写し、その先頭の、映像の先頭からのずれ（秒）を返す。
    /// 重なる所が無ければ、何も作らずに nil を返す
    private static func writeAudio(
        _ audio: AVAssetTrack, videoRange: CMTimeRange, file: String, to url: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Double? {
        let range = try await audio.load(.timeRange)
        guard range.start.isNumeric, range.duration.isNumeric else { return nil }
        let start = max(range.start, videoRange.start)
        let end = min(range.end, videoRange.end)
        guard end > start else { return nil }
        let offset = max(0, CMTimeSubtract(start, videoRange.start).seconds)

        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "Katsuben", code: 21, userInfo: [NSLocalizedDescriptionKey: L("トラックを作成できませんでした。", "Could not create a track.")])
        }
        try track.insertTimeRange(CMTimeRange(start: start, end: end), of: audio, at: .zero)

        // AAC は、作り直さずにそのまま写す。そのほかの形式（PCM など）と、そのまま写せなかったときは、AAC に変換する
        let formats = try await audio.load(.formatDescriptions)
        let isAAC = !formats.isEmpty && formats.allSatisfy { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC }
        if isAAC, let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) {
            do {
                try await run(session, to: url, as: .m4a, progress: progress)
                return offset
            } catch {
                if Task.isCancelled { throw CancellationError() }
                try? FileManager.default.removeItem(at: url)
            }
        }
        do {
            guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
                throw NSError(domain: "Katsuben", code: 51, userInfo: [NSLocalizedDescriptionKey: L("この形式の音声は変換できません。", "This audio format cannot be converted.")])
            }
            try await run(session, to: url, as: .m4a, progress: progress)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw VideoImportError.audioFailed(file, error.localizedDescription)
        }
        return offset
    }

    /// 書き出しを最後まで進める。呼び出したタスクが取り消されると、書き出しも止まる
    private static func run(_ session: AVAssetExportSession, to url: URL, as type: AVFileType, progress: @escaping @Sendable (Double) -> Void) async throws {
        let monitor = Task {
            for await state in session.states(updateInterval: 0.2) {
                if case .exporting(let exporting) = state { progress(exporting.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }
        try await session.export(to: url, as: type)
        try Task.checkCancellation()
    }
}

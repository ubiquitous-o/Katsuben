import AVFoundation
import CoreMedia

/// プレビュー・書き出しの両方で使う合成一式
public struct BuiltComposition: @unchecked Sendable {
    public let asset: AVMutableComposition
    public let videoComposition: AVMutableVideoComposition
    public let audioMix: AVMutableAudioMix
    public let duration: CMTime
    public let hasAudio: Bool
}

public enum CompositionBuilder {
    private static let timescale: CMTimeScale = 600

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: max(0, seconds), preferredTimescale: 60_000)
    }

    /// トラックの末尾（trackEnd）より後ろの時刻 at に素材を置く。
    /// トラックは途中を空けて挿入できないので、末尾に入れてから手前に空白を差し込んで押し下げる
    private static func place(_ source: AVAssetTrack, range: CMTimeRange, on track: AVMutableCompositionTrack, at: CMTime, trackEnd: CMTime) throws {
        try track.insertTimeRange(range, of: source, at: trackEnd)
        let gap = CMTimeSubtract(at, trackEnd)
        if gap > .zero {
            track.insertEmptyTimeRange(CMTimeRange(start: trackEnd, duration: gap))
        }
    }

    /// 素材ファイルを時間軸にならべる。時刻の基準は画面映像の先頭。
    /// applyEdits が true なら、トリム・カット・早送りを実際に反映した時間軸にする（書き出し用）。
    /// false なら元の録画の時間のまま（編集画面用。カットした場所も見られる）
    public static func build(project: Project, box: RenderStateBox, canvas: CGSize, fps: Int, applyEdits: Bool = false) async throws -> BuiltComposition {
        let manifest = project.manifest
        let composition = AVMutableComposition()

        // 画面
        let screenAsset = AVURLAsset(url: project.screenURL)
        guard let screenVideo = try await screenAsset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "Katsuben", code: 20, userInfo: [NSLocalizedDescriptionKey: L("画面収録の映像が見つかりません。", "The screen recording was not found.")])
        }
        let screenRange = try await screenVideo.load(.timeRange)
        let duration = screenRange.duration
        guard let screenTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "Katsuben", code: 21, userInfo: [NSLocalizedDescriptionKey: L("トラックを作成できませんでした。", "Could not create a track.")])
        }
        try screenTrack.insertTimeRange(screenRange, of: screenVideo, at: .zero)

        var volumes: [(track: AVMutableCompositionTrack, volume: Double)] = []
        func addVolume(_ track: AVMutableCompositionTrack, _ volume: Double) {
            volumes.append((track, volume))
        }

        // システム音声（画面ファイルに入っている）
        if let systemAudio = try await screenAsset.loadTracks(withMediaType: .audio).first,
           let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let range = try await systemAudio.load(.timeRange)
            let clipped = CMTimeRange(start: range.start, duration: min(range.duration, duration))
            try? track.insertTimeRange(clipped, of: systemAudio, at: .zero)
            addVolume(track, manifest.audio.systemVolume)
        }

        // 画面の先頭からのずれを考慮して挿入する
        func insert(_ source: AVAssetTrack, into track: AVMutableCompositionTrack, offset: Double) async throws {
            let range = try await source.load(.timeRange)
            var sourceStart = range.start
            var at = CMTime.zero
            if offset >= 0 { at = time(offset) } else { sourceStart = CMTimeAdd(sourceStart, time(-offset)) }
            let available = CMTimeSubtract(range.end, sourceStart)
            let room = CMTimeSubtract(duration, at)
            let length = min(available, room)
            guard length > .zero else { return }
            try place(source, range: CMTimeRange(start: sourceStart, duration: length), on: track, at: at, trackEnd: .zero)
        }

        let useCharacterVoice = manifest.voice.mode == .character && !manifest.voice.clips.isEmpty

        // トラックは親のアセットを保持しない。挿入が終わるまでここで生かしておく
        var openAssets: [AVURLAsset] = []
        func open(_ url: URL) -> AVURLAsset {
            let asset = AVURLAsset(url: url)
            openAssets.append(asset)
            return asset
        }

        // マイク
        if !useCharacterVoice, let micURL = project.micURL, FileManager.default.fileExists(atPath: micURL.path),
           let mic = try await open(micURL).loadTracks(withMediaType: .audio).first,
           let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try await insert(mic, into: track, offset: manifest.media.micOffset)
            addVolume(track, manifest.audio.micVolume)
        }

        // キャラクター音声。字幕ごとのクリップを字幕の開始位置に置く。
        // 前のクリップが長くて重なるときのため、2 本のトラックに交互に入れる
        if useCharacterVoice {
            var lanes: [(track: AVMutableCompositionTrack, end: CMTime)] = []
            let captions = Dictionary(uniqueKeysWithValues: manifest.captions.segments.map { ($0.id, $0) })
            let clips = manifest.voice.clips
                .compactMap { clip in captions[clip.captionID].map { (clip, $0.start) } }
                .sorted { $0.1 < $1.1 }
            for (clip, start) in clips {
                let url = project.voiceDirectory.appendingPathComponent(clip.file)
                guard FileManager.default.fileExists(atPath: url.path),
                      let source = try await open(url).loadTracks(withMediaType: .audio).first else { continue }
                let range = try await source.load(.timeRange)
                let at = time(start)
                let length = min(range.duration, CMTimeSubtract(duration, at))
                guard length > .zero else { continue }
                var lane = lanes.firstIndex { $0.end <= at }
                if lane == nil, lanes.count < 3,
                   let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    lanes.append((track, .zero))
                    addVolume(track, manifest.voice.volume)
                    lane = lanes.count - 1
                }
                guard let lane else { continue }
                do {
                    try place(source, range: CMTimeRange(start: range.start, duration: length), on: lanes[lane].track, at: at, trackEnd: lanes[lane].end)
                    lanes[lane].end = CMTimeAdd(at, length)
                } catch {
                    continue
                }
            }
        }

        // カメラ
        var cameraTrackID: CMPersistentTrackID?
        if let cameraURL = project.cameraURL, FileManager.default.fileExists(atPath: cameraURL.path),
           let camera = try await open(cameraURL).loadTracks(withMediaType: .video).first,
           let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try await insert(camera, into: track, offset: manifest.media.cameraOffset)
            cameraTrackID = track.trackID
        }

        // トリム・カット・早送りを時間軸に反映する。後ろから順に削る・縮めるので、手前の時刻はずれない
        var outputDuration = duration
        var muted: [(start: Double, end: Double)] = []
        if applyEdits {
            let map = manifest.timeMap
            var cursor = max(duration.seconds, composition.duration.seconds)
            for piece in map.pieces.reversed() {
                if cursor - piece.sourceEnd > 1e-4 {
                    composition.removeTimeRange(CMTimeRange(start: time(piece.sourceEnd), end: time(cursor)))
                }
                if piece.rate != 1 {
                    composition.scaleTimeRange(
                        CMTimeRange(start: time(piece.sourceStart), end: time(piece.sourceEnd)),
                        toDuration: time((piece.sourceEnd - piece.sourceStart) / piece.rate)
                    )
                }
                cursor = piece.sourceStart
            }
            if cursor > 1e-4 {
                composition.removeTimeRange(CMTimeRange(start: .zero, end: time(cursor)))
            }
            outputDuration = composition.duration
            // 早送りの間は音を消す。隣り合う区間は 1 つにまとめる
            for piece in map.pieces where piece.rate != 1 {
                if let last = muted.last, piece.outputStart - last.end < 0.001 {
                    muted[muted.count - 1].end = piece.outputEnd
                } else {
                    muted.append((piece.outputStart, piece.outputEnd))
                }
            }
        }

        let mixParameters = volumes.map { entry in
            let p = AVMutableAudioMixInputParameters(track: entry.track)
            let volume = Float(max(0, entry.volume))
            if (muted.first?.start ?? 1) > 0.001 { p.setVolume(volume, at: .zero) }
            for range in muted {
                p.setVolume(0, at: time(range.start))
                p.setVolume(volume, at: time(range.end))
            }
            return p
        }

        let instruction = KatsubenInstruction(
            timeRange: CMTimeRange(start: .zero, duration: outputDuration),
            screenTrackID: screenTrack.trackID, cameraTrackID: cameraTrackID, box: box, usesOutputTime: applyEdits
        )
        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = KatsubenCompositor.self
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        video.renderSize = canvas
        video.instructions = [instruction]
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

        let mix = AVMutableAudioMix()
        mix.inputParameters = mixParameters
        withExtendedLifetime(openAssets) {}

        return BuiltComposition(asset: composition, videoComposition: video, audioMix: mix, duration: outputDuration, hasAudio: !mixParameters.isEmpty)
    }
}

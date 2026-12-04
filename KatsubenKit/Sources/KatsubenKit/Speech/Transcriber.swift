@preconcurrency import AVFoundation
import Foundation
import WhisperKit

public struct TranscribeModel: Identifiable, Hashable, Sendable {
    public var id: String
    var ja: String
    var en: String

    public var label: String { L(ja, en) }

    public static let all: [TranscribeModel] = [
        TranscribeModel(id: "base", ja: "軽量（base・約 150 MB）", en: "Light (base, about 150 MB)"),
        TranscribeModel(id: "small", ja: "標準（small・約 500 MB）", en: "Standard (small, about 500 MB)"),
        TranscribeModel(id: "large-v3-v20240930_626MB", ja: "高精度（large-v3 圧縮版・約 630 MB）", en: "High Accuracy (large-v3 compressed, about 630 MB)"),
        TranscribeModel(id: "large-v3-v20240930_turbo", ja: "最高精度（large-v3 turbo・約 1.6 GB）", en: "Best Accuracy (large-v3 turbo, about 1.6 GB)"),
    ]
}

public enum TranscribePhase: Sendable {
    case preparingAudio
    case downloadingModel(Double)
    case loadingModel
    case transcribing(Double)

    public var label: String {
        switch self {
        case .preparingAudio: L("音声を準備中…", "Preparing audio…")
        case .downloadingModel(let p): L("モデルをダウンロード中… \(Int(p * 100))%", "Downloading model… \(Int(p * 100))%")
        case .loadingModel: L("モデルを読み込み中…（初回は数分かかります）", "Loading model… (the first run takes a few minutes)")
        case .transcribing(let p): L("文字起こし中… \(Int(p * 100))%", "Transcribing… \(Int(p * 100))%")
        }
    }
}

public enum ModelStorage {
    /// モデルの保存先（~/Library/Application Support/Katsuben/models）
    public static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("Katsuben/models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

public enum AudioLoader {
    /// 音声（または動画の音声トラック）をモノラルの Float 配列で読む
    public static func loadMono(url: URL, sampleRate: Double) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw NSError(domain: "Katsuben", code: 40, userInfo: [NSLocalizedDescriptionKey: L("音声トラックがありません。", "No audio track was found.")])
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "Katsuben", code: 41, userInfo: [NSLocalizedDescriptionKey: L("音声を読み込めませんでした。", "Could not read the audio.")])
        }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 0 else { continue }
            let count = length / MemoryLayout<Float>.size
            let offset = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            samples.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: raw.baseAddress!.advanced(by: offset * MemoryLayout<Float>.size))
            }
        }
        if reader.status == .failed, let error = reader.error { throw error }
        return samples
    }
}

/// Whisper（端末内）で字幕を作る
public enum Transcriber {
    /// audioURL の音声を文字起こしする。timeOffset は結果の時刻に足す秒数（画面映像とのずれ）
    public static func transcribe(
        audioURL: URL, model: String, language: String, timeOffset: Double,
        progress: @escaping @Sendable (TranscribePhase) -> Void
    ) async throws -> [CaptionSegment] {
        progress(.preparingAudio)
        let samples = try await AudioLoader.loadMono(url: audioURL, sampleRate: 16_000)
        guard samples.count > 1600 else { return [] }

        progress(.downloadingModel(0))
        let folder = try await WhisperKit.download(variant: model, downloadBase: ModelStorage.directory) { p in
            progress(.downloadingModel(p.fractionCompleted))
        }
        try Task.checkCancellation()

        progress(.loadingModel)
        let kit = try await WhisperKit(WhisperKitConfig(
            modelFolder: folder.path, verbose: false, logLevel: .error, prewarm: false, load: true, download: false
        ))
        try Task.checkCancellation()

        progress(.transcribing(0))
        let auto = language.isEmpty || language == "auto"
        let options = DecodingOptions(
            task: .transcribe,
            language: auto ? nil : language,
            detectLanguage: auto,
            skipSpecialTokens: true,
            wordTimestamps: true,
            chunkingStrategy: .vad
        )
        let fraction = kit.progress
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options) { _ in
            progress(.transcribing(min(1, max(0, fraction.fractionCompleted))))
            return Task.isCancelled ? false : nil
        }
        try Task.checkCancellation()

        let detected = results.first?.language ?? language
        let cjk = ["ja", "zh", "ko", "japanese", "chinese", "korean"].contains(detected.lowercased())
        let segments = results.flatMap(\.segments).sorted { $0.start < $1.start }
        return buildCaptions(from: segments, maxCharacters: cjk ? 26 : 60, timeOffset: timeOffset)
    }

    /// Whisper の区間を、読みやすい長さの字幕に切り直す
    static func buildCaptions(from segments: [TranscriptionSegment], maxCharacters: Int, timeOffset: Double) -> [CaptionSegment] {
        var out: [CaptionSegment] = []
        func emit(_ text: String, _ start: Double, _ end: Double) {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, end > start else { return }
            let s = max(0, start + timeOffset)
            let e = max(s + 0.2, end + timeOffset)
            out.append(CaptionSegment(start: s, end: e, text: cleaned))
        }

        let enders: Set<Character> = ["。", "！", "？", "!", "?", "."]
        for segment in segments {
            guard let words = segment.words, !words.isEmpty else {
                emit(segment.text, Double(segment.start), Double(segment.end))
                continue
            }
            var text = ""
            var start = Double(words[0].start)
            var end = start
            for (i, word) in words.enumerated() {
                if text.isEmpty { start = Double(word.start) }
                text += word.word
                end = Double(word.end)
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                let endsSentence = trimmed.last.map { enders.contains($0) } ?? false
                let nextGap = i + 1 < words.count ? Double(words[i + 1].start) - end : 0
                if endsSentence || trimmed.count >= maxCharacters || nextGap > 0.7 {
                    emit(text, start, end)
                    text = ""
                }
            }
            emit(text, start, end)
        }

        // 字幕どうしが重ならないようにする
        for i in out.indices.dropLast() where out[i].end > out[i + 1].start {
            out[i].end = max(out[i].start + 0.1, out[i + 1].start)
        }
        return out
    }

    /// SRT 形式の文字列
    public static func srt(_ captions: [CaptionSegment]) -> String {
        func stamp(_ t: Double) -> String {
            let ms = Int((max(0, t) * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        return captions.sorted { $0.start < $1.start }.enumerated().map { i, c in
            "\(i + 1)\n\(stamp(c.start)) --> \(stamp(c.end))\n\(c.text)\n"
        }.joined(separator: "\n")
    }
}

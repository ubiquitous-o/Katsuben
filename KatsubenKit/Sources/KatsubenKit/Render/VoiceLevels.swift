import Accelerate
import AVFoundation

/// 声の大きさの記録。アバターの口を動かすのに使う。
/// 時刻の基準は画面映像の先頭（素材時刻）。1/60 秒ごとに、その間の実効値（0...1）を持つ
public struct VoiceLevels: Equatable, Sendable {
    /// 1 秒あたりの個数
    public static let rate = 60.0

    public let values: [Float]
    /// 静かなあいだの大きさ（dB）
    public let floor: Double
    /// 声が出ているあいだの、大きいほうの大きさ（dB）
    public let peak: Double

    public init(values: [Float]) {
        self.values = values
        let sorted = values.map(Self.decibels).sorted()
        func pick(_ fraction: Double) -> Double {
            guard !sorted.isEmpty else { return Self.silence }
            return sorted[Int((Double(sorted.count - 1) * fraction).rounded())]
        }
        floor = pick(0.2)
        // 最大値そのものは、物音ひとつで決まってしまう。上から少しだけ捨てた位置を使う
        peak = pick(0.995)
    }

    /// 無音として扱う大きさ（dB）
    public static let silence = -100.0

    public static func decibels(_ value: Float) -> Double {
        value > 0.000_01 ? 20 * log10(Double(value)) : silence
    }
}

public extension VoiceLevels {
    /// どの声を調べるかを表す文字列。これが変わったら調べ直す。声が無ければ nil
    static func key(for manifest: ProjectManifest) -> String? {
        if manifest.usesCharacterVoice {
            let starts = Dictionary(manifest.captions.segments.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
            let parts = manifest.voice.clips.compactMap { clip in
                starts[clip.captionID].map { "\(clip.file)@\($0):\(clip.signature):\(clip.text)" }
            }
            return "voice|" + parts.joined(separator: "|")
        }
        if let mic = manifest.media.micFile { return "mic|\(mic)|\(manifest.media.micOffset)" }
        return nil
    }

    /// 動画で鳴る声（収録したマイクの声、またはキャラクター音声）の大きさを調べる。声が無ければ nil
    static func load(project: Project) async -> VoiceLevels? {
        let manifest = project.manifest
        let total = Int((manifest.media.duration * rate).rounded(.up))
        guard total > 0 else { return nil }
        var values = [Float](repeating: 0, count: total)
        func place(_ part: [Float], at seconds: Double) {
            let shift = Int((seconds * rate).rounded())
            for (i, value) in part.enumerated() where i + shift >= 0 && i + shift < total {
                values[i + shift] = max(values[i + shift], value)
            }
        }

        if manifest.usesCharacterVoice {
            // 字幕ごとの声を、字幕の開始位置に置く（合成と同じ）
            let starts = Dictionary(manifest.captions.segments.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
            for clip in manifest.voice.clips {
                if Task.isCancelled { return nil }
                guard let start = starts[clip.captionID], Project.isContained(clip.file, in: project.voiceDirectory) else { continue }
                let url = project.voiceDirectory.appendingPathComponent(clip.file)
                guard FileManager.default.fileExists(atPath: url.path), let part = try? await measure(url: url) else { continue }
                place(part, at: start)
            }
        } else if let mic = project.micURL, FileManager.default.fileExists(atPath: mic.path) {
            guard let part = try? await measure(url: mic) else { return nil }
            place(part, at: manifest.media.micOffset)
        } else {
            return nil
        }
        return Task.isCancelled ? nil : VoiceLevels(values: values)
    }

    private static let sampleRate = 24_000

    /// 音声ファイルを先頭から読み、1/60 秒ごとの実効値を返す
    static func measure(url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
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
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "Katsuben", code: 40, userInfo: [NSLocalizedDescriptionKey: L("音声を読み込めませんでした。", "Could not read the audio.")])
        }

        let window = sampleRate / Int(rate)
        var values: [Float] = []
        var sum: Float = 0
        var filled = 0
        var scratch: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            if scratch.count < count { scratch = [Float](repeating: 0, count: count) }
            let status = scratch.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: raw.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            scratch.withUnsafeBufferPointer { samples in
                var i = 0
                while i < count {
                    let n = min(window - filled, count - i)
                    var part: Float = 0
                    vDSP_svesq(samples.baseAddress! + i, 1, &part, vDSP_Length(n))
                    sum += part
                    filled += n
                    i += n
                    if filled == window {
                        values.append((sum / Float(window)).squareRoot())
                        sum = 0
                        filled = 0
                    }
                }
            }
        }
        if reader.status == .failed {
            throw reader.error ?? NSError(domain: "Katsuben", code: 41, userInfo: [NSLocalizedDescriptionKey: L("音声の読み込み中にエラーが発生しました。", "An error occurred while reading the audio.")])
        }
        if filled > window / 2 { values.append((sum / Float(filled)).squareRoot()) }
        return values
    }
}

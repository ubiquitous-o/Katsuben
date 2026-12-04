import Accelerate
import AVFoundation

/// 声の大きさの記録。アバターの口を動かすのに使う。
/// 時刻の基準は画面映像の先頭（素材時刻）。1/60 秒ごとに、その間の実効値（0...1）を持つ
public struct VoiceLevels: Equatable, Sendable {
    /// 1 秒あたりの個数
    public static let rate = 60.0
    /// 扱う長さの上限（秒）。これより長い値は、保存ファイルが壊れているとみなす
    static let longest = 24.0 * 3600

    public let values: [Float]
    /// 声の高さ（Hz）。values と同じ刻み。声の高さが決まらない所（無音、息、物音）は 0。調べていなければ空
    public let pitch: [Float]
    /// 静かなあいだの大きさ（dB）
    public let floor: Double
    /// 声が出ているあいだの、大きいほうの大きさ（dB）
    public let peak: Double

    public init(values: [Float], pitch: [Float] = []) {
        self.values = values
        self.pitch = pitch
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
        // 長さや位置は保存ファイルから来る。壊れた値（無限大や極端に大きい数）で落ちないようにする
        let duration = manifest.media.duration
        guard duration.isFinite, duration > 0 else { return nil }
        let total = Int((min(duration, longest) * rate).rounded(.up))
        guard total > 0 else { return nil }
        var values = [Float](repeating: 0, count: total)
        var pitch = [Float](repeating: 0, count: total)
        func place(_ part: Measured, at seconds: Double) {
            guard seconds.isFinite, abs(seconds) <= longest else { return }
            let shift = Int((seconds * rate).rounded())
            for (i, value) in part.levels.enumerated() where i + shift >= 0 && i + shift < total {
                // 重なった所は、大きいほうの声を使う
                if value >= values[i + shift] {
                    values[i + shift] = value
                    pitch[i + shift] = i < part.pitch.count ? part.pitch[i] : 0
                }
            }
        }

        if manifest.usesCharacterVoice {
            // 字幕ごとの声を、字幕の開始位置に置く（合成と同じ）
            let starts = Dictionary(manifest.captions.segments.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
            for clip in manifest.voice.clips {
                if Task.isCancelled { return nil }
                guard let start = starts[clip.captionID], Project.isContained(clip.file, in: project.voiceDirectory) else { continue }
                let url = project.voiceDirectory.appendingPathComponent(clip.file)
                guard FileManager.default.fileExists(atPath: url.path), let part = try? await measureVoice(url: url) else { continue }
                place(part, at: start)
            }
        } else if let mic = project.micURL, FileManager.default.fileExists(atPath: mic.path) {
            guard let part = try? await measureVoice(url: mic) else { return nil }
            place(part, at: manifest.media.micOffset)
        } else {
            return nil
        }
        return Task.isCancelled ? nil : VoiceLevels(values: values, pitch: pitch)
    }

    private static let sampleRate = 24_000

    /// 音声ファイル 1 つを調べた結果。大きさと高さ（どちらも 1/60 秒ごと）
    struct Measured {
        var levels: [Float] = []
        var pitch: [Float] = []
    }

    /// 音声ファイルを先頭から読み、1/60 秒ごとの実効値を返す
    static func measure(url: URL) async throws -> [Float] {
        try await measureVoice(url: url).levels
    }

    /// 音声ファイルを先頭から読み、1/60 秒ごとの実効値と声の高さを返す
    static func measureVoice(url: URL) async throws -> Measured {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return Measured() }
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
        guard reader.canAdd(output) else { return Measured() }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "Katsuben", code: 40, userInfo: [NSLocalizedDescriptionKey: L("音声を読み込めませんでした。", "Could not read the audio.")])
        }

        let window = sampleRate / Int(rate)
        var values: [Float] = []
        var pitches: [Float] = []
        var sum: Float = 0
        var filled = 0
        var scratch: [Float] = []
        // 声の高さは、直前の約 43 ミリ秒の波形から調べる
        var recent = [Float](repeating: 0, count: PitchFinder.span)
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
                    recent.removeFirst(n)
                    recent.append(contentsOf: UnsafeBufferPointer(start: samples.baseAddress! + i, count: n))
                    filled += n
                    i += n
                    if filled == window {
                        let level = (sum / Float(window)).squareRoot()
                        values.append(level)
                        pitches.append(level > 0.002 ? PitchFinder.pitch(of: recent, sampleRate: sampleRate) : 0)
                        sum = 0
                        filled = 0
                    }
                }
            }
        }
        if reader.status == .failed {
            throw reader.error ?? NSError(domain: "Katsuben", code: 41, userInfo: [NSLocalizedDescriptionKey: L("音声の読み込み中にエラーが発生しました。", "An error occurred while reading the audio.")])
        }
        if filled > window / 2 {
            values.append((sum / Float(filled)).squareRoot())
            pitches.append(0)
        }
        return Measured(levels: values, pitch: pitches)
    }
}

/// 短い波形から、声の高さ（基本周波数）を調べる。
/// 波形を少しずらして自分と比べ、いちばんよく重なるずれ幅を周期とみなす（自己相関）
enum PitchFinder {
    /// 調べる波形の長さ（サンプル数）。低い声（75 Hz）の 3 周期ぶんより少し長い
    static let span = 1026
    /// 人の声として扱う高さの範囲（Hz）
    static let lowest = 75.0
    static let highest = 420.0

    /// 声の高さ（Hz）。はっきりした周期が無ければ 0
    static func pitch(of samples: [Float], sampleRate: Int) -> Float {
        // 3 つずつ平均して、粗くする（計算を軽くし、高い雑音を落とす）
        let step = 3
        let count = samples.count / step
        guard count > 64 else { return 0 }
        var x = [Float](repeating: 0, count: count)
        var mean: Float = 0
        for i in 0..<count {
            let v = (samples[i * step] + samples[i * step + 1] + samples[i * step + 2]) / 3
            x[i] = v
            mean += v
        }
        mean /= Float(count)
        for i in 0..<count { x[i] -= mean }
        let rate = Double(sampleRate) / Double(step)
        let minLag = max(Int(rate / highest), 2)
        let maxLag = min(Int(rate / lowest), count / 2)
        guard maxLag > minLag else { return 0 }

        var scores = [Float](repeating: 0, count: maxLag + 2)
        var best: Float = 0
        x.withUnsafeBufferPointer { p in
            let base = p.baseAddress!
            for lag in (minLag - 1)...(maxLag + 1) {
                let n = vDSP_Length(count - lag)
                var cross: Float = 0, a: Float = 0, b: Float = 0
                vDSP_dotpr(base, 1, base + lag, 1, &cross, n)
                vDSP_svesq(base, 1, &a, n)
                vDSP_svesq(base + lag, 1, &b, n)
                let scale = (a * b).squareRoot()
                let score = scale > 0 ? cross / scale : 0
                scores[lag] = score
                if lag >= minLag, lag <= maxLag { best = max(best, score) }
            }
        }
        // 周期のはっきりしない音（息、物音、子音）は、声の高さなしとする
        guard best > 0.6 else { return 0 }
        // 2 倍・3 倍の周期でも同じくらい重なる。いちばん短い周期（山になっている所）を選ぶ
        for lag in minLag...maxLag where scores[lag] >= best * 0.92 && scores[lag] >= scores[lag - 1] && scores[lag] >= scores[lag + 1] {
            // 山の頂上を、前後の値から細かく決める
            let (l, c, r) = (scores[lag - 1], scores[lag], scores[lag + 1])
            let curve = l - 2 * c + r
            let shift = curve < 0 ? 0.5 * (l - r) / curve : 0
            return Float(rate / (Double(lag) + Double(min(max(shift, -0.5), 0.5))))
        }
        return 0
    }
}

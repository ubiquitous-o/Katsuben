import AVFoundation
import Foundation
import TTSKit

public struct VoiceOption: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
}

public enum VoiceSynthError: LocalizedError {
    case voicevoxUnreachable(String)
    case voicevoxFailed(Int)
    case voicevoxSpeakerMissing
    case modelDownloadFailed(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case .modelDownloadFailed(let reason): "AI 音声モデルをダウンロードできなかった。通信を確かめて、もう一度試して（\(reason)）"
        case .voicevoxSpeakerMissing: "選んでいるキャラクターが VOICEVOX に見つからない。一覧を取得して選び直して"
        case .voicevoxUnreachable(let url): "VOICEVOX に接続できない（\(url)）。VOICEVOX アプリを起動してから試して"
        case .voicevoxFailed(let code): "VOICEVOX がエラーを返した（HTTP \(code)）"
        case .empty: "音声を作れなかった"
        }
    }
}

/// 字幕テキストをキャラクターの声で読み上げ、音声ファイルにする
public actor VoiceSynth {
    public static let shared = VoiceSynth()

    private var qwen: TTSKit?

    // MARK: 話者の一覧

    /// VOICEVOX エンジンから話者とスタイルの一覧を取る
    public static func voicevoxSpeakers(baseURL: String) async throws -> [VoiceOption] {
        guard let url = URL(string: baseURL)?.appendingPathComponent("speakers") else {
            throw VoiceSynthError.voicevoxUnreachable(baseURL)
        }
        struct Speaker: Decodable {
            struct Style: Decodable {
                var name: String
                var id: Int
            }
            var name: String
            var styles: [Style]
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(for: request)
        } catch {
            throw VoiceSynthError.voicevoxUnreachable(baseURL)
        }
        let speakers = try JSONDecoder().decode([Speaker].self, from: data)
        return speakers.flatMap { s in
            s.styles.map { VoiceOption(id: String($0.id), name: "\(s.name)（\($0.name)）") }
        }
    }

    /// 選んでいる声（スタイル ID）のキャラクター名と利用規約の文面を、VOICEVOX エンジンから取る
    public static func voicevoxPolicy(baseURL: String, styleID: Int) async throws -> (character: String, policy: String) {
        guard let base = URL(string: baseURL) else { throw VoiceSynthError.voicevoxUnreachable(baseURL) }
        struct Speaker: Decodable {
            struct Style: Decodable { var id: Int }
            var name: String
            var speaker_uuid: String
            var styles: [Style]
        }
        struct Info: Decodable { var policy: String }

        func get(_ url: URL) async throws -> Data {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else { throw VoiceSynthError.voicevoxFailed(code) }
                return data
            } catch let error as VoiceSynthError {
                throw error
            } catch {
                throw VoiceSynthError.voicevoxUnreachable(baseURL)
            }
        }

        let speakers = try JSONDecoder().decode([Speaker].self, from: try await get(base.appendingPathComponent("speakers")))
        guard let speaker = speakers.first(where: { $0.styles.contains { $0.id == styleID } }) else {
            throw VoiceSynthError.voicevoxSpeakerMissing
        }
        var components = URLComponents(url: base.appendingPathComponent("speaker_info"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "speaker_uuid", value: speaker.speaker_uuid)]
        let info = try JSONDecoder().decode(Info.self, from: try await get(components.url!))
        return (speaker.name, info.policy)
    }

    public static func qwenSpeakers() -> [VoiceOption] {
        let names: [String: String] = [
            "ono-anna": "Ono Anna（日本語・女性）", "ryan": "Ryan", "aiden": "Aiden", "sohee": "Sohee",
            "eric": "Eric", "dylan": "Dylan", "serena": "Serena", "vivian": "Vivian", "uncle-fu": "Uncle Fu",
        ]
        return Qwen3Speaker.allCases.map { VoiceOption(id: $0.rawValue, name: names[$0.rawValue] ?? $0.rawValue) }
            .sorted { ($0.id == "ono-anna" ? 0 : 1) < ($1.id == "ono-anna" ? 0 : 1) }
    }

    // MARK: 合成

    /// text を読み上げて url（.wav）に書き、長さ（秒）を返す
    public func synthesize(text: String, settings: VoiceSettings, to url: URL, status: @escaping @Sendable (String) -> Void) async throws -> Double {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch settings.engine {
        case .voicevox:
            try await voicevox(text: text, settings: settings, to: url)
        case .qwen:
            try await qwen(text: text, settings: settings, to: url, status: status)
        }
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw VoiceSynthError.empty }
        return duration
    }

    private func voicevox(text: String, settings: VoiceSettings, to url: URL) async throws {
        guard let base = URL(string: settings.voicevoxURL),
              var query = URLComponents(url: base.appendingPathComponent("audio_query"), resolvingAgainstBaseURL: false) else {
            throw VoiceSynthError.voicevoxUnreachable(settings.voicevoxURL)
        }
        let speaker = URLQueryItem(name: "speaker", value: String(settings.voicevoxSpeaker))
        query.queryItems = [URLQueryItem(name: "text", value: text), speaker]
        // "+" は空白として解釈されるので明示的にエスケープする
        query.percentEncodedQuery = query.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var queryRequest = URLRequest(url: query.url!)
        queryRequest.httpMethod = "POST"
        let queryData: Data
        do {
            let (data, response) = try await URLSession.shared.data(for: queryRequest)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw VoiceSynthError.voicevoxFailed(code) }
            queryData = data
        } catch let error as VoiceSynthError {
            throw error
        } catch {
            throw VoiceSynthError.voicevoxUnreachable(settings.voicevoxURL)
        }

        // 話速だけ書き換えて合成に渡す
        var body = queryData
        if var json = try JSONSerialization.jsonObject(with: queryData) as? [String: Any] {
            json["speedScale"] = min(2.0, max(0.5, settings.speed))
            json["outputSamplingRate"] = 48_000
            body = try JSONSerialization.data(withJSONObject: json)
        }
        var synthesis = URLComponents(url: base.appendingPathComponent("synthesis"), resolvingAgainstBaseURL: false)!
        synthesis.queryItems = [speaker]
        var request = URLRequest(url: synthesis.url!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 120
        let (wav, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, !wav.isEmpty else { throw VoiceSynthError.voicevoxFailed(code) }
        try wav.write(to: url, options: .atomic)
    }

    private func qwen(text: String, settings: VoiceSettings, to url: URL, status: @escaping @Sendable (String) -> Void) async throws {
        if qwen == nil {
            qwen = try await loadQwen(status: status)
        }
        guard let qwen else { throw VoiceSynthError.empty }
        let speaker = Qwen3Speaker(rawValue: settings.qwenSpeaker) ?? .onoAnna
        let result = try await qwen.generate(text: text, speaker: speaker, language: .japanese)
        guard !result.audio.isEmpty else { throw VoiceSynthError.empty }
        try Self.writeWAV(samples: result.audio, sampleRate: Double(result.sampleRate), to: url)
    }

    /// AI 音声モデルを用意して読み込む。
    ///
    /// TTSKit は、モデルのフォルダがあれば「ダウンロード済み」とみなす。ダウンロードが途中で止まると
    /// （アプリの終了、通信の切断）、欠けたファイルのまま読み込もうとして失敗し、何度やっても直らない。
    /// そこで、一度も最後まで読み込めていないあいだは、先に配布元と照合して欠けたファイルを取り直す。
    private func loadQwen(status: @escaping @Sendable (String) -> Void) async throws -> TTSKit {
        let ready = ModelStorage.directory.appendingPathComponent("qwen3-tts-0.6b.ready")
        var folder: URL?
        if !FileManager.default.fileExists(atPath: ready.path) {
            status("AI 音声モデルをダウンロード中（約 1GB）")
            let config = TTSKitConfig(model: .qwen3TTS_0_6b)
            let hub = HubApiWrapper(downloadBase: ModelStorage.directory)
            do {
                folder = try await hub.snapshot(from: .init(id: config.modelRepo), matching: config.downloadPatterns) { progress in
                    status("AI 音声モデルをダウンロード中 \(Int(progress.fractionCompleted * 100))%")
                }
            } catch {
                throw VoiceSynthError.modelDownloadFailed(error.localizedDescription)
            }
        }
        status("AI 音声モデルを読み込み中（初回は数分かかることがある）")
        do {
            let kit = try await TTSKit(model: .qwen3TTS_0_6b, modelFolder: folder, downloadBase: ModelStorage.directory)
            try? Data().write(to: ready)
            return kit
        } catch {
            // 次回はもう一度、配布元と照合するところからやり直す
            try? FileManager.default.removeItem(at: ready)
            throw error
        }
    }

    static func writeWAV(samples: [Float], sampleRate: Double, to url: URL) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw VoiceSynthError.empty
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            buffer.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
}

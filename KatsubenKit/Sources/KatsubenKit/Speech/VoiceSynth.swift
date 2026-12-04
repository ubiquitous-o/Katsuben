import AppKit
import AVFoundation
import Foundation
import TTSKit

public struct VoiceOption: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
}

public enum VoiceSynthError: LocalizedError {
    case voicevoxUnreachable(String)
    case voicevoxNotLocal(String)
    case voicevoxFailed(Int)
    case voicevoxSpeakerMissing
    case modelDownloadFailed(String)
    case aquestalkMissing
    case aquestalkPresetMissing(String)
    case aquestalkFailed(Int32)
    case aquestalkStopped
    case empty

    public var errorDescription: String? {
        switch self {
        case .modelDownloadFailed(let reason): L("AI 音声モデルをダウンロードできませんでした。ネットワーク接続を確認して、もう一度お試しください。（\(reason)）", "Could not download the AI voice model. Check your network connection and try again. (\(reason))")
        case .voicevoxSpeakerMissing: L("選択中のキャラクターが VOICEVOX に見つかりません。キャラクター一覧を取得して、選択し直してください。", "The selected character was not found in VOICEVOX. Reload the character list and select again.")
        case .voicevoxUnreachable(let url): L("VOICEVOX に接続できません（\(url)）。VOICEVOX アプリを起動してから、もう一度お試しください。", "Could not connect to VOICEVOX (\(url)). Launch the VOICEVOX app and try again.")
        case .voicevoxNotLocal(let host): L("このプロジェクトでは、VOICEVOX の接続先がこの Mac 以外（\(host)）に設定されています。Katsuben はこの Mac 上の VOICEVOX にのみ接続するため、接続を中止しました。", "This project points VOICEVOX to a host other than this Mac (\(host)). Katsuben only connects to VOICEVOX running on this Mac, so the connection was not made.")
        case .voicevoxFailed(let code): L("VOICEVOX がエラーを返しました（HTTP \(code)）。", "VOICEVOX returned an error (HTTP \(code)).")
        case .aquestalkMissing: L("AquesTalkPlayer が見つかりません。AquesTalkPlayer を「アプリケーション」フォルダにインストールしてから、もう一度お試しください。", "AquesTalkPlayer was not found. Install AquesTalkPlayer in the Applications folder and try again.")
        case .aquestalkPresetMissing(let name): L("プリセット「\(name)」が AquesTalkPlayer に見つかりません。AquesTalkPlayer に表示されるプリセット名を入力してください。", "The preset “\(name)” was not found in AquesTalkPlayer. Enter a preset name as shown in AquesTalkPlayer.")
        case .aquestalkFailed(let code):
            switch code {
            case 14, 24, 104, 137: L("AquesTalkPlayer が字幕のテキストを読み上げられませんでした（コード \(code)）。読み上げられる文字が含まれているか確認してください。", "AquesTalkPlayer could not read the caption text (code \(code)). Check that it contains readable characters.")
            case 26: L("AquesTalkPlayer が音声ファイルを書き込めませんでした（コード 26）。", "AquesTalkPlayer could not write the audio file (code 26).")
            case 120, 121, 122, 135, 200, 201, 202, 204: L("字幕のテキストが長すぎるため、AquesTalkPlayer が読み上げられませんでした（コード \(code)）。字幕を分割してください。", "AquesTalkPlayer could not read the caption because the text is too long (code \(code)). Split the caption.")
            default: L("AquesTalkPlayer がエラーを返しました（コード \(code)）。", "AquesTalkPlayer returned an error (code \(code)).")
            }
        case .aquestalkStopped: L("AquesTalkPlayer が応答しないため、音声の生成を中止しました。", "Voice generation was stopped because AquesTalkPlayer did not respond.")
        case .empty: L("音声を生成できませんでした。", "Could not generate audio.")
        }
    }
}

/// 字幕テキストをキャラクターの声で読み上げ、音声ファイルにする
public actor VoiceSynth {
    public static let shared = VoiceSynth()

    private var qwen: TTSKit?

    // MARK: 接続先

    /// VOICEVOX の接続先。この Mac の中（ループバック）だけを許す。
    /// 接続先はプロジェクトのファイルに入っているので、人からもらったプロジェクトが
    /// 字幕の文面を外のサーバーへ送らせることがないようにする
    public static func voicevoxBase(_ string: String) throws -> URL {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else {
            throw VoiceSynthError.voicevoxUnreachable(string)
        }
        guard ["127.0.0.1", "localhost", "::1"].contains(host) else {
            throw VoiceSynthError.voicevoxNotLocal(host)
        }
        return url
    }

    // MARK: 話者の一覧

    /// VOICEVOX エンジンから話者とスタイルの一覧を取る
    public static func voicevoxSpeakers(baseURL: String) async throws -> [VoiceOption] {
        let url = try voicevoxBase(baseURL).appendingPathComponent("speakers")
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
        let base = try voicevoxBase(baseURL)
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
            "ono-anna": L("Ono Anna（日本語・女性）", "Ono Anna (Japanese, Female)"), "ryan": "Ryan", "aiden": "Aiden", "sohee": "Sohee",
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
        case .aquestalk:
            try await aquestalk(text: text, settings: settings, to: url)
        }
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw VoiceSynthError.empty }
        return duration
    }

    private func voicevox(text: String, settings: VoiceSettings, to url: URL) async throws {
        let base = try Self.voicevoxBase(settings.voicevoxURL)
        guard var query = URLComponents(url: base.appendingPathComponent("audio_query"), resolvingAgainstBaseURL: false) else {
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

    // MARK: AquesTalkPlayer

    /// AquesTalkPlayer の実行ファイル。入っていなければ nil。
    /// 場所はプロジェクトのファイルからは決められない（人からもらったプロジェクトが、
    /// ほかのプログラムを起動させることがないようにする）。
    /// KATSUBEN_AQUESTALK_PLAYER（実行ファイルの場所）を入れると、そちらを使う（テスト用）
    public static func aquestalkPlayer() -> URL? {
        if let path = ProcessInfo.processInfo.environment["KATSUBEN_AQUESTALK_PLAYER"], !path.isEmpty {
            return FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        var apps: [URL] = []
        if let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "a-quest.AquesTalkPlayer") { apps.append(found) }
        apps.append(URL(fileURLWithPath: "/Applications/AquesTalkPlayer.app"))
        apps.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/AquesTalkPlayer.app"))
        return apps.map { $0.appendingPathComponent("Contents/MacOS/AquesTalkPlayer") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// AquesTalkPlayer を、画面を出さないコマンド実行で呼ぶ（-F 読み上げるテキストのファイル、-P プリセット名、-W 出力する WAV）。
    /// テキストは引数ではなくファイルで渡す。字幕の文面が、ほかの引数として読まれることがないようにする
    private func aquestalk(text: String, settings: VoiceSettings, to url: URL) async throws {
        guard let player = Self.aquestalkPlayer() else { throw VoiceSynthError.aquestalkMissing }
        let input = FileManager.default.temporaryDirectory.appendingPathComponent("katsuben-aquestalk-\(UUID().uuidString).txt")
        // AquesTalkPlayer が読むテキストファイルは、UTF-8・改行は LF
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: input, options: .atomic)
        // 失敗したときに前の音声ファイルを失わないよう、別の場所に書かせてから置き換える
        let output = input.deletingPathExtension().appendingPathExtension("wav")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: output)
        }

        var arguments = ["-F", input.path]
        if let preset = settings.aquestalkPresetName {
            // プリセット名はプロジェクトのファイルに入っている。人からもらったプロジェクトが、
            // 名前のふりをした別の引数を渡すことがないよう、引数に見えるものと制御文字は受け付けない
            guard !preset.hasPrefix("-"), preset.count <= 64, preset.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control }) else {
                throw VoiceSynthError.aquestalkPresetMissing(preset)
            }
            arguments += ["-P", preset]
        }
        arguments += ["-W", output.path]
        let code = try await Self.run(player, arguments: arguments, timeout: 120)
        switch code {
        case 0: break
        case 29: throw VoiceSynthError.aquestalkPresetMissing(settings.aquestalkPresetName ?? "")
        default: throw VoiceSynthError.aquestalkFailed(code)
        }
        guard FileManager.default.fileExists(atPath: output.path) else { throw VoiceSynthError.empty }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: output, to: url)
    }

    /// プログラムを起動して、終わるまで待ち、終了コードを返す。
    /// 取り消されたときと、timeout 秒たっても終わらないときは、プログラムを止める
    static func run(_ executable: URL, arguments: [String], timeout: Double) async throws -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let box = ProcessBox(process)
        let finished: (status: Int32, signaled: Bool) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { done in
                    continuation.resume(returning: (done.terminationStatus, done.terminationReason == .uncaughtSignal))
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: VoiceSynthError.aquestalkMissing)
                    return
                }
                if Task.isCancelled { box.stop() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { box.stop() }
            }
        } onCancel: {
            box.stop()
        }
        try Task.checkCancellation()
        if finished.signaled { throw VoiceSynthError.aquestalkStopped }
        return finished.status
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
            status(L("AI 音声モデルをダウンロード中…（約 1 GB）", "Downloading AI voice model… (about 1 GB)"))
            let config = TTSKitConfig(model: .qwen3TTS_0_6b)
            let hub = HubApiWrapper(downloadBase: ModelStorage.directory)
            do {
                folder = try await hub.snapshot(from: .init(id: config.modelRepo), matching: config.downloadPatterns) { progress in
                    status(L("AI 音声モデルをダウンロード中… \(Int(progress.fractionCompleted * 100))%", "Downloading AI voice model… \(Int(progress.fractionCompleted * 100))%"))
                }
            } catch {
                throw VoiceSynthError.modelDownloadFailed(error.localizedDescription)
            }
        }
        status(L("AI 音声モデルを読み込み中…（初回は数分かかる場合があります）", "Loading AI voice model… (the first run may take a few minutes)"))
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

/// 起動したプログラムを、ほかのスレッドから止められるようにする
private final class ProcessBox: @unchecked Sendable {
    private let process: Process
    init(_ process: Process) { self.process = process }

    /// 動いていれば止める。起動する前と、終わったあとは何もしない
    func stop() {
        if process.isRunning { process.terminate() }
    }
}

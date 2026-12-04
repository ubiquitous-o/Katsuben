import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// タイムラインの映像トラックで使うツール
enum EditTool {
    /// クリップを選ぶ。ドラッグで範囲を選ぶ
    case select
    /// クリックした位置でクリップを分割する
    case razor
}

/// 編集画面の状態。マニフェストを書き換えると、プレビューと保存に反映される
@MainActor
public final class EditorModel: ObservableObject {
    public let url: URL
    public let events: RecordedEvents

    @Published public var manifest: ProjectManifest {
        didSet { if manifest != oldValue { manifestChanged(from: oldValue) } }
    }
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    @Published var selectedZoomID: UUID?
    @Published var selectedCaptionID: UUID?
    /// タイムラインで選んでいる範囲（元の録画の時刻）。カット・早送りの対象
    @Published var selection: ClosedRange<Double>?
    @Published var selectedEditID: UUID?
    /// タイムラインの映像トラックで使うツール（V = 選択、C = レーザー）
    @Published var tool: EditTool = .select
    @Published var isReady = false
    /// 時間のかかる処理の進み具合（文字起こし・音声合成）
    @Published var busy: String?
    @Published var notice: String?
    @Published var voicevoxSpeakers: [VoiceOption] = []
    /// 表示中のキャラクター利用規約
    @Published var policyText: PolicyText?
    @Published var showExport = false
    /// 切り抜きワイプのために、カメラ映像の人物の範囲を調べている最中か
    @Published var isMeasuringPerson = false

    let player = AVPlayer()
    private let box: RenderStateBox
    private var built: BuiltComposition?
    private var timeObserver: Any?
    private var boundaryObserver: Any?
    private var terminateObserver: Any?
    private var saveTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var personTask: Task<Void, Never>?
    /// この編集のあいだに人物の範囲を調べたか（見つからなくても、勝手に繰り返さない）
    private var personMeasured = false
    private var refreshScheduled = false
    private var pendingSeek: Double?
    private var isSeeking = false

    public init(project: Project) {
        url = project.url
        events = project.events
        manifest = project.manifest
        box = RenderStateBox(RenderState(manifest: project.manifest, events: project.events))
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        // 自動保存を待たずに終了しても、編集内容を失わないようにする
        terminateObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    var project: Project { Project(url: url, manifest: manifest, events: events) }
    var duration: Double { max(0.1, manifest.media.duration) }
    var hasCamera: Bool { manifest.media.cameraFile != nil }
    var hasMic: Bool { manifest.media.micFile != nil }

    /// プレビューは重くなりすぎない解像度で描く
    var previewCanvas: CGSize {
        let sourceShort = Int(min(manifest.media.size.width, manifest.media.size.height))
        return manifest.canvasSize(shortSide: max(360, min(1080, sourceShort)))
    }

    // MARK: - 読み込み・保存

    func load() async {
        await rebuild()
        updateBoundaries()
        isReady = true
        measurePersonBox()
        seek(to: manifest.trimStart)
    }

    func close() {
        player.pause()
        work?.cancel()
        personTask?.cancel()
        saveNow()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let boundaryObserver { player.removeTimeObserver(boundaryObserver) }
        boundaryObserver = nil
        if let terminateObserver { NotificationCenter.default.removeObserver(terminateObserver) }
        terminateObserver = nil
        player.replaceCurrentItem(with: nil)
    }

    func saveNow() {
        saveTask?.cancel()
        do {
            try ProjectStore.saveManifest(manifest, to: url)
        } catch {
            notice = L("保存できませんでした: \(error.localizedDescription)", "Could not save: \(error.localizedDescription)")
        }
    }

    private func manifestChanged(from old: ProjectManifest) {
        box.state = RenderState(manifest: manifest, events: events)
        if old.camera.shape != manifest.camera.shape { measurePersonBox() }
        if old.edits != manifest.edits || old.trim != manifest.trim { updateBoundaries() }
        if needsRebuild(old, manifest) {
            rebuildTask?.cancel()
            rebuildTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { return }
                await self?.rebuild()
            }
        } else {
            refreshFrame()
        }
        // 少し待ってから自動保存
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if Task.isCancelled { return }
            self?.saveNow()
        }
    }

    /// 時間軸そのものを組み直す必要がある変更か
    private func needsRebuild(_ a: ProjectManifest, _ b: ProjectManifest) -> Bool {
        if a.canvas.aspect != b.canvas.aspect || a.audio != b.audio { return true }
        if a.voice.mode != b.voice.mode || a.voice.clips != b.voice.clips || a.voice.volume != b.voice.volume { return true }
        if b.voice.mode == .character, a.captions.segments.map(\.start) != b.captions.segments.map(\.start) { return true }
        return false
    }

    private func rebuild() async {
        do {
            let fps = min(60, max(24, manifest.media.fps))
            let result = try await CompositionBuilder.build(project: project, box: box, canvas: previewCanvas, fps: fps)
            let item = AVPlayerItem(asset: result.asset)
            item.videoComposition = result.videoComposition
            item.audioMix = result.audioMix
            let wasPlaying = isPlaying
            let time = currentTime
            built = result
            player.replaceCurrentItem(with: item)
            await player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying { player.play() }
        } catch {
            notice = L("プレビューを準備できませんでした: \(error.localizedDescription)", "Could not prepare the preview: \(error.localizedDescription)")
        }
    }

    /// 止まっているときに、今のフレームを描き直させる
    private func refreshFrame() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            guard self.player.rate == 0, let item = self.player.currentItem, let built = self.built else { return }
            item.videoComposition = built.videoComposition.mutableCopy() as? AVVideoComposition
        }
    }

    // MARK: - 再生

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        if !isSeeking, pendingSeek == nil, abs(t - currentTime) > 0.001 { currentTime = t }
        if isPlaying { followEdits(at: t) }
    }

    /// トリム・カット・早送りの対応
    var timeMap: TimeMap { box.state.timeMap }

    /// 再生中、カットした場所を飛ばし、早送りの区間を速く（音なしで）再生する。
    /// プレビューの時間軸は元の録画のままなので、ここで書き出し後の見え方に合わせる
    private func followEdits(at t: Double) {
        guard isPlaying, !isSeeking, pendingSeek == nil else { return }
        switch timeMap.playback(at: t) {
        case .end:
            stopPlayback()
        case .skip(let to):
            seek(to: to)
        case .play(let rate, _):
            if abs(Double(player.rate) - rate) > 0.01 { player.rate = Float(rate) }
            player.isMuted = rate != 1
        }
    }

    private func stopPlayback() {
        player.pause()
        player.isMuted = false
        isPlaying = false
    }

    /// 区間の境目ちょうどで速さを切り替えられるよう、境目の時刻を見張る
    private func updateBoundaries() {
        if let boundaryObserver { player.removeTimeObserver(boundaryObserver) }
        boundaryObserver = nil
        let times = timeMap.boundaries.filter { $0 > 0.01 }.map { NSValue(time: CMTime(seconds: $0, preferredTimescale: 600)) }
        guard !times.isEmpty else { return }
        boundaryObserver = player.addBoundaryTimeObserver(forTimes: times, queue: .main) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.followEdits(at: self.player.currentTime().seconds)
            }
        }
    }

    func togglePlay() {
        if isPlaying {
            stopPlayback()
            return
        }
        if currentTime >= manifest.trimEnd - 0.05 || currentTime < manifest.trimStart {
            seek(to: manifest.trimStart)
        }
        player.play()
        isPlaying = true
        followEdits(at: currentTime)
    }

    func seek(to time: Double) {
        let t = min(max(0, time), duration)
        currentTime = t
        pendingSeek = t
        if !isSeeking { performSeek() }
    }

    private func performSeek() {
        guard let target = pendingSeek else {
            isSeeking = false
            return
        }
        pendingSeek = nil
        isSeeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.performSeek() }
        }
    }

    func step(_ delta: Double) {
        if isPlaying { togglePlay() }
        seek(to: currentTime + delta)
    }

    // MARK: - 切り抜きワイプ

    /// カメラ映像を調べて、人物がふだん映っている範囲を設定に入れる。切り抜きはこの範囲を基準に置く。
    /// force が false なら、まだ調べていないときだけ動く
    func measurePersonBox(force: Bool = false) {
        guard manifest.camera.shape == .cutout, let cameraURL = project.cameraURL, personTask == nil else { return }
        if !force, manifest.camera.personBox != nil || personMeasured { return }
        isMeasuringPerson = true
        personTask = Task { [weak self] in
            let box = await PersonBoxAnalyzer.analyze(cameraURL: cameraURL)
            guard let self else { return }
            self.personTask = nil
            self.isMeasuringPerson = false
            self.personMeasured = true
            if let box {
                self.manifest.camera.personBox = box
            } else if force {
                self.notice = L("カメラ映像から人物を検出できませんでした。", "No person was detected in the camera video.")
            }
        }
    }

    // MARK: - カット・早送り

    var selectedEdit: TimeEdit? {
        manifest.edits.ranges.first { $0.id == selectedEditID }
    }

    /// 選んでいる範囲をカット（rate が nil）または早送りにする
    func applyEdit(rate: Double?) {
        guard let range = selection, range.upperBound - range.lowerBound >= EditSettings.minimumLength else { return }
        if rate == nil, !canRemove(range) { return }
        let edit = TimeEdit(start: range.lowerBound, end: range.upperBound, kind: rate == nil ? .cut : .speed, rate: rate ?? 4)
        manifest.edits.add(edit)
        selection = nil
        selectedEditID = edit.id
        selectedZoomID = nil
    }

    /// 選んでいる区間の種類を変える
    func changeSelectedEdit(rate: Double?) {
        guard let index = manifest.edits.ranges.firstIndex(where: { $0.id == selectedEditID }) else { return }
        let edit = manifest.edits.ranges[index]
        if rate == nil, edit.kind != .cut, !canRemove(edit.start...edit.end) { return }
        manifest.edits.ranges[index].kind = rate == nil ? .cut : .speed
        if let rate { manifest.edits.ranges[index].rate = rate }
    }

    /// 選んでいるカット・早送りを取り消して、元の映像に戻す
    func removeSelectedEdit() {
        guard let id = selectedEditID else { return }
        manifest.edits.ranges.removeAll { $0.id == id }
        selectedEditID = nil
    }

    /// 再生位置をトリムの始まり・終わりにする
    func trimStartHere() {
        let t = min(currentTime, manifest.trimEnd - 0.2)
        manifest.trim.start = max(0, t)
    }

    func trimEndHere() {
        let t = max(currentTime, manifest.trimStart + 0.2)
        manifest.trim.end = t >= duration - 0.01 ? nil : t
    }

    /// レーザーツール。その時刻でクリップを分割する
    func split(at time: Double) {
        let limit = EditSettings.minimumLength
        guard time > manifest.trimStart + limit, time < manifest.trimEnd - limit else { return }
        guard manifest.edits.split(at: time) else { return }
        selection = nil
        selectedEditID = nil
        selectedZoomID = nil
    }

    /// 分割を取り消して、前後のクリップをつなぐ
    func removeSplit(_ time: Double) {
        manifest.edits.splits.removeAll { abs($0 - time) < 1e-6 }
        selection = nil
    }

    /// 選択ツール。その時刻にあるクリップを選ぶ。選択中のクリップをもう一度クリックすると解除する
    func selectClip(at time: Double) {
        selectedZoomID = nil
        guard let clip = manifest.edits.clip(at: time, start: manifest.trimStart, end: manifest.trimEnd) else {
            clearClipSelection()
            return
        }
        if let id = clip.editID {
            selection = nil
            selectedEditID = selectedEditID == id ? nil : id
        } else {
            selectedEditID = nil
            selection = selection == clip.range ? nil : clip.range
        }
    }

    func clearClipSelection() {
        selection = nil
        selectedEditID = nil
    }

    /// Delete / Backspace。選択中のクリップ（または範囲）を削除する。
    /// 速度変更の区間は削除に変える。クリップの選択が無ければ、選択中のズームを削除する
    func deleteSelection() {
        if let edit = selectedEdit {
            if edit.kind == .speed { changeSelectedEdit(rate: nil) }
        } else if selection != nil {
            applyEdit(rate: nil)
        } else {
            deleteSelectedZoom()
        }
    }

    /// その範囲を削除しても、書き出す映像が残るか。残らないなら知らせて false
    private func canRemove(_ range: ClosedRange<Double>) -> Bool {
        var edits = manifest.edits
        edits.add(TimeEdit(start: range.lowerBound, end: range.upperBound, kind: .cut))
        let remaining = TimeMap(start: manifest.trimStart, end: manifest.trimEnd, edits: edits.ranges).outputDuration
        if remaining < 0.2 {
            notice = L("すべての範囲は削除できません。", "The entire range cannot be deleted.")
            return false
        }
        return true
    }

    // MARK: - ズーム

    var selectedZoomIndex: Int? {
        manifest.zoom.segments.firstIndex { $0.id == selectedZoomID }
    }

    func addZoom(at time: Double) {
        let start = min(max(0, time), max(0, duration - 0.5))
        let end = min(duration, start + 3)
        let cursor = events.cursorPosition(at: start)
        let cx = min(max(cursor?.x ?? 0.5, 0), 1)
        let cy = min(max(cursor?.y ?? 0.5, 0), 1)
        let segment = ZoomSegment(start: start, end: end, scale: manifest.zoom.auto.scale, centerX: cx, centerY: cy, auto: false)
        manifest.zoom.segments.append(segment)
        manifest.zoom.segments.sort { $0.start < $1.start }
        selectedZoomID = segment.id
    }

    func deleteSelectedZoom() {
        guard let id = selectedZoomID else { return }
        manifest.zoom.segments.removeAll { $0.id == id }
        selectedZoomID = nil
    }

    /// 自動ズームを作り直す。手で作った区間は残し、それと重なる自動区間は捨てる
    func regenerateAutoZoom() {
        let manual = manifest.zoom.segments.filter { !$0.auto }
        let generated = AutoZoom.generate(events: events, duration: duration, params: manifest.zoom.auto, transition: manifest.zoom.transition)
            .filter { g in !manual.contains { $0.start < g.end && g.start < $0.end } }
        manifest.zoom.segments = (manual + generated).sorted { $0.start < $1.start }
        if let id = selectedZoomID, !manifest.zoom.segments.contains(where: { $0.id == id }) { selectedZoomID = nil }
    }

    func clearZoom() {
        manifest.zoom.segments = []
        selectedZoomID = nil
    }

    /// プレビュー上の位置（左上原点・0...1）を、選択中のズームの中心にする
    func setZoomCenter(previewFraction p: CGPoint) {
        guard let index = selectedZoomIndex else { return }
        let layout = FrameLayout(canvas: previewCanvas, source: manifest.media.size, settings: manifest.canvas)
        let crop = box.state.zoom.state(at: currentTime).cropRect
        guard let source = layout.sourcePoint(canvasFraction: p, crop: crop) else { return }
        manifest.zoom.segments[index].centerX = min(max(source.x, 0), 1)
        manifest.zoom.segments[index].centerY = min(max(source.y, 0), 1)
        manifest.zoom.segments[index].auto = false
    }

    // MARK: - 字幕

    func transcribe() {
        guard busy == nil else { return }
        let audioURL: URL
        let offset: Double
        if let mic = project.micURL {
            audioURL = mic
            offset = manifest.media.micOffset
        } else if manifest.media.hasSystemAudio {
            audioURL = project.screenURL
            offset = 0
        } else {
            notice = L("文字起こしの対象となる音声がありません（マイクとシステム音声のどちらも収録されていません）。", "There is no audio to transcribe (neither microphone nor system audio was recorded).")
            return
        }
        let model = manifest.captions.model
        let language = manifest.captions.language
        busy = L("文字起こしを準備中…", "Preparing transcription…")
        work = Task { [weak self] in
            do {
                let captions = try await Transcriber.transcribe(audioURL: audioURL, model: model, language: language, timeOffset: offset) { phase in
                    Task { @MainActor in
                        if self?.busy != nil { self?.busy = phase.label }
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.manifest.captions.segments = captions
                self.manifest.captions.enabled = true
                if captions.isEmpty { self.notice = L("音声から発話を検出できませんでした。", "No speech was detected in the audio.") }
            } catch is CancellationError {
            } catch {
                self?.notice = L("文字起こしに失敗しました: \(error.localizedDescription)", "Transcription failed: \(error.localizedDescription)")
            }
            self?.busy = nil
        }
    }

    func cancelWork() {
        work?.cancel()
        busy = nil
    }

    func deleteCaption(_ id: UUID) {
        manifest.captions.segments.removeAll { $0.id == id }
        if selectedCaptionID == id { selectedCaptionID = nil }
    }

    func exportSRT() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        panel.nameFieldStringValue = "\(manifest.name).srt"
        guard panel.runModal() == .OK, let out = panel.url else { return }
        do {
            // 字幕の時刻は元の録画のもの。書き出した動画の時刻に読み替える。カットで消えた字幕は入れない
            let map = timeMap
            let captions = manifest.captions.segments.compactMap { caption -> CaptionSegment? in
                guard let range = map.outputRange(start: caption.start, end: caption.end) else { return nil }
                return CaptionSegment(start: range.start, end: range.end, text: caption.text)
            }
            try Transcriber.srt(captions).write(to: out, atomically: true, encoding: .utf8)
        } catch {
            notice = L("SRT を書き出せませんでした: \(error.localizedDescription)", "Could not export the SRT file: \(error.localizedDescription)")
        }
    }

    // MARK: - キャラクター音声

    func loadVoicevoxSpeakers() {
        let base = manifest.voice.voicevoxURL
        Task { [weak self] in
            do {
                let speakers = try await VoiceSynth.voicevoxSpeakers(baseURL: base)
                self?.voicevoxSpeakers = speakers
            } catch {
                self?.voicevoxSpeakers = []
                self?.notice = error.localizedDescription
            }
        }
    }

    /// 選んでいるキャラクターの利用規約を VOICEVOX から取って表示する
    func showVoicevoxPolicy() {
        let base = manifest.voice.voicevoxURL
        let style = manifest.voice.voicevoxSpeaker
        Task { [weak self] in
            do {
                let result = try await VoiceSynth.voicevoxPolicy(baseURL: base, styleID: style)
                self?.policyText = PolicyText(title: L("\(result.character) の利用規約", "Terms of Use: \(result.character)"), text: result.policy)
            } catch {
                self?.notice = error.localizedDescription
            }
        }
    }

    /// 字幕ごとにキャラクターの声を作る。文面も声も変わっていないものは作り直さない
    func generateVoices() {
        guard busy == nil else { return }
        let captions = manifest.captions.segments.sorted { $0.start < $1.start }
        guard !captions.isEmpty else {
            notice = L("字幕がありません。キャラクター音声は字幕のテキストから生成します。先に文字起こしを実行してください。", "There are no captions. Character voices are generated from caption text. Run transcription first.")
            return
        }
        let settings = manifest.voice
        let directory = project.voiceDirectory
        let existing = Dictionary(manifest.voice.clips.map { ($0.captionID, $0) }, uniquingKeysWith: { a, _ in a })
        busy = L("音声を生成中… 0/\(captions.count)", "Generating voice… 0/\(captions.count)")
        work = Task { [weak self] in
            var clips: [VoiceClip] = []
            do {
                for (i, caption) in captions.enumerated() {
                    try Task.checkCancellation()
                    let text = caption.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    if let old = existing[caption.id], old.text == text, old.signature == settings.signature,
                       FileManager.default.fileExists(atPath: directory.appendingPathComponent(old.file).path) {
                        clips.append(old)
                        continue
                    }
                    self?.busy = L("音声を生成中… \(i + 1)/\(captions.count)", "Generating voice… \(i + 1)/\(captions.count)")
                    let file = "\(caption.id.uuidString).wav"
                    let duration = try await VoiceSynth.shared.synthesize(text: text, settings: settings, to: directory.appendingPathComponent(file)) { status in
                        Task { @MainActor in
                            if self?.busy != nil { self?.busy = status }
                        }
                    }
                    clips.append(VoiceClip(captionID: caption.id, file: file, duration: duration, text: text, signature: settings.signature))
                }
                guard let self, !Task.isCancelled else { return }
                self.manifest.voice.clips = clips
                self.manifest.voice.mode = .character
            } catch is CancellationError {
            } catch {
                self?.notice = error.localizedDescription
            }
            self?.busy = nil
        }
    }

    /// 字幕や声の設定を変えたあと、作り直しが必要な字幕の数
    var staleVoiceCount: Int {
        let clips = Dictionary(manifest.voice.clips.map { ($0.captionID, $0) }, uniquingKeysWith: { a, _ in a })
        return manifest.captions.segments.filter { caption in
            guard let clip = clips[caption.id] else { return true }
            return clip.text != caption.text.trimmingCharacters(in: .whitespacesAndNewlines) || clip.signature != manifest.voice.signature
        }.count
    }
}

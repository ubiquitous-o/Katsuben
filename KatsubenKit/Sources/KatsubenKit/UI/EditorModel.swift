import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// タイムラインの映像トラックで使うツール
enum EditTool {
    /// クリップや空白を選ぶ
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
    /// 再生位置。タイムライン上（編集後）の時刻
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    /// 選択中のもの。映像トラックのクリップ・空白、ズーム、字幕のうち、選べるのは 1 つだけ
    @Published private(set) var selectedItemID: UUID?
    @Published private(set) var selectedZoomID: UUID?
    @Published private(set) var selectedCaptionID: UUID?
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
    /// アバターの口を動かすために、声の大きさを調べている最中か
    @Published var isMeasuringVoice = false
    /// 3D モデルのアバターを読み込んでいるあいだ true
    @Published var isLoadingAvatarModel = false
    /// 読み込んだ 3D モデルの名前と利用条件
    @Published var avatarModelInfo: AvatarModelInfo?
    /// 3D モデルを読み込めなかったときの説明
    @Published var avatarModelError: String?
    /// この Mac に読み込んであるキャラ素材の名前
    @Published private(set) var avatarCharacterNames: [String] = []
    /// この Mac に読み込んである 3D モデルの名前
    @Published private(set) var avatarModelNames: [String] = []
    /// いま使っているキャラ素材（部品の目録）。素材が無ければ nil
    @Published private(set) var avatarCharacter: AvatarCharacter?
    /// アバターに写すために、カメラ映像の人の動きを調べている最中の進み具合（0...1）。調べていなければ nil
    @Published private(set) var avatarBodyProgress: Double?
    /// この Mac に読み込んである、体のアニメーション
    @Published private(set) var avatarMotions: [AvatarMotionClip] = []
    /// 体のアニメーションを読み込んでいるあいだ true
    @Published private(set) var isLoadingAvatarMotions = false
    /// 取り消し・やり直しのために取っておく、変更前の内容
    @Published private var undoStack: [ProjectManifest] = []
    @Published private var redoStack: [ProjectManifest] = []

    let player = AVPlayer()
    private let box: RenderStateBox
    /// 元の録画の時刻と、タイムライン上の時刻の対応
    private(set) var timeMap: TimeMap
    private var built: BuiltComposition?
    private var timeObserver: Any?
    private var endObserver: Any?
    private var terminateObserver: Any?
    private var saveTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var personTask: Task<Void, Never>?
    /// この編集のあいだに人物の範囲を調べたか（見つからなくても、勝手に繰り返さない）
    private var personMeasured = false
    private var voiceTask: Task<Void, Never>?
    private var avatarModel: AvatarModel?
    /// avatarModel が、どのファイルを読み込んだものか
    private var avatarModelKey: String?
    private var avatarModelTask: Task<Void, Never>?
    /// カメラ映像から読み取った姿勢
    private var avatarBody: AvatarBodyTrack?
    /// avatarBody が、どのカメラ映像を調べたものか
    private var avatarBodyKey: String?
    private var avatarBodyTask: Task<Void, Never>?
    /// avatarCharacter が、どの素材を調べたものか
    private var avatarCharacterKey: String?
    /// 体のアニメーションを、この編集のあいだに読んだか
    private var avatarMotionsLoaded = false
    private var avatarMotionTask: Task<Void, Never>?
    /// 動画で鳴る声の大きさ。アバターの口を動かすのに使う
    private var voiceLevels: VoiceLevels?
    /// voiceLevels が、どの声を調べたものか
    private var voiceKey: String?
    private var refreshScheduled = false
    private var pendingSeek: Double?
    private var isSeeking = false
    private var lastChangeAt = Date.distantPast
    private var isRestoring = false
    private var undoSuspended = false

    public init(project: Project) {
        url = project.url
        events = project.events
        manifest = project.manifest
        timeMap = project.manifest.timeMap
        box = RenderStateBox(RenderState(manifest: project.manifest, events: project.events, directory: project.url))
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem else { return }
                self.stopPlayback()
            }
        }
        // 自動保存を待たずに終了しても、編集内容を失わないようにする
        terminateObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    var project: Project { Project(url: url, manifest: manifest, events: events) }
    /// タイムラインの長さ（編集後。書き出す動画の長さ）
    var duration: Double { max(0.1, timeMap.outputDuration) }
    /// 元の録画の長さ
    var sourceDuration: Double { max(0.1, manifest.media.duration) }
    /// 再生位置の、元の録画での時刻。空白の中では、その直後のクリップの先頭
    var sourceTime: Double { timeMap.source(output: currentTime) }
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
        isReady = true
        measurePersonBox()
        measureVoice()
        refreshAvatarCharacters()
        if loadAvatarCharacter() { box.state = makeState() }
        loadAvatarModel()
        loadAvatarBody()
        loadAvatarMotions()
        seek(to: 0)
    }

    func close() {
        player.pause()
        work?.cancel()
        personTask?.cancel()
        avatarModelTask?.cancel()
        avatarBodyTask?.cancel()
        avatarMotionTask?.cancel()
        voiceTask?.cancel()
        rebuildTask?.cancel()
        saveNow()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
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
        loadAvatarCharacter()
        let state = makeState()
        box.state = state
        timeMap = state.timeMap
        recordUndo(old)
        if old.camera.shape != manifest.camera.shape { measurePersonBox() }
        measureVoice()
        loadAvatarModel()
        loadAvatarBody()
        loadAvatarMotions()
        let editsChanged = old.edits != manifest.edits
        if editsChanged, currentTime > duration { currentTime = duration }
        if editsChanged || needsRebuild(old, manifest) {
            // 映像トラックの編集はすぐ反映する。それ以外（音量など）は、操作が落ち着くのを少し待つ
            let delay: UInt64 = editsChanged ? 0 : 250_000_000
            rebuildTask?.cancel()
            rebuildTask = Task { [weak self] in
                if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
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

    /// 時間軸そのものを組み直す必要がある変更か（映像トラックの編集は別に見ている）
    private func needsRebuild(_ a: ProjectManifest, _ b: ProjectManifest) -> Bool {
        if a.canvas.aspect != b.canvas.aspect || a.audio != b.audio { return true }
        if a.voice.mode != b.voice.mode || a.voice.clips != b.voice.clips || a.voice.volume != b.voice.volume { return true }
        if b.voice.mode == .character, a.captions.segments.map(\.start) != b.captions.segments.map(\.start) { return true }
        return false
    }

    /// プレビューの時間軸を組み直す。映像トラックの編集（分割・削除・空白・速度）は、書き出しと同じように実際に反映する
    private func rebuild() async {
        do {
            let fps = min(60, max(24, manifest.media.fps))
            let result = try await CompositionBuilder.build(project: project, box: box, canvas: previewCanvas, fps: fps)
            // 待っているあいだに次の変更が来ていたら、古い結果は使わない
            if Task.isCancelled { return }
            let item = AVPlayerItem(asset: result.asset)
            item.videoComposition = result.videoComposition
            item.audioMix = result.audioMix
            let wasPlaying = isPlaying
            let time = min(currentTime, result.duration.seconds)
            built = result
            player.replaceCurrentItem(with: item)
            await player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            if wasPlaying { player.play() }
        } catch {
            notice = L("プレビューを準備できませんでした: \(error.localizedDescription)", "Could not prepare the preview: \(error.localizedDescription)")
        }
    }

    /// 表示言語が変わったとき、映像の中の文言（マウス操作の表示など）を作り直す
    func refreshLabels() {
        box.state = makeState()
        refreshFrame()
    }

    /// いまの内容で、1 フレームを描くのに必要な情報をまとめる
    private func makeState() -> RenderState {
        RenderState(manifest: manifest, events: events, directory: url, voice: voiceLevels, model: avatarModel, character: avatarCharacter, body: avatarBody, motions: AvatarMotionLibrary.merged(imported: avatarMotions))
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
        if !isSeeking, pendingSeek == nil, abs(t - currentTime) > 0.001 { currentTime = min(max(0, t), duration) }
        if isPlaying, t >= duration - 0.01 { stopPlayback() }
    }

    private func stopPlayback() {
        player.pause()
        isPlaying = false
    }

    func togglePlay() {
        if isPlaying {
            stopPlayback()
            return
        }
        if currentTime >= duration - 0.05 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    /// タイムライン上の時刻に移動する
    func seek(to time: Double) {
        let t = min(max(0, time), duration)
        currentTime = t
        pendingSeek = t
        if !isSeeking { performSeek() }
    }

    /// 元の録画の時刻に移動する（字幕やズームの位置へ）
    func seek(toSource time: Double) {
        seek(to: timeMap.output(source: time))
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

    // MARK: - 取り消す・やり直す

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// 変更前の内容を取っておく。スライダーやドラッグの途中の変更は、1 回の操作にまとめる
    private func recordUndo(_ old: ProjectManifest) {
        guard !isRestoring, !undoSuspended else { return }
        let now = Date()
        if undoStack.isEmpty || now.timeIntervalSince(lastChangeAt) > 0.6 {
            undoStack.append(old)
            if undoStack.count > 100 { undoStack.removeFirst() }
        }
        lastChangeAt = now
        if !redoStack.isEmpty { redoStack = [] }
    }

    /// 次の変更を、直前の変更とまとめずに、別の操作として記録させる
    private func beginUndoStep() {
        lastChangeAt = .distantPast
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(manifest)
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(manifest)
        restore(next)
    }

    private func restore(_ snapshot: ProjectManifest) {
        var snapshot = snapshot
        // 自動で調べた人物の範囲は、取り消しで失わない
        if snapshot.camera.personBox == nil { snapshot.camera.personBox = manifest.camera.personBox }
        isRestoring = true
        manifest = snapshot
        isRestoring = false
        lastChangeAt = .distantPast
        // 無くなったものの選択は外す
        if let id = selectedItemID, !manifest.timeline.contains(where: { $0.id == id }) { selectedItemID = nil }
        if let id = selectedZoomID, !manifest.zoom.segments.contains(where: { $0.id == id }) { selectedZoomID = nil }
        if let id = selectedCaptionID, !manifest.captions.segments.contains(where: { $0.id == id }) { selectedCaptionID = nil }
        if currentTime > duration { seek(to: duration) }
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
                // 自動で入る値なので、取り消しの対象にしない
                self.undoSuspended = true
                self.manifest.camera.personBox = box
                self.undoSuspended = false
            } else if force {
                self.notice = L("カメラ映像から人物を検出できませんでした。", "No person was detected in the camera video.")
            }
        }
    }

    /// 図形ワイプの背景に使う画像を選ぶ。選んだ画像は、縮めてプロジェクトのフォルダにコピーする
    func chooseCameraBackdrop() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = L("カメラ映像の背景に使用する画像を選択してください。", "Choose an image to use as the camera background.")
        guard panel.runModal() == .OK, let source = panel.url else { return }
        let name = "camera-backdrop.jpg"
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
        ]
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary),
              let output = CGImageDestinationCreateWithURL(url.appendingPathComponent(name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else {
            notice = L("画像を読み込めませんでした。", "Could not read the image.")
            return
        }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(output) else {
            notice = L("画像を保存できませんでした。", "Could not save the image.")
            return
        }
        beginUndoStep()
        var camera = manifest.camera
        camera.backdrop = .image
        camera.backdropFile = name
        camera.backdropStamp = Date().timeIntervalSinceReferenceDate
        manifest.camera = camera
    }

    // MARK: - アバター

    /// 口を動かせる声（マイクの収録、またはキャラクター音声）があるか
    var hasVoiceForAvatar: Bool { VoiceLevels.key(for: manifest) != nil }

    /// アバターの口を動かすために、動画で鳴る声の大きさを調べる。
    /// アバターを出していて、まだ調べていない声のときだけ動く
    private func measureVoice() {
        guard manifest.avatar.enabled else { return }
        let key = VoiceLevels.key(for: manifest)
        guard key != voiceKey else { return }
        voiceKey = key
        voiceTask?.cancel()
        voiceTask = nil
        guard key != nil else {
            isMeasuringVoice = false
            if voiceLevels != nil {
                voiceLevels = nil
                box.state = makeState()
                refreshFrame()
            }
            return
        }
        isMeasuringVoice = true
        let project = project
        voiceTask = Task { [weak self] in
            let levels = await VoiceLevels.load(project: project)
            // 待っているあいだに声が変わっていたら、古い結果は使わない
            guard let self, !Task.isCancelled, self.voiceKey == key else { return }
            self.voiceTask = nil
            self.isMeasuringVoice = false
            self.voiceLevels = levels
            self.box.state = self.makeState()
            self.refreshFrame()
        }
    }

    /// 3D モデルのアバターを読み込む。3D モデルを出していて、まだ読み込んでいないファイルのときだけ動く
    private func loadAvatarModel() {
        let file = manifest.avatarModelURL(in: url)
        let key = file.map { "\($0.path)|\(manifest.avatar.stamp ?? 0)" }
        guard key != avatarModelKey else { return }
        avatarModelKey = key
        avatarModelTask?.cancel()
        avatarModelTask = nil
        avatarModelInfo = nil
        avatarModelError = nil
        if avatarModel != nil {
            avatarModel = nil
            box.state = makeState()
            refreshFrame()
        }
        guard let file else {
            isLoadingAvatarModel = false
            return
        }
        isLoadingAvatarModel = true
        avatarModelTask = Task { [weak self] in
            let result: Result<AvatarModel, Error>
            do {
                result = .success(try await AvatarModel.load(url: file))
            } catch {
                result = .failure(error)
            }
            // 待っているあいだに別のモデルに変わっていたら、古い結果は使わない
            guard let self, !Task.isCancelled, self.avatarModelKey == key else { return }
            self.avatarModelTask = nil
            self.isLoadingAvatarModel = false
            switch result {
            case .success(let model):
                self.avatarModel = model
                self.avatarModelInfo = model.info
                // 作者が求めるクレジット表記を、プロジェクトに覚えておく（書き出しでも同じ文面を使う）。
                // 利用者の操作ではないので、取り消しの対象にしない
                if self.manifest.avatar.credit != model.info.credit {
                    self.undoSuspended = true
                    self.manifest.avatar.credit = model.info.credit
                    self.undoSuspended = false
                }
                self.box.state = self.makeState()
                self.refreshFrame()
            case .failure(let error):
                self.avatarModelError = L("3D モデルを読み込めませんでした。", "Could not load the 3D model.") + "\n" + error.localizedDescription
            }
        }
    }

    /// プレビューの中で、3D モデルのアバターが映っている範囲（左上が原点、0...1）。出していなければ nil
    var avatarModelPreviewRect: CGRect? {
        let settings = manifest.avatar
        let canvas = previewCanvas
        guard settings.enabled, settings.kind == .vrm, avatarModel != nil, canvas.width > 0, canvas.height > 0,
              let size = FrameRenderer.avatarModelSize(settings: settings, canvas: canvas)
        else { return nil }
        let extent = CGSize(width: size.width, height: size.height)
        let origin = FrameRenderer.avatarOrigin(settings: settings, size: extent, unit: min(canvas.width, canvas.height), canvas: canvas)
        return CGRect(
            x: origin.x / canvas.width, y: 1 - (origin.y + extent.height) / canvas.height,
            width: extent.width / canvas.width, height: extent.height / canvas.height
        )
    }

    /// 3D モデルの向きを変える。プレビューの上でモデルをドラッグしたときに使う。
    /// start はドラッグを始めたときの向き、dx・dy はモデルの絵の幅・高さを 1 とした動き（右・下が正）
    func rotateAvatarModel(from start: (yaw: Double, pitch: Double), dx: Double, dy: Double, isFirst: Bool) {
        if isFirst { beginUndoStep() }
        // 左右反転していたら、絵の上での向きも逆になる
        let direction: Double = manifest.avatar.mirrored ? -1 : 1
        var yaw = start.yaw + dx * .pi * direction
        // 1 回転を超えたら、-180°...180° に戻す
        yaw = (yaw + .pi).truncatingRemainder(dividingBy: 2 * .pi)
        if yaw < 0 { yaw += 2 * .pi }
        yaw -= .pi
        let pitch = min(max(start.pitch + dy * 1.2, -AvatarSettings.pitchLimit), AvatarSettings.pitchLimit)
        var avatar = manifest.avatar
        avatar.yaw = yaw
        avatar.pitch = pitch
        manifest.avatar = avatar
    }

    func resetAvatarModelRotation() {
        beginUndoStep()
        var avatar = manifest.avatar
        avatar.yaw = 0
        avatar.pitch = 0
        manifest.avatar = avatar
    }

    /// 3D モデル（VRM）を選ぶ。選んだファイルは、この Mac のモデル置き場と、プロジェクトのフォルダにコピーする。
    /// 元のファイルを動かしたり消したりしても、プロジェクトは動き、モデルは次からも一覧で選べる
    func chooseAvatarModel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "vrm") ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = L("アバターに使用する 3D モデル（VRM 形式）を選択してください。", "Choose the 3D model (VRM format) to use for the avatar.")
        guard panel.runModal() == .OK, let source = panel.url else { return }
        // 置き場に置けなくても、このプロジェクトでは使えるようにする
        _ = try? AvatarModelLibrary.importFile(source)
        refreshAvatarModels()
        useAvatarModel(at: source)
    }

    /// この Mac に読み込んである 3D モデルの一覧を、調べ直す
    func refreshAvatarModels() {
        avatarModelNames = AvatarModelLibrary.names()
    }

    /// この Mac に読み込んである 3D モデルを使う
    func useAvatarModel(named name: String) {
        guard let source = AvatarModelLibrary.url(named: name) else {
            refreshAvatarModels()
            notice = L("3D モデルが見つかりません。", "The 3D model could not be found.")
            return
        }
        useAvatarModel(at: source)
    }

    /// モデル置き場を Finder で開く。モデルの削除は、利用者が Finder で行う
    func revealAvatarModels() {
        let folder = AvatarModelLibrary.directory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// source の 3D モデルを、プロジェクトのフォルダにコピーして使う
    private func useAvatarModel(at source: URL) {
        let folder = project.avatarDirectory
        let target = folder.appendingPathComponent(Project.avatarModelFileName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // いったん別名でコピーしてから置き換える。途中で失敗しても、前のモデルを残す
            let temporary = folder.appendingPathComponent(".\(UUID().uuidString).vrm")
            try FileManager.default.copyItem(at: source, to: temporary)
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: target)
            }
        } catch {
            notice = L("3D モデルを保存できませんでした。", "Could not save the 3D model.")
            return
        }
        beginUndoStep()
        var avatar = manifest.avatar
        avatar.kind = .vrm
        avatar.model = Project.avatarModelFileName
        avatar.sample = nil
        avatar.credit = nil
        avatar.stamp = Date().timeIntervalSinceReferenceDate
        manifest.avatar = avatar
    }

    /// アプリに入っているサンプルの 3D モデルを使う
    func useAvatarSample(_ sample: AvatarSample) {
        beginUndoStep()
        var avatar = manifest.avatar
        avatar.kind = .vrm
        avatar.sample = sample.id
        avatar.credit = nil
        avatar.stamp = Date().timeIntervalSinceReferenceDate
        manifest.avatar = avatar
    }

    /// 3D モデルを外す（ファイルは残す。取り消しで戻せる）
    func clearAvatarModel() {
        beginUndoStep()
        var avatar = manifest.avatar
        avatar.model = nil
        avatar.sample = nil
        avatar.credit = nil
        avatar.stamp = Date().timeIntervalSinceReferenceDate
        manifest.avatar = avatar
    }

    // MARK: カメラ映像の動き

    /// アバターに動きを写せるカメラ映像があるか
    var hasCameraForAvatar: Bool { AvatarBodyTrack.key(for: project) != nil }

    /// カメラ映像の動きを写す設定のときに、カメラ映像の人の動きを調べる。
    /// 前に調べた記録がプロジェクトにあれば、それを使う
    private func loadAvatarBody() {
        let wanted = manifest.avatar.enabled && manifest.avatar.motionMode == .camera
        let project = project
        let key = wanted ? AvatarBodyTrack.key(for: project) : nil
        guard key != avatarBodyKey else { return }
        avatarBodyKey = key
        avatarBodyTask?.cancel()
        avatarBodyTask = nil
        avatarBodyProgress = nil
        let had = avatarBody != nil
        avatarBody = nil
        guard key != nil else {
            if had {
                box.state = makeState()
                refreshFrame()
            }
            return
        }
        if let cached = AvatarBodyTrack.cached(project: project) {
            avatarBody = cached
            box.state = makeState()
            refreshFrame()
            return
        }
        if had { box.state = makeState() }
        avatarBodyProgress = 0
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                guard let self, self.avatarBodyKey == key, self.avatarBodyProgress != nil else { return }
                self.avatarBodyProgress = value
            }
        }
        avatarBodyTask = Task { [weak self] in
            let track = await AvatarBodyTrack.load(project: project, progress: report)
            // 待っているあいだに設定が変わっていたら、古い結果は使わない
            guard let self, !Task.isCancelled, self.avatarBodyKey == key else { return }
            self.avatarBodyTask = nil
            self.avatarBodyProgress = nil
            self.avatarBody = track
            self.box.state = self.makeState()
            self.refreshFrame()
        }
    }

    // MARK: 体のアニメーション

    /// 3D モデルを自動で動かす設定のときに、この Mac のアニメーション置き場から、体のアニメーションを読む。
    /// 1 回読んだら、読み込み直すまで読まない
    private func loadAvatarMotions(again: Bool = false) {
        let wanted = manifest.avatar.enabled && manifest.avatar.kind == .vrm && manifest.avatar.motionMode == .auto
        guard wanted, again || !avatarMotionsLoaded else { return }
        avatarMotionsLoaded = true
        avatarMotionTask?.cancel()
        isLoadingAvatarMotions = true
        avatarMotionTask = Task { [weak self] in
            let clips = await Task.detached(priority: .userInitiated) { AvatarMotionLibrary.clips() }.value
            guard let self, !Task.isCancelled else { return }
            self.avatarMotionTask = nil
            self.isLoadingAvatarMotions = false
            guard clips != self.avatarMotions else { return }
            self.avatarMotions = clips
            self.box.state = self.makeState()
            self.refreshFrame()
        }
    }

    /// 体のアニメーションのファイル（FBX）を選んで、この Mac のアニメーション置き場に読み込む。
    /// ファイルは、プロジェクトには入れない
    func importAvatarMotions() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        if let type = UTType(filenameExtension: "fbx") { panel.allowedContentTypes = [type, .folder] }
        panel.message = L("体のアニメーションのファイル（FBX 形式）か、ファイルの入ったフォルダを選択してください。", "Choose body animation files (FBX format) or a folder that contains them.")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let sources = panel.urls
        isLoadingAvatarMotions = true
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Result { try AvatarMotionLibrary.importFiles(sources) } }.value
            guard let self else { return }
            self.isLoadingAvatarMotions = false
            if case .failure(let error) = result {
                self.notice = L("体のアニメーションを読み込めませんでした。", "Could not import the body animations.") + "\n" + error.localizedDescription
            }
            self.loadAvatarMotions(again: true)
        }
    }

    /// アニメーション置き場を Finder で開く。ファイルの削除は、利用者が Finder で行う
    func revealAvatarMotions() {
        let folder = AvatarMotionLibrary.directory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    // MARK: キャラ素材

    /// 気分ごとに差し替える部品の番号。差し替えないなら nil
    func avatarMoodPart(_ kind: AvatarMood.Kind, _ part: AvatarPart) -> String? {
        manifest.avatar.moodParts[kind.rawValue]?[part.rawValue]
    }

    func setAvatarMoodPart(_ kind: AvatarMood.Kind, _ part: AvatarPart, to id: String?) {
        var parts = manifest.avatar.moodParts[kind.rawValue] ?? [:]
        parts[part.rawValue] = id
        manifest.avatar.moodParts[kind.rawValue] = parts.isEmpty ? nil : parts
    }

    /// いま選んでいるキャラ素材を、この Mac の素材置き場から調べる。変わったら true
    @discardableResult
    private func loadAvatarCharacter() -> Bool {
        let name = manifest.avatar.enabled && manifest.avatar.kind == .character ? manifest.avatar.character : nil
        let key = name.map { "\($0)|\(manifest.avatar.stamp ?? 0)" }
        guard key != avatarCharacterKey else { return false }
        avatarCharacterKey = key
        avatarCharacter = AvatarCharacterLibrary.character(named: name)
        return true
    }

    /// この Mac に読み込んであるキャラ素材の一覧を、調べ直す
    func refreshAvatarCharacters() {
        avatarCharacterNames = AvatarCharacterLibrary.names()
    }

    /// キャラ素材のフォルダを選んで、この Mac の素材置き場に読み込む。素材は、プロジェクトには入れない
    func importAvatarCharacter() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = L("キャラ素材のフォルダ（「体」「目」「口」などのフォルダが入ったフォルダ）を選択してください。", "Choose a 2D character folder (one that contains part folders such as 体, 目 and 口).")
        guard panel.runModal() == .OK, let source = panel.url else { return }
        do {
            let name = try AvatarCharacterLibrary.importFolder(source)
            refreshAvatarCharacters()
            selectAvatarCharacter(name)
        } catch {
            notice = L("キャラ素材を読み込めませんでした。", "Could not import the 2D character.") + "\n" + error.localizedDescription
        }
    }

    /// 使うキャラ素材を選ぶ。部品は、素材のはじめの組み合わせにする
    func selectAvatarCharacter(_ name: String?) {
        beginUndoStep()
        var avatar = manifest.avatar
        avatar.kind = .character
        avatar.character = name
        avatar.parts = AvatarCharacterLibrary.character(named: name)?.defaultParts ?? [:]
        avatar.talkingBody = nil
        avatar.moodParts = [:]
        avatar.stamp = Date().timeIntervalSinceReferenceDate
        manifest.avatar = avatar
    }

    /// 素材に付いているセット（部品の組み合わせ）を当てる
    func applyAvatarPreset(_ id: String) {
        guard let character = avatarCharacter, let preset = character.presets.first(where: { $0.id == id }) else { return }
        beginUndoStep()
        manifest.avatar.parts = character.applying(preset, to: manifest.avatar.parts)
    }

    /// いまの部品の組み合わせに当たるセットの名前。当たるものが無ければ nil
    var avatarPresetID: String? {
        guard let character = avatarCharacter else { return nil }
        let parts = manifest.avatar.parts
        return character.presets.first { character.applying($0, to: parts) == parts }?.id
    }

    /// 素材置き場を Finder で開く。素材の削除は、利用者が Finder で行う
    func revealAvatarCharacters() {
        let folder = AvatarCharacterLibrary.directory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let character = avatarCharacter {
            NSWorkspace.shared.activateFileViewerSelecting([character.directory])
        } else {
            NSWorkspace.shared.open(folder)
        }
    }

    // MARK: - 選択

    func clearSelection() {
        selectedItemID = nil
        selectedZoomID = nil
        selectedCaptionID = nil
    }

    func selectZoom(_ id: UUID) {
        selectedItemID = nil
        selectedCaptionID = nil
        selectedZoomID = id
    }

    func selectCaption(_ id: UUID) {
        selectedItemID = nil
        selectedZoomID = nil
        selectedCaptionID = id
    }

    var hasSelection: Bool {
        selectedItemID != nil || selectedZoomID != nil || selectedCaptionID != nil
    }

    /// Delete / Backspace。選択中のものを削除する。
    /// クリップは同じ長さの空白になり、空白は取り除かれて後ろが前に詰まる
    func deleteSelection() {
        if let id = selectedItemID {
            beginUndoStep()
            if manifest.deleteTimelineItem(id) {
                selectedItemID = nil
                if currentTime > duration { seek(to: duration) }
            } else {
                notice = L("最後のクリップは削除できません。", "The last remaining clip cannot be deleted.")
            }
        } else if selectedZoomID != nil {
            deleteSelectedZoom()
        } else if let id = selectedCaptionID {
            deleteCaption(id)
        }
    }

    // MARK: - 映像トラック（クリップと空白）

    var selectedItem: TimelineItem? {
        guard let id = selectedItemID else { return nil }
        return manifest.timeline.first { $0.id == id }
    }

    /// レーザーツール。タイムライン上のその時刻で、クリップを分割する
    func split(at time: Double) {
        beginUndoStep()
        guard manifest.splitTimeline(at: time) else { return }
        clearSelection()
    }

    /// 選択ツール。タイムライン上のその時刻にあるクリップ・空白を選ぶ。選択中のものをもう一度クリックすると解除する
    func selectItem(at time: Double) {
        let id = manifest.timelineItem(at: time)?.item.id
        let toggledOff = id == selectedItemID
        clearSelection()
        if !toggledOff { selectedItemID = id }
    }

    /// 選択中のクリップの再生速度を変える。再生位置は、同じ場面にとどめる
    func setSelectedRate(_ rate: Double) {
        guard let item = selectedItem, item.isClip, item.rate != rate else { return }
        let source = sourceTime
        let insideClip = timeMap.visibleSource(output: currentTime) != nil
        beginUndoStep()
        manifest.setTimelineRate(rate, for: item.id)
        if insideClip { seek(toSource: source) }
    }

    // MARK: - ズーム

    var selectedZoomIndex: Int? {
        manifest.zoom.segments.firstIndex { $0.id == selectedZoomID }
    }

    /// タイムライン上のその時刻に、ズームを追加する
    func addZoom(at time: Double) {
        let limit = sourceDuration
        let start = min(max(0, timeMap.source(output: time)), max(0, limit - 0.5))
        let end = min(limit, start + 3)
        let cursor = events.cursorPosition(at: start)
        let cx = min(max(cursor?.x ?? 0.5, 0), 1)
        let cy = min(max(cursor?.y ?? 0.5, 0), 1)
        let segment = ZoomSegment(start: start, end: end, scale: manifest.zoom.auto.scale, centerX: cx, centerY: cy, auto: false)
        beginUndoStep()
        manifest.zoom.segments.append(segment)
        manifest.zoom.segments.sort { $0.start < $1.start }
        selectZoom(segment.id)
    }

    func deleteSelectedZoom() {
        guard let id = selectedZoomID else { return }
        beginUndoStep()
        manifest.zoom.segments.removeAll { $0.id == id }
        selectedZoomID = nil
    }

    /// 自動ズームを作り直す。手で作った区間は残し、それと重なる自動区間は捨てる
    func regenerateAutoZoom() {
        let manual = manifest.zoom.segments.filter { !$0.auto }
        let generated = AutoZoom.generate(events: events, duration: sourceDuration, params: manifest.zoom.auto, transition: manifest.zoom.transition)
            .filter { g in !manual.contains { $0.start < g.end && g.start < $0.end } }
        beginUndoStep()
        manifest.zoom.segments = (manual + generated).sorted { $0.start < $1.start }
        if let id = selectedZoomID, !manifest.zoom.segments.contains(where: { $0.id == id }) { selectedZoomID = nil }
    }

    func clearZoom() {
        beginUndoStep()
        manifest.zoom.segments = []
        selectedZoomID = nil
    }

    /// プレビュー上の位置（左上原点・0...1）を、選択中のズームの中心にする
    func setZoomCenter(previewFraction p: CGPoint) {
        guard let index = selectedZoomIndex else { return }
        let layout = FrameLayout(canvas: previewCanvas, source: manifest.media.size, settings: manifest.canvas)
        let crop = box.state.zoom.state(at: sourceTime).cropRect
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

    var selectedCaptionIndex: Int? {
        manifest.captions.segments.firstIndex { $0.id == selectedCaptionID }
    }

    /// タイムライン上のその時刻に、字幕を追加する
    func addCaption(at time: Double) {
        let limit = sourceDuration
        let start = min(max(0, timeMap.source(output: time)), max(0, limit - 0.5))
        let caption = CaptionSegment(start: start, end: min(limit, start + 2), text: L("字幕", "Caption"))
        beginUndoStep()
        manifest.captions.segments.append(caption)
        manifest.captions.segments.sort { $0.start < $1.start }
        manifest.captions.enabled = true
        selectCaption(caption.id)
    }

    func deleteCaption(_ id: UUID) {
        beginUndoStep()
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

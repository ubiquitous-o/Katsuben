import SwiftUI

/// 右側の設定パネル
struct InspectorView: View {
    @ObservedObject var model: EditorModel
    @State private var tab: Tab = .look

    enum Tab: String, CaseIterable {
        case look = "背景"
        case zoom = "ズーム"
        case input = "入力"
        case camera = "ワイプ"
        case captions = "字幕"
        case voice = "音声"
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            Group {
                switch tab {
                case .look: lookTab
                case .zoom: zoomTab
                case .input: inputTab
                case .camera: cameraTab
                case .captions: captionsTab
                case .voice: voiceTab
                }
            }
            .formStyle(.grouped)
        }
        .onChange(of: model.selectedZoomID) { _, new in
            if new != nil { tab = .zoom }
        }
        .onChange(of: model.selectedCaptionID) { _, new in
            if new != nil { tab = .captions }
        }
    }

    // MARK: 背景

    private static let gradients: [(RGBA, RGBA)] = [
        (RGBA(0.36, 0.30, 0.90), RGBA(0.95, 0.45, 0.60)),
        (RGBA(0.10, 0.55, 0.95), RGBA(0.35, 0.90, 0.80)),
        (RGBA(0.98, 0.60, 0.25), RGBA(0.95, 0.30, 0.45)),
        (RGBA(0.15, 0.75, 0.50), RGBA(0.85, 0.95, 0.45)),
        (RGBA(0.12, 0.13, 0.18), RGBA(0.30, 0.32, 0.42)),
        (RGBA(0.93, 0.93, 0.95), RGBA(0.78, 0.80, 0.86)),
    ]

    private var lookTab: some View {
        Form {
            Section("キャンバス") {
                Picker("縦横比", selection: $model.manifest.canvas.aspect) {
                    ForEach(CanvasAspect.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                SliderRow(title: "余白", value: $model.manifest.canvas.padding, range: 0...0.2, format: percent)
                SliderRow(title: "角の丸み", value: $model.manifest.canvas.cornerRadius, range: 0...0.08, format: percent)
                SliderRow(title: "影", value: $model.manifest.canvas.shadow, range: 0...1, format: percent)
            }
            Section("背景") {
                Picker("種類", selection: $model.manifest.canvas.background) {
                    ForEach(BackgroundKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack(spacing: 8) {
                    ForEach(Array(Self.gradients.enumerated()), id: \.offset) { _, pair in
                        Button {
                            model.manifest.canvas.colorA = pair.0
                            model.manifest.canvas.colorB = pair.1
                        } label: {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(LinearGradient(colors: [pair.0.color, pair.1.color], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 30, height: 30)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                ColorPicker(model.manifest.canvas.background == .gradient ? "色（左上）" : "色", selection: $model.manifest.canvas.colorA.color, supportsOpacity: false)
                if model.manifest.canvas.background == .gradient {
                    ColorPicker("色（右下）", selection: $model.manifest.canvas.colorB.color, supportsOpacity: false)
                }
            }
        }
    }

    // MARK: ズーム

    private var zoomTab: some View {
        Form {
            if let index = model.selectedZoomIndex {
                Section("選択中のズーム") {
                    SliderRow(title: "倍率", value: $model.manifest.zoom.segments[index].scale, range: 1.1...5) { String(format: "×%.1f", $0) }
                    SliderRow(title: "中心（横）", value: $model.manifest.zoom.segments[index].centerX, range: 0...1, format: percent)
                    SliderRow(title: "中心（縦）", value: $model.manifest.zoom.segments[index].centerY, range: 0...1, format: percent)
                    LabeledContent("区間") {
                        Text("\(timecode(model.manifest.zoom.segments[index].start)) – \(timecode(model.manifest.zoom.segments[index].end))")
                            .monospacedDigit()
                    }
                    Text("プレビュー上をクリックすると、そこが中心になる。区間はタイムラインでドラッグ")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("このズームを削除", role: .destructive) { model.deleteSelectedZoom() }
                }
            } else {
                Section {
                    Text("タイムラインのズームを選ぶと、倍率と中心を変えられる。ズームの行をダブルクリックすると追加できる")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("動き") {
                SliderRow(title: "出入りの時間", value: $model.manifest.zoom.transition, range: 0.15...1.5) { String(format: "%.2f秒", $0) }
            }
            Section("自動ズーム") {
                Text("カーソルが同じ場所にとどまった区間を見つけて、そこへズームする")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                SliderRow(title: "とどまる時間", value: $model.manifest.zoom.auto.dwell, range: 0.5...5) { String(format: "%.1f秒", $0) }
                SliderRow(title: "範囲の広さ", value: $model.manifest.zoom.auto.radius, range: 0.02...0.2, format: percent)
                SliderRow(title: "倍率", value: $model.manifest.zoom.auto.scale, range: 1.2...4) { String(format: "×%.1f", $0) }
                HStack {
                    Button("自動ズームを作り直す") { model.regenerateAutoZoom() }
                    Spacer()
                    Button("すべて消す", role: .destructive) { model.clearZoom() }
                }
                if model.events.mouse.isEmpty {
                    Text("この録画にはマウスの記録が無い")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    // MARK: 入力（クリック・キー）

    private var inputTab: some View {
        Form {
            Section("クリック") {
                Toggle("クリックを波紋で見せる", isOn: $model.manifest.cursor.showClicks)
                if model.manifest.cursor.showClicks {
                    ColorPicker("色", selection: $model.manifest.cursor.clickColor.color, supportsOpacity: false)
                    SliderRow(title: "大きさ", value: $model.manifest.cursor.clickSize, range: 0.015...0.12, format: percent)
                }
                LabeledContent("記録されたクリック", value: "\(model.events.clicks.count) 回")
            }
            Section("カーソル") {
                Toggle("カーソルの位置を光らせる", isOn: $model.manifest.cursor.highlight)
                if model.manifest.cursor.highlight {
                    ColorPicker("色", selection: $model.manifest.cursor.highlightColor.color, supportsOpacity: true)
                    SliderRow(title: "大きさ", value: $model.manifest.cursor.highlightSize, range: 0.01...0.1, format: percent)
                }
            }
            Section("キー入力") {
                Toggle("押したキーを表示する", isOn: $model.manifest.keys.enabled)
                if model.manifest.keys.enabled {
                    Picker("表示するキー", selection: $model.manifest.keys.mode) {
                        ForEach(KeyDisplayMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("位置", selection: $model.manifest.keys.anchor) {
                        ForEach(OverlayAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    SliderRow(title: "大きさ", value: $model.manifest.keys.size, range: 0.02...0.08, format: percent)
                    SliderRow(title: "表示時間", value: $model.manifest.keys.hold, range: 0.5...4) { String(format: "%.1f秒", $0) }
                }
                LabeledContent("記録されたキー", value: "\(model.events.keys.count) 回")
                if model.events.keys.isEmpty {
                    Text("キーが記録されていない。録画時に「キー入力」を記録する設定と、入力監視の許可が必要")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: ワイプ

    private var cameraTab: some View {
        Form {
            if model.hasCamera {
                Section("カメラのワイプ") {
                    Toggle("顔を表示する", isOn: $model.manifest.camera.enabled)
                    if model.manifest.camera.enabled {
                        Picker("形", selection: $model.manifest.camera.shape) {
                            ForEach(WipeShape.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        let cutout = model.manifest.camera.shape == .cutout
                        if cutout {
                            Text("人物の形に切り抜いて、背景を消す。下の位置では画面の下端に付く")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Picker("位置", selection: $model.manifest.camera.anchor) {
                            ForEach(OverlayAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        SliderRow(title: cutout ? "高さ" : "大きさ", value: $model.manifest.camera.size, range: 0.1...(cutout ? 0.9 : 0.6), format: percent)
                        SliderRow(title: "端からの距離", value: $model.manifest.camera.margin, range: 0...0.15, format: percent)
                        Toggle("左右を反転（鏡）", isOn: $model.manifest.camera.mirrored)
                        SliderRow(title: cutout ? "ふちどり" : "枠線", value: $model.manifest.camera.border, range: 0...0.02) { String(format: "%.1f%%", $0 * 100) }
                        ColorPicker(cutout ? "ふちどりの色" : "枠線の色", selection: $model.manifest.camera.borderColor.color, supportsOpacity: false)
                    }
                }
            } else {
                Section {
                    Text("この録画にはカメラの映像が無い。録画前の画面でカメラを選ぶと、顔のワイプを入れられる")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("アバター") {
                Text("顔の動きに合わせて動くアバターは、これから作る。カメラ映像は録画ごとに残してあるので、後からアバターに差し替えられる")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 字幕

    private var captionsTab: some View {
        Form {
            Section("文字起こし") {
                Picker("モデル", selection: $model.manifest.captions.model) {
                    ForEach(TranscribeModel.all) { Text($0.label).tag($0.id) }
                }
                Picker("言語", selection: $model.manifest.captions.language) {
                    Text("日本語").tag("ja")
                    Text("英語").tag("en")
                    Text("自動判定").tag("auto")
                }
                HStack {
                    Button(model.manifest.captions.segments.isEmpty ? "文字起こしする" : "文字起こしをやり直す") {
                        model.transcribe()
                    }
                    .disabled(model.busy != nil)
                    Spacer()
                    Button("SRT を保存…") { model.exportSRT() }
                        .disabled(model.manifest.captions.segments.isEmpty)
                }
                Text("Mac の中だけで処理する。初回はモデルのダウンロードと準備に時間がかかる")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("見た目") {
                Toggle("字幕を映像に入れる", isOn: $model.manifest.captions.enabled)
                SliderRow(title: "文字の大きさ", value: $model.manifest.captions.size, range: 0.02...0.09, format: percent)
                SliderRow(title: "下からの位置", value: $model.manifest.captions.bottomMargin, range: 0.01...0.4, format: percent)
                ColorPicker("文字の色", selection: $model.manifest.captions.textColor.color, supportsOpacity: false)
                ColorPicker("背景", selection: $model.manifest.captions.backgroundColor.color, supportsOpacity: true)
            }
            Section("字幕（\(model.manifest.captions.segments.count)）") {
                ForEach($model.manifest.captions.segments) { $caption in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button(timecode(caption.start)) {
                            model.selectedCaptionID = caption.id
                            model.seek(to: caption.start + 0.01)
                        }
                        .buttonStyle(.plain)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(model.selectedCaptionID == caption.id ? Color.accentColor : .secondary)
                        TextField("", text: $caption.text, axis: .vertical)
                            .textFieldStyle(.plain)
                            .labelsHidden()
                        Button {
                            model.deleteCaption(caption.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("この字幕を消す")
                    }
                }
            }
        }
    }

    // MARK: 音声

    private var voiceTab: some View {
        Form {
            Section("音量") {
                if model.hasMic {
                    SliderRow(title: "マイク", value: $model.manifest.audio.micVolume, range: 0...2, format: percent)
                }
                if model.manifest.media.hasSystemAudio {
                    SliderRow(title: "Mac の音", value: $model.manifest.audio.systemVolume, range: 0...2, format: percent)
                }
                if !model.hasMic, !model.manifest.media.hasSystemAudio {
                    Text("この録画には音声が無い").foregroundStyle(.secondary)
                }
            }
            Section("しゃべる声") {
                Picker("声", selection: $model.manifest.voice.mode) {
                    ForEach(VoiceMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("キャラクターの声は、字幕の文面を読み上げて作り、自分の声と入れ替える")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("キャラクターの声") {
                Picker("エンジン", selection: $model.manifest.voice.engine) {
                    ForEach(VoiceEngineKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                switch model.manifest.voice.engine {
                case .voicevox:
                    if model.voicevoxSpeakers.isEmpty {
                        LabeledContent("キャラクター", value: model.manifest.voice.voicevoxSpeakerName)
                    } else {
                        Picker("キャラクター", selection: Binding(
                            get: { String(model.manifest.voice.voicevoxSpeaker) },
                            set: { id in
                                model.manifest.voice.voicevoxSpeaker = Int(id) ?? 3
                                model.manifest.voice.voicevoxSpeakerName = model.voicevoxSpeakers.first { $0.id == id }?.name ?? ""
                            }
                        )) {
                            ForEach(model.voicevoxSpeakers) { Text($0.name).tag($0.id) }
                        }
                    }
                    Button("VOICEVOX からキャラクター一覧を取得") { model.loadVoicevoxSpeakers() }
                    Text("VOICEVOX アプリを別に入れて、起動しておくと使える（無料・Mac 内で動く）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SliderRow(title: "話す速さ", value: $model.manifest.voice.speed, range: 0.6...1.8) { String(format: "×%.2f", $0) }
                case .qwen:
                    Picker("声", selection: $model.manifest.voice.qwenSpeaker) {
                        ForEach(VoiceSynth.qwenSpeakers()) { Text($0.name).tag($0.id) }
                    }
                    Text("Mac の中で動く AI 音声。初回にモデル（約 1GB）をダウンロードする。作成には少し時間がかかる")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                SliderRow(title: "音量", value: $model.manifest.voice.volume, range: 0...2, format: percent)
                HStack {
                    Button(model.manifest.voice.clips.isEmpty ? "声を作る" : "声を作り直す") { model.generateVoices() }
                        .disabled(model.busy != nil || model.manifest.captions.segments.isEmpty)
                    Spacer()
                    if model.manifest.captions.segments.isEmpty {
                        Text("先に字幕が必要").font(.caption).foregroundStyle(.secondary)
                    } else if !model.manifest.voice.clips.isEmpty, model.staleVoiceCount > 0 {
                        Text("未反映 \(model.staleVoiceCount) 件").font(.caption).foregroundStyle(.orange)
                    } else if !model.manifest.voice.clips.isEmpty {
                        Text("作成済み \(model.manifest.voice.clips.count) 件").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("この声の利用条件") {
                VoiceTermsBox(terms: model.manifest.voice.terms)
                if model.manifest.voice.engine == .voicevox {
                    Button("このキャラクターの利用規約を見る") { model.showVoicevoxPolicy() }
                }
            }
            Section("動画の中のクレジット") {
                CreditControls(model: model)
            }
        }
        .sheet(item: $model.policyText) { PolicySheet(policy: $0) }
    }
}

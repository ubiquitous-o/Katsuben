import SwiftUI

/// 右側の設定パネル
struct InspectorView: View {
    @ObservedObject var model: EditorModel
    @State private var tab: Tab

    init(model: EditorModel, tab: Tab = .look) {
        self.model = model
        _tab = State(initialValue: tab)
    }

    enum Tab: CaseIterable {
        case look, zoom, input, camera, captions, voice

        var label: String {
            switch self {
            case .look: L("背景", "Canvas")
            case .zoom: L("ズーム", "Zoom")
            case .input: L("入力", "Input")
            case .camera: L("カメラ", "Camera")
            case .captions: L("字幕", "Captions")
            case .voice: L("音声", "Audio")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.label).tag($0) }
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
            Section(L("キャンバス", "Canvas")) {
                Picker(L("アスペクト比", "Aspect Ratio"), selection: $model.manifest.canvas.aspect) {
                    ForEach(CanvasAspect.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                SliderRow(title: L("余白", "Padding"), value: $model.manifest.canvas.padding, range: 0...0.2, format: percent)
                SliderRow(title: L("角丸", "Corner Radius"), value: $model.manifest.canvas.cornerRadius, range: 0...0.08, format: percent)
                SliderRow(title: L("シャドウ", "Shadow"), value: $model.manifest.canvas.shadow, range: 0...1, format: percent)
            }
            Section(L("背景", "Background")) {
                Picker(L("種類", "Type"), selection: $model.manifest.canvas.background) {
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
                ColorPicker(model.manifest.canvas.background == .gradient ? L("開始色", "Start Color") : L("色", "Color"), selection: $model.manifest.canvas.colorA.color, supportsOpacity: false)
                if model.manifest.canvas.background == .gradient {
                    ColorPicker(L("終了色", "End Color"), selection: $model.manifest.canvas.colorB.color, supportsOpacity: false)
                }
            }
        }
    }

    // MARK: ズーム

    private var zoomTab: some View {
        Form {
            if let index = model.selectedZoomIndex {
                Section(L("選択中のズーム", "Selected Zoom")) {
                    SliderRow(title: L("倍率", "Scale"), value: $model.manifest.zoom.segments[index].scale, range: 1.1...5) { String(format: "×%.1f", $0) }
                    // カーソルの記録が無いプロジェクト（読み込んだ動画など）では、追従できない。切り替えを出さない
                    if model.hasCursorRecord {
                        Toggle(L("カーソルに追従", "Follow Cursor"), isOn: Binding(
                            get: { model.manifest.zoom.segments[index].follow },
                            set: { model.setZoomFollow($0) }
                        ))
                    }
                    if !model.hasCursorRecord || !model.manifest.zoom.segments[index].follow {
                        SliderRow(title: L("中心 X", "Center X"), value: $model.manifest.zoom.segments[index].centerX, range: 0...1, format: percent)
                        SliderRow(title: L("中心 Y", "Center Y"), value: $model.manifest.zoom.segments[index].centerY, range: 0...1, format: percent)
                    }
                    LabeledContent(L("範囲", "Range")) {
                        Text("\(timecode(model.timeMap.output(source: model.manifest.zoom.segments[index].start))) – \(timecode(model.timeMap.output(source: model.manifest.zoom.segments[index].end)))")
                            .monospacedDigit()
                    }
                    Text(model.hasCursorRecord && model.manifest.zoom.segments[index].follow
                        ? L("ズーム中、表示範囲がカーソルの動きに追従します。プレビューをクリックすると、追従をやめて、その位置を中心に固定します。範囲は、タイムラインでブロックの両端をドラッグして変更します。", "While zoomed, the view follows the cursor. Click the preview to stop following and fix the center at that position. To change the range, drag either edge of the block in the timeline.")
                        : L("プレビューをクリックして中心を指定します。範囲は、タイムラインでブロックの両端をドラッグして変更します。", "Click the preview to set the center. To change the range, drag either edge of the block in the timeline."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(L("ズームを削除", "Delete Zoom"), role: .destructive) { model.deleteSelectedZoom() }
                }
            } else {
                Section {
                    Text(L("タイムラインでズームを選択すると、倍率と中心を変更できます。ズームトラックをダブルクリックすると追加できます。", "Select a zoom in the timeline to change its scale and center. Double-click the zoom track to add one."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section(L("トランジション", "Transition")) {
                SliderRow(title: L("所要時間", "Duration"), value: $model.manifest.zoom.transition, range: 0.15...1.5) { String(format: L("%.2f 秒", "%.2f s"), $0) }
            }
            if model.lacksInputRecord {
                Section(L("自動ズーム", "Auto Zoom")) {
                    Text(L("読み込んだ動画には、マウスの記録がありません。自動ズームと、カーソルへの追従は使用できません。ズームは、ズームトラックをダブルクリックして追加します。", "Imported videos have no mouse data, so Auto Zoom and Follow Cursor are not available. To add a zoom, double-click the zoom track."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(L("すべて削除", "Delete All"), role: .destructive) { model.clearZoom() }
                        .disabled(model.manifest.zoom.segments.isEmpty)
                }
            } else {
                Section(L("自動ズーム", "Auto Zoom")) {
                    Text(L("クリックした位置と、カーソルを小さく回したり振ったりして示した位置に、ズームを追加します。変更は「自動ズームを再生成」で反映されます。", "Adds zooms where you click and where you point by circling or shaking the cursor. Use Regenerate Auto Zoom to apply changes."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(L("クリックした位置", "Where You Click"), isOn: $model.manifest.zoom.auto.onClick)
                    Toggle(L("カーソルで示した位置", "Where You Point with the Cursor"), isOn: $model.manifest.zoom.auto.onWiggle)
                    SliderRow(title: L("保持時間", "Hold Time"), value: $model.manifest.zoom.auto.hold, range: 0.5...5) { String(format: L("%.1f 秒", "%.1f s"), $0) }
                    SliderRow(title: L("倍率", "Scale"), value: $model.manifest.zoom.auto.scale, range: 1.2...4) { String(format: "×%.1f", $0) }
                    HStack {
                        Button(L("自動ズームを再生成", "Regenerate Auto Zoom")) { model.regenerateAutoZoom() }
                        Spacer()
                        Button(L("すべて削除", "Delete All"), role: .destructive) { model.clearZoom() }
                    }
                    if model.events.mouse.isEmpty {
                        Text(L("この録画にはマウスの記録がありません。", "This recording has no mouse data."))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    // MARK: 入力（クリック・キー）

    @ViewBuilder
    private var inputTab: some View {
        if model.lacksInputRecord {
            Form {
                Section {
                    Text(L("読み込んだ動画には、マウス・キー入力の記録がありません。クリックエフェクト、カーソルのハイライト、マウス操作の表示、キー入力の表示は使用できません。", "Imported videos have no mouse or keystroke data, so the click effect, cursor highlight, mouse actions, and keystrokes cannot be shown."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            recordedInputTab
        }
    }

    private var recordedInputTab: some View {
        Form {
            Section(L("クリック", "Clicks")) {
                Toggle(L("クリックエフェクトを表示", "Show Click Effect"), isOn: $model.manifest.cursor.showClicks)
                if model.manifest.cursor.showClicks {
                    ColorPicker(L("色", "Color"), selection: $model.manifest.cursor.clickColor.color, supportsOpacity: false)
                    SliderRow(title: L("サイズ", "Size"), value: $model.manifest.cursor.clickSize, range: 0.015...0.12, format: percent)
                }
                LabeledContent(L("クリックの記録数", "Recorded Clicks"), value: "\(model.events.clicks.count)")
            }
            Section(L("カーソル", "Cursor")) {
                Toggle(L("カーソルをハイライト", "Highlight Cursor"), isOn: $model.manifest.cursor.highlight)
                if model.manifest.cursor.highlight {
                    ColorPicker(L("色", "Color"), selection: $model.manifest.cursor.highlightColor.color, supportsOpacity: true)
                    SliderRow(title: L("サイズ", "Size"), value: $model.manifest.cursor.highlightSize, range: 0.01...0.1, format: percent)
                }
            }
            Section(L("マウス・ゲームコントローラーの操作", "Mouse and Game Controller Actions")) {
                Toggle(L("操作を表示", "Show Actions"), isOn: $model.manifest.mouse.enabled)
                if model.manifest.mouse.enabled {
                    Picker(L("機器", "Device"), selection: $model.manifest.mouse.device) {
                        ForEach(PointerDevice.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker(L("位置", "Position"), selection: $model.manifest.mouse.anchor) {
                        ForEach(MouseOverlaySettings.anchors, id: \.self) { Text($0.label).tag($0) }
                    }
                    SliderRow(title: L("サイズ", "Size"), value: $model.manifest.mouse.size, range: 0.06...0.22, format: percent)
                    ColorPicker(L("色", "Color"), selection: $model.manifest.mouse.color.color, supportsOpacity: false)
                }
                switch model.manifest.mouse.device {
                case .mouse:
                    Text(L("画面の隅にマウスの図を表示し、押したボタン、スクロール、ピンチをその図で示します。", "Shows a mouse figure in a corner of the frame and indicates pressed buttons, scrolling, and pinching on it."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LabeledContent(L("スクロールの記録数", "Recorded Scrolls"), value: "\(model.events.scrolls.count)")
                case .gamepad:
                    Text(L("画面の隅にゲームコントローラーの図を表示し、押したボタン、スティックの傾き、トリガーの押し込みをその図で示します。", "Shows a game controller figure in a corner of the frame and indicates pressed buttons, stick movement, and trigger pressure on it."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.events.gamepad.isEmpty {
                        Text(L("この録画には、ゲームコントローラーの操作の記録がありません。録画中に接続していたコントローラーの操作が記録されます。", "This recording has no game controller data. Actions on a controller connected during recording are recorded."))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            Section(L("キー入力", "Keystrokes")) {
                Toggle(L("キー入力を表示", "Show Keystrokes"), isOn: $model.manifest.keys.enabled)
                if model.manifest.keys.enabled {
                    Picker(L("表示対象", "Keys to Show"), selection: $model.manifest.keys.mode) {
                        ForEach(KeyDisplayMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker(L("位置", "Position"), selection: $model.manifest.keys.anchor) {
                        ForEach(OverlayAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    SliderRow(title: L("サイズ", "Size"), value: $model.manifest.keys.size, range: 0.02...0.08, format: percent)
                    SliderRow(title: L("表示時間", "Display Time"), value: $model.manifest.keys.hold, range: 0.5...4) { String(format: L("%.1f 秒", "%.1f s"), $0) }
                }
                LabeledContent(L("キー入力の記録数", "Recorded Keystrokes"), value: "\(model.events.keys.count)")
                if model.events.keys.isEmpty {
                    Text(L("キー入力が記録されていません。録画時の「キー入力」の設定と、入力監視の許可を確認してください。", "No keystrokes were recorded. Check the Keystrokes setting on the recording screen and the Input Monitoring permission."))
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
                Section(L("カメラ映像", "Camera Overlay")) {
                    Toggle(L("カメラ映像を表示", "Show Camera"), isOn: $model.manifest.camera.enabled)
                    if model.manifest.avatar.enabled {
                        Text(L("アバターの表示中は、カメラ映像は表示されません。", "The camera is not shown while the avatar is shown."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if model.manifest.camera.enabled {
                        Picker(L("形状", "Shape"), selection: $model.manifest.camera.shape) {
                            ForEach(WipeShape.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        let cutout = model.manifest.camera.shape == .cutout
                        if cutout {
                            Text(L("人物を切り抜き、背景を除去します。位置と高さは人物の検出範囲を基準にします。下側の位置では画面の下端に揃います。", "Cuts out the person and removes the background. Position and height are based on the detected person area. Bottom positions align to the bottom edge of the frame."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if model.isMeasuringPerson {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text(L("人物範囲を検出中…", "Detecting person area…")).font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                Button(L("人物範囲を再検出", "Redetect Person Area")) { model.measurePersonBox(force: true) }
                                    .controlSize(.small)
                                    .help(L("録画全体から人物の範囲を検出し、切り抜きの位置とサイズの基準にします", "Detects the person area across the recording and uses it as the basis for cutout position and size"))
                            }
                        }
                        if !cutout {
                            Picker(L("背景", "Background"), selection: Binding(get: { model.manifest.camera.backdropKind }, set: { model.manifest.camera.backdrop = $0 })) {
                                ForEach(CameraBackdrop.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .help(L("人物を検出し、人物の後ろに映すものを選択します", "Detects the person and chooses what is shown behind them"))
                            if model.manifest.camera.backdropKind == .image {
                                LabeledContent(L("背景画像", "Background Image")) {
                                    HStack(spacing: 8) {
                                        if model.manifest.camera.backdropFile == nil {
                                            Text(L("未選択", "None Selected")).foregroundStyle(.secondary)
                                        }
                                        Button(L("画像を選択…", "Choose Image…")) { model.chooseCameraBackdrop() }
                                            .controlSize(.small)
                                    }
                                }
                            }
                            Toggle(L("背景をぼかす", "Blur Background"), isOn: Binding(
                                get: { model.manifest.camera.backdropBlurAmount > 0.001 },
                                set: { model.manifest.camera.backdropBlur = $0 ? 0.5 : 0 }
                            ))
                            if model.manifest.camera.backdropBlurAmount > 0.001 {
                                SliderRow(title: L("ぼかしの強さ", "Blur Amount"), value: Binding(
                                    get: { model.manifest.camera.backdropBlurAmount },
                                    set: { model.manifest.camera.backdropBlur = max(0.05, $0) }
                                ), range: 0.05...1, format: percent)
                            }
                        }
                        Picker(L("位置", "Position"), selection: $model.manifest.camera.anchor) {
                            ForEach(OverlayAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        SliderRow(title: cutout ? L("高さ", "Height") : L("サイズ", "Size"), value: $model.manifest.camera.size, range: 0.1...(cutout ? 0.9 : 0.6), format: percent)
                        SliderRow(title: L("マージン", "Margin"), value: $model.manifest.camera.margin, range: (cutout ? -0.15 : 0)...0.15, format: percent)
                        Toggle(L("左右反転", "Mirror"), isOn: $model.manifest.camera.mirrored)
                        SliderRow(title: cutout ? L("縁取り", "Outline") : L("枠線", "Border"), value: $model.manifest.camera.border, range: 0...0.02) { String(format: "%.1f%%", $0 * 100) }
                        ColorPicker(cutout ? L("縁取りの色", "Outline Color") : L("枠線の色", "Border Color"), selection: $model.manifest.camera.borderColor.color, supportsOpacity: false)
                    }
                }
            } else {
                Section {
                    Text(model.manifest.media.isImported
                        ? L("読み込んだ動画には、カメラ映像がありません。", "Imported videos have no camera video.")
                        : L("この録画にはカメラ映像がありません。録画画面でカメラを選択すると、カメラ映像を追加できます。", "This recording has no camera video. Select a camera on the recording screen to add a camera overlay."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            avatarSection
        }
    }

    // MARK: アバター

    private var avatarSection: some View {
        Section(L("アバター", "Avatar")) {
            Toggle(L("アバターを表示", "Show Avatar"), isOn: $model.manifest.avatar.enabled)
            Text(L("カメラ映像の代わりに、音声に合わせて口が動くキャラクターを表示します。カメラ映像のない録画でも使用できます。", "Shows a character whose mouth moves with the audio in place of the camera. Also available for recordings without camera video."))
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.manifest.avatar.enabled {
                Picker(L("種類", "Type"), selection: $model.manifest.avatar.kind) {
                    ForEach(AvatarKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                switch model.manifest.avatar.kind {
                case .character:
                    avatarCharacterRows
                    Toggle(L("左右反転", "Mirror"), isOn: $model.manifest.avatar.mirrored)
                case .vrm:
                    LabeledContent(L("モデル", "Model")) {
                        HStack(spacing: 8) {
                            if model.manifest.avatar.model != nil || model.manifest.avatar.sample != nil {
                                Button {
                                    model.clearAvatarModel()
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .help(L("モデルを解除", "Remove Model"))
                            }
                            // ファイルを選ぶか、アプリに入っているサンプルを使うかを、ここで選ぶ
                            Menu(avatarModelChoice) {
                                Button(L("ファイルを選択…", "Choose File…")) { model.chooseAvatarModel() }
                                if !model.avatarModelNames.isEmpty {
                                    Section(L("読み込み済みのモデルを使用", "Use an Imported Model")) {
                                        ForEach(model.avatarModelNames, id: \.self) { name in
                                            Button(name) { model.useAvatarModel(named: name) }
                                        }
                                    }
                                }
                                if !AvatarSample.available.isEmpty {
                                    Section(L("サンプルを使用", "Use a Sample")) {
                                        ForEach(AvatarSample.available) { sample in
                                            Button("\(sample.name)（\(sample.author)）") { model.useAvatarSample(sample) }
                                        }
                                    }
                                }
                            }
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                    .onAppear { model.refreshAvatarModels() }
                    if model.isLoadingAvatarModel {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L("モデルを読み込み中…", "Loading model…")).font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let error = model.avatarModelError {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    } else if let info = model.avatarModelInfo {
                        avatarModelTerms(info)
                    }
                    SliderRow(title: L("表示範囲", "Framing"), value: $model.manifest.avatar.zoom, range: 0...1) { zoom in
                        switch zoom {
                        case ..<0.03: L("全身", "Full Body")
                        case 0.97...: L("顔", "Face")
                        default: String(format: "%d%%", Int((zoom * 100).rounded()))
                        }
                    }
                    Text(L("左で全身、右で顔に寄ります。プレビュー上のモデルをドラッグすると、向きを変更できます。", "Left shows the full body; right zooms in on the face. Drag the model in the preview to turn it."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if abs(model.manifest.avatar.yaw) > 0.001 || abs(model.manifest.avatar.pitch) > 0.001 {
                        LabeledContent(L("向き", "Direction")) {
                            HStack(spacing: 8) {
                                Text(String(format: L("左右 %+d° / 上下 %+d°", "Turn %+d° / Tilt %+d°"), Int((model.manifest.avatar.yaw * 180 / .pi).rounded()), Int((model.manifest.avatar.pitch * 180 / .pi).rounded())))
                                    .foregroundStyle(.secondary)
                                Button(L("正面に戻す", "Reset")) { model.resetAvatarModelRotation() }
                                    .controlSize(.small)
                            }
                        }
                    }
                    SliderRow(title: L("ライトの明るさ", "Light Brightness"), value: $model.manifest.avatar.light, range: AvatarSettings.lightRange, format: percent)
                    Text(L("モデルに当てる光の明るさです。白っぽいモデルが白飛びするときは、下げてください。", "The brightness of the light on the model. Lower it when a light-colored model looks washed out."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.manifest.avatarCreditText != nil {
                        CreditControls(model: model, compact: true)
                    }
                    Text(L("3D モデルは、VRM 形式（.vrm）のみ使用できます。音声に合わせて、口・表情・頭・腕・足が動きます。モデルの利用条件は、作者が定めた内容に従ってください。未選択のあいだは、何も表示しません。", "Only 3D models in VRM format (.vrm) are supported. The mouth, expression, head, arms and legs move with the audio. Follow the terms of use set by the model’s author. While no model is selected, nothing is shown."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(L("左右反転", "Mirror"), isOn: $model.manifest.avatar.mirrored)
                }
                Picker(L("位置", "Position"), selection: $model.manifest.avatar.anchor) {
                    ForEach(OverlayAnchor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                SliderRow(title: L("大きさ", "Size"), value: $model.manifest.avatar.size, range: 0.1...0.9, format: percent)
                SliderRow(title: L("左右マージン", "Horizontal Margin"), value: $model.manifest.avatar.marginX, range: -0.15...0.3, format: percent)
                SliderRow(title: L("上下マージン", "Vertical Margin"), value: $model.manifest.avatar.marginY, range: -0.3...0.3, format: percent)
                Picker(L("アニメーション", "Animation"), selection: $model.manifest.avatar.motionMode) {
                    ForEach(AvatarMotionMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                // 手もとの動きのモードは、3D モデルだけ
                if model.manifest.avatar.kind == .vrm {
                    Picker(L("モード", "Mode"), selection: $model.manifest.avatar.activity) {
                        ForEach(AvatarActivity.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    avatarActivityNote
                }
                SliderRow(title: L("口の感度", "Mouth Sensitivity"), value: $model.manifest.avatar.sensitivity, range: 0...1, format: percent)
                if model.manifest.avatar.usesMotionSetting {
                    SliderRow(title: L("体の動きの感度", "Body Sensitivity"), value: $model.manifest.avatar.motion, range: 0...1, format: percent)
                }
                avatarMotionNote
                if model.manifest.avatar.kind == .vrm, model.manifest.avatar.motionMode == .auto {
                    avatarMotionRows
                }
                if model.isMeasuringVoice {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L("音声を解析中…", "Analyzing audio…")).font(.caption).foregroundStyle(.secondary)
                    }
                } else if !model.hasVoiceForAvatar {
                    Text(model.manifest.media.isImported
                        ? L("この動画には音声もキャラクター音声もないため、口は動きません。", "This video has neither audio nor character voice, so the mouth does not move.")
                        : L("この録画にはマイク音声もキャラクター音声もないため、口は動きません。", "This recording has neither microphone audio nor character voice, so the mouth does not move."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// 選んでいるモード（キーボード・ゲームコントローラー）の説明
    @ViewBuilder
    private var avatarActivityNote: some View {
        let activity = model.manifest.avatar.activity
        if activity != .standard {
            let follows = activity == .keyboard && AvatarHandMotion.followsRecord(keys: model.events.keys)
            let lead = activity == .keyboard
                ? L("キーボードを表示し、両手で入力する動きをします。", "Shows a keyboard and types with both hands.")
                : L("ゲームコントローラーを表示し、両手で操作する動きをします。", "Shows a game controller and operates it with both hands.")
            let timing = activity != .keyboard ? ""
                : follows
                ? L("この録画のキー入力の記録に合わせて、入力した時刻に指が動きます。", "The fingers move at the times of the key input recorded in this recording.")
                : L("文字キーの入力の記録がないため、入力し続ける動きになります。", "No character key input was recorded, so the hands type continuously.")
            let scope = L("腕と手は、カメラ映像の内容と「アニメーション」の設定に関係なく、このモードの動きになります。", "The arms and hands follow this mode regardless of the camera video and the Animation setting.")
            Text([lead, timing, scope].filter { !$0.isEmpty }.joined(separator: L("", " ")))
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.manifest.avatar.zoom > AvatarSettings.handsVisibleZoom {
                Text(L("表示範囲が顔に寄っているため、手もとが表示範囲の外になります。「表示範囲」を下げてください。", "The framing is close to the face, so the hands are outside the frame. Lower Framing."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            // 位置と大きさの調整。モードごとに持つ
            LabeledContent(activity == .keyboard ? L("キーボードの調整", "Keyboard Adjustment") : L("ゲームコントローラーの調整", "Game Controller Adjustment")) {
                Button(L("初期値に戻す", "Reset")) { model.resetAvatarPropOffset() }
                    .controlSize(.small)
                    .disabled(model.manifest.avatar.propOffset.isInitial)
            }
            SliderRow(title: L("大きさ", "Size"), value: $model.manifest.avatar.propOffset.size, range: AvatarPropOffset.sizeRange, format: percent)
            // 左右反転しているときは、スライダーの右が画面の右になるように、向きを入れ替える
            let flip: Double = model.manifest.avatar.mirrored ? -1 : 1
            SliderRow(title: L("左右", "Horizontal"), value: Binding(
                get: { model.manifest.avatar.propOffset.x * flip },
                set: { model.manifest.avatar.propOffset.x = $0 * flip }
            ), range: AvatarPropOffset.range, format: signedPercent)
            SliderRow(title: L("上下", "Vertical"), value: $model.manifest.avatar.propOffset.y, range: AvatarPropOffset.range, format: signedPercent)
            SliderRow(title: L("前後", "Distance"), value: $model.manifest.avatar.propOffset.z, range: AvatarPropOffset.range, format: signedPercent)
            Text(L("手は、調整した位置と大きさに合わせて動きます。腕が届かない位置では、手が離れます。体に重なる位置へは移動しません。", "The hands follow the adjusted position and size. Where the arms cannot reach, the hands come off. It does not move to a position that overlaps the body."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 3D モデルの体に付けるアニメーション（アプリに入っているもの）
    @ViewBuilder
    private var avatarMotionRows: some View {
        if model.manifest.avatar.handActivity != .standard {
            Text(L("体のアニメーション：話していないあいだは待機の動き、話しているあいだは、うなずく・首をかしげる・手もとを見る動きを順不同で割り当てます。腕を使う動きと、動画の最後のあいさつは割り当てません。", "Body animations: the idle motion is used while not speaking, and nodding, tilting the head and glancing at the hands are assigned in random order while speaking. Motions that use the arms and the closing greeting are not assigned."))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            avatarStandardMotionRows
        }
    }

    @ViewBuilder
    private var avatarStandardMotionRows: some View {
        Text(L("体のアニメーション：話していないあいだは待機の動き、話しているあいだは会話の動き（うなずく・示す・会話）を順不同で割り当てます。動画の最後には、手を振る動きかおじぎを割り当てます。示す動きでは、画面の内側の手を上げます。", "Body animations: the idle motion is used while not speaking, and the talking motions (nod, present and talk) are assigned in random order while speaking. A wave or a bow is assigned at the end of the video. The presenting motion raises the hand on the inner side of the screen."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// 選んでいるアニメーションの付け方の説明と、カメラ映像の解析の進み具合
    @ViewBuilder
    private var avatarMotionNote: some View {
        let layered = model.manifest.avatar.kind != .vrm
        switch model.manifest.avatar.motionMode {
        case .auto:
            Text(layered
                ? L("声の大きさと抑揚、字幕の言葉（喜び・怒り・悲しみ・驚き・問いかけ）に合わせて、全体が動きます。動きの大きさは、「体の動きの感度」で調整できます。", "The whole figure moves with the loudness and intonation of the voice and with the words in the captions (joy, anger, sorrow, surprise, questions). Adjust the amount of motion with Body Sensitivity.")
                : L("口と表情は、声の大きさと抑揚、字幕の言葉（喜び・怒り・悲しみ・驚き・問いかけ）に合わせて動きます。体は、体のアニメーションで動きます。", "The mouth and expression move with the loudness and intonation of the voice and with the words in the captions (joy, anger, sorrow, surprise, questions). The body moves with the body animations."))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .camera:
            if !model.hasCameraForAvatar {
                Text(L("この録画にはカメラ映像がないため、自動の動きになります。", "This recording has no camera video, so automatic motion is used."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let progress = model.avatarBodyProgress {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("カメラ映像を解析中…（\(Int(progress * 100))%）", "Analyzing camera video… (\(Int(progress * 100))%)")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(layered
                ? L("カメラ映像に映っている人の、口の開き・まばたき・体の傾き・左右の動きを写します。解析はこの Mac の中で行います。顔や体が映っていないあいだは、自動の動きになります。", "Copies the mouth opening, blinking, lean and side-to-side movement of the person in the camera video. The analysis runs on this Mac. While the face or body is not visible, automatic motion is used.")
                : L("カメラ映像に映っている人の、口の開き・まばたき・表情・頭の向き・肩の傾き・腕の動きを写します。解析はこの Mac の中で行います。映っていない部分は、自動の動きになります。", "Copies the mouth opening, blinking, expression, head direction, shoulder lean and arm movement of the person in the camera video. The analysis runs on this Mac. Parts that are not visible use automatic motion."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// キャラ素材の、気分ごとに差し替える目・眉・口
    private func avatarMoodRows(_ character: AvatarCharacter) -> some View {
        DisclosureGroup(L("感情ごとの表情", "Expressions by Emotion")) {
            ForEach(AvatarMood.Kind.allCases, id: \.self) { kind in
                ForEach([AvatarPart.eye, .brow, .mouth].filter { !character.items($0).isEmpty }, id: \.self) { part in
                    Picker("\(kind.label)：\(part.label(ymm4: character.format == .ymm4))", selection: Binding(
                        get: { model.avatarMoodPart(kind, part) },
                        set: { model.setAvatarMoodPart(kind, part, to: $0) }
                    )) {
                        Text(L("変更しない", "Unchanged")).tag(String?.none)
                        ForEach(character.items(part)) { item in
                            Text(item.isAnimated ? L("\(item.id)（動く）", "\(item.id) (animated)") : item.id).tag(String?.some(item.id))
                        }
                    }
                }
            }
            Text(L("字幕の言葉から読み取った気分のあいだだけ、選択した部品に差し替えます。気分は、字幕に含まれる語や記号（「！」「？」）から簡易的に判定します。", "While a mood read from the caption text lasts, the selected parts are used instead. The mood is judged simply from words and marks (such as “!” and “?”) in the captions."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// キャラ素材の選択と、部品の組み合わせ
    @ViewBuilder
    private var avatarCharacterRows: some View {
        LabeledContent(L("素材", "Material")) {
            HStack(spacing: 8) {
                if model.manifest.avatar.character != nil {
                    Button {
                        model.selectAvatarCharacter(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help(L("素材を解除", "Remove Material"))
                }
                // フォルダを選ぶか、この Mac に読み込んである素材を使うかを、ここで選ぶ
                Menu(model.manifest.avatar.character ?? L("未選択", "None")) {
                    Button(L("フォルダを選択…", "Choose Folder…")) { model.importAvatarCharacter() }
                    if !avatarCharacterChoices.isEmpty {
                        Section(L("読み込み済みの素材を使用", "Use an Imported Material")) {
                            ForEach(avatarCharacterChoices, id: \.self) { name in
                                Button(name) { model.selectAvatarCharacter(name) }
                            }
                        }
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
        .onAppear { model.refreshAvatarCharacters() }
        if let character = model.avatarCharacter {
            Text("\(character.format.label)・\(Int(character.size.width))×\(Int(character.size.height))")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !character.presets.isEmpty {
                Picker(L("セット", "Preset"), selection: Binding(
                    get: { model.avatarPresetID },
                    set: { if let id = $0 { model.applyAvatarPreset(id) } }
                )) {
                    Text(L("（個別に選択）", "(Custom)")).tag(String?.none)
                    ForEach(character.presets) { Text($0.id).tag(String?.some($0.id)) }
                }
            }
            ForEach(AvatarPart.menuOrder.filter { !character.items($0).isEmpty }, id: \.self) { part in
                Picker(part.label(ymm4: character.format == .ymm4), selection: Binding(
                    get: { model.manifest.avatar.parts[part.rawValue] },
                    set: { model.manifest.avatar.parts[part.rawValue] = $0 }
                )) {
                    Text(L("なし", "None")).tag(String?.none)
                    ForEach(character.items(part)) { item in
                        Text(item.isAnimated ? L("\(item.id)（動く）", "\(item.id) (animated)") : item.id).tag(String?.some(item.id))
                    }
                }
            }
            if character.items(.body).count > 1 {
                Picker(L("話すときの体", "Body While Speaking"), selection: $model.manifest.avatar.talkingBody) {
                    Text(L("変更しない", "Unchanged")).tag(String?.none)
                    ForEach(character.items(.body)) { Text($0.id).tag(String?.some($0.id)) }
                }
            }
            avatarMoodRows(character)
            HStack(spacing: 8) {
                ForEach(character.documents, id: \.self) { document in
                    Button(document.deletingPathExtension().lastPathComponent) {
                        if character.canOpen(document) { NSWorkspace.shared.open(document) }
                    }
                        .controlSize(.small)
                        .help(L("素材に付属の文書を開く", "Open the document supplied with the material"))
                }
                Button(L("Finder に表示", "Show in Finder")) { model.revealAvatarCharacters() }
                    .controlSize(.small)
            }
        } else if let name = model.manifest.avatar.character {
            Text(L("この Mac に素材「\(name)」がありません。素材のフォルダを選択し直してください。", "The material “\(name)” is not on this Mac. Choose its folder again."))
                .font(.caption)
                .foregroundStyle(.orange)
        }
        Text(L("nicotalk の「キャラ素材」（キャラ素材スクリプト Ver4 相当の構成）と、ゆっくり MovieMaker4 の「動く立ち絵」のフォルダを読み込めます。音声に合わせて口が動き、まばたきします（「動く」と付いた目・口のみ）。素材はこの Mac の中にだけ保存し、プロジェクトには含めません。利用条件（商用利用、クレジット表記、再配布の禁止など）は、素材ごとの規約と、キャラクターの原作のガイドラインに従ってください。", "Character material folders in the nicotalk layout (“kyara-sozai”, as of script Ver4) and in YukkuriMovieMaker4’s animated character layout (“ugoku tachie”) can be used. The mouth moves with the audio and the eyes blink (only eyes and mouths marked “animated”). The material is stored only on this Mac and is not included in the project. Follow each material’s terms (commercial use, credit, no redistribution and so on) and the guidelines of the character’s original work."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    /// モデルの欄に出す、いま選んでいるものの名前
    private var avatarModelChoice: String {
        if let sample = model.manifest.avatar.sample.flatMap(AvatarSample.named) { return L("サンプル：\(sample.name)", "Sample: \(sample.name)") }
        if model.manifest.avatar.model != nil {
            let name = model.avatarModelInfo?.name ?? ""
            return name.isEmpty ? L("選択したファイル", "Chosen File") : name
        }
        return L("未選択", "None")
    }

    /// 選べる素材の名前。いま選んでいる素材がこの Mac に無くても、選択肢には残す
    private var avatarCharacterChoices: [String] {
        var names = model.avatarCharacterNames
        if let current = model.manifest.avatar.character, !names.contains(current) { names.append(current) }
        return names
    }

    /// 3D モデルに書かれている名前と利用条件。動画に使ってよいかを、選んだその場で確かめられるようにする
    private func avatarModelTerms(_ info: AvatarModelInfo) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(info.name.isEmpty ? info.format : "\(info.name)（\(info.format)）")
                .font(.caption.weight(.semibold))
            ForEach(info.terms) { term in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(term.label).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(term.value).multilineTextAlignment(.trailing)
                }
                .font(.caption)
            }
            ForEach(info.links, id: \.self) { link in
                Link(link.absoluteString, destination: link)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(L("上記は、モデルのファイルに記載された利用条件です。", "These are the terms of use stated in the model file."))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: 字幕

    private var captionsTab: some View {
        Form {
            if let index = model.selectedCaptionIndex {
                Section(L("選択中の字幕", "Selected Caption")) {
                    TextField(L("テキスト", "Text"), text: $model.manifest.captions.segments[index].text, axis: .vertical)
                        .lineLimit(2...6)
                    LabeledContent(L("範囲", "Range")) {
                        Text("\(timecode(model.timeMap.output(source: model.manifest.captions.segments[index].start))) – \(timecode(model.timeMap.output(source: model.manifest.captions.segments[index].end)))")
                            .monospacedDigit()
                    }
                    Text(L("範囲は、タイムラインでブロックをドラッグして移動、両端をドラッグして変更します。", "In the timeline, drag the block to move it, or drag either edge to change the range."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(L("字幕を削除", "Delete Caption"), role: .destructive) { model.deleteSelection() }
                }
            }
            Section(L("文字起こし", "Transcription")) {
                Picker(L("モデル", "Model"), selection: $model.manifest.captions.model) {
                    ForEach(TranscribeModel.all) { Text($0.label).tag($0.id) }
                }
                Picker(L("言語", "Language"), selection: $model.manifest.captions.language) {
                    Text(L("日本語", "Japanese")).tag("ja")
                    Text(L("英語", "English")).tag("en")
                    Text(L("自動検出", "Auto Detect")).tag("auto")
                }
                HStack {
                    Button(model.manifest.captions.segments.isEmpty ? L("文字起こしを実行", "Transcribe") : L("文字起こしを再実行", "Transcribe Again")) {
                        model.transcribe()
                    }
                    .disabled(model.busy != nil)
                    Spacer()
                    Button(L("SRT を書き出し…", "Export SRT…")) { model.exportSRT() }
                        .disabled(model.manifest.captions.segments.isEmpty)
                }
                Text(L("処理はこの Mac 上で完結します。初回はモデルのダウンロードと準備に時間がかかります。", "Processing runs entirely on this Mac. The first run takes time to download and prepare the model."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L("外観", "Appearance")) {
                Toggle(L("字幕を映像に表示", "Show Captions in Video"), isOn: $model.manifest.captions.enabled)
                SliderRow(title: L("文字サイズ", "Text Size"), value: $model.manifest.captions.size, range: 0.02...0.09, format: percent)
                SliderRow(title: L("下端からの位置", "Bottom Offset"), value: $model.manifest.captions.bottomMargin, range: 0.01...0.4, format: percent)
                ColorPicker(L("文字色", "Text Color"), selection: $model.manifest.captions.textColor.color, supportsOpacity: false)
                ColorPicker(L("背景色", "Background Color"), selection: $model.manifest.captions.backgroundColor.color, supportsOpacity: true)
            }
            Section(L("字幕（\(model.manifest.captions.segments.count)）", "Captions (\(model.manifest.captions.segments.count))")) {
                ForEach($model.manifest.captions.segments) { $caption in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button(timecode(model.timeMap.output(source: caption.start))) {
                            model.selectCaption(caption.id)
                            model.seek(toSource: caption.start + 0.01)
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
                        .help(L("字幕を削除", "Delete Caption"))
                    }
                }
            }
        }
    }

    // MARK: 音声

    private var voiceTab: some View {
        Form {
            Section(L("音量", "Volume")) {
                if model.hasMic {
                    // 読み込んだ動画の音声は、マイクの音声として持っている
                    SliderRow(title: model.manifest.media.isImported ? L("動画の音声", "Video Audio") : L("マイク", "Microphone"), value: $model.manifest.audio.micVolume, range: 0...2, format: percent)
                }
                if model.manifest.media.hasSystemAudio {
                    SliderRow(title: L("システム音声", "System Audio"), value: $model.manifest.audio.systemVolume, range: 0...2, format: percent)
                }
                if !model.hasMic, !model.manifest.media.hasSystemAudio {
                    Text(model.manifest.media.isImported ? L("この動画には音声がありません。", "This video has no audio.") : L("この録画には音声がありません。", "This recording has no audio.")).foregroundStyle(.secondary)
                }
            }
            Section(L("ナレーション", "Narration")) {
                Picker(L("音声ソース", "Voice Source"), selection: $model.manifest.voice.mode) {
                    ForEach(VoiceMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(L("キャラクター音声は字幕のテキストから合成し、収録音声と置き換えます。", "Character voice is synthesized from the caption text and replaces the recorded audio."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L("キャラクター音声", "Character Voice")) {
                Picker(L("エンジン", "Engine"), selection: $model.manifest.voice.engine) {
                    ForEach(VoiceEngineKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                switch model.manifest.voice.engine {
                case .voicevox:
                    if model.voicevoxSpeakers.isEmpty {
                        LabeledContent(L("キャラクター", "Character"), value: model.manifest.voice.voicevoxSpeakerName)
                    } else {
                        Picker(L("キャラクター", "Character"), selection: Binding(
                            get: { String(model.manifest.voice.voicevoxSpeaker) },
                            set: { id in
                                model.manifest.voice.voicevoxSpeaker = Int(id) ?? 48
                                model.manifest.voice.voicevoxSpeakerName = model.voicevoxSpeakers.first { $0.id == id }?.name ?? ""
                            }
                        )) {
                            ForEach(model.voicevoxSpeakers) { Text($0.name).tag($0.id) }
                        }
                    }
                    Button(L("VOICEVOX からキャラクター一覧を取得", "Load Characters from VOICEVOX")) { model.loadVoicevoxSpeakers() }
                    Text(L("VOICEVOX アプリを別途インストールし、起動しておく必要があります（無料・この Mac 上で動作）。", "Requires the VOICEVOX app to be installed separately and running (free, runs on this Mac)."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SliderRow(title: L("話速", "Speaking Rate"), value: $model.manifest.voice.speed, range: 0.6...1.8) { String(format: "×%.2f", $0) }
                case .qwen:
                    Picker(L("話者", "Speaker"), selection: $model.manifest.voice.qwenSpeaker) {
                        ForEach(VoiceSynth.qwenSpeakers()) { Text($0.name).tag($0.id) }
                    }
                    Text(L("この Mac 上で動作する AI 音声です。初回にモデル（約 1 GB）をダウンロードします。生成には時間がかかります。", "AI voice that runs on this Mac. The model (about 1 GB) is downloaded on first use. Generation takes some time."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .aquestalk:
                    TextField(
                        L("プリセット", "Preset"),
                        text: Binding(
                            get: { model.manifest.voice.aquestalkPreset ?? "" },
                            set: { model.manifest.voice.aquestalkPreset = $0.isEmpty ? nil : $0 }
                        ),
                        prompt: Text(L("最後に選択したプリセット", "Last Selected Preset"))
                    )
                    Text(L("AquesTalkPlayer アプリを別途インストールしておく必要があります（この Mac 上で動作）。声の種類・話速・高さは、AquesTalkPlayer のプリセットで設定します。プリセット名は、AquesTalkPlayer に表示されるとおりに入力します。空欄の場合は、AquesTalkPlayer で最後に選択したプリセットを使用します。", "Requires the AquesTalkPlayer app to be installed separately (runs on this Mac). Voice type, speaking rate, and pitch are set in AquesTalkPlayer presets. Enter the preset name exactly as shown in AquesTalkPlayer. If left empty, the preset last selected in AquesTalkPlayer is used."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Link(L("AquesTalkPlayer の入手先", "Get AquesTalkPlayer"), destination: URL(string: "https://www.a-quest.com/products/aquestalkplayer.html")!)
                        .font(.caption)
                }
                SliderRow(title: L("音量", "Volume"), value: $model.manifest.voice.volume, range: 0...2, format: percent)
                HStack {
                    Button(model.manifest.voice.clips.isEmpty ? L("音声を生成", "Generate Voice") : L("音声を再生成", "Regenerate Voice")) { model.generateVoices() }
                        .disabled(model.busy != nil || model.manifest.captions.segments.isEmpty)
                    Spacer()
                    if model.manifest.captions.segments.isEmpty {
                        Text(L("字幕が必要です", "Captions required")).font(.caption).foregroundStyle(.secondary)
                    } else if !model.manifest.voice.clips.isEmpty, model.staleVoiceCount > 0 {
                        Text(L("未反映 \(model.staleVoiceCount) 件", "\(model.staleVoiceCount) out of date")).font(.caption).foregroundStyle(.orange)
                    } else if !model.manifest.voice.clips.isEmpty {
                        Text(L("生成済み \(model.manifest.voice.clips.count) 件", "\(model.manifest.voice.clips.count) generated")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section(L("利用条件", "Terms of Use")) {
                VoiceTermsBox(terms: model.manifest.voice.terms)
                if model.manifest.voice.engine == .voicevox {
                    Button(L("キャラクターの利用規約を表示", "Show Character Terms of Use")) { model.showVoicevoxPolicy() }
                }
            }
            Section(L("クレジット表示", "Credit")) {
                CreditControls(model: model)
            }
        }
        .sheet(item: $model.policyText) { PolicySheet(policy: $0) }
    }
}

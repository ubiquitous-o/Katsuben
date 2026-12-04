<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="Katsuben icon">
</p>

<h1 align="center">Katsuben</h1>

<p align="center">
  <a href="README.md">日本語</a> | English
</p>

A screen recorder and editor for macOS. Katsuben adds zooms, input overlays, a camera overlay, captions, and character voices to your recording, and exports the result as MP4.

- Requirements: macOS 15 or later, Apple Silicon
- Interface languages: Japanese, English
- Built with: Swift / SwiftUI / ScreenCaptureKit / AVFoundation

The Japanese README is the source of truth. This file is a translation of it.

## Features

### Recording

- Record an entire display or a single window
- Capture system audio, microphone, camera, mouse activity (movement, kinds of clicks, scrolling), and keystrokes at the same time
- Choose which keystrokes to record: All Keys, Shortcuts Only, or Off (the default is All Keys; the setting is kept across launches)

> [!WARNING]
> All Keys also records the text you type and shows it in the video. Choose Shortcuts Only when you will type passwords or other sensitive text.

### Editing

| Item | Description |
|---|---|
| Canvas | Aspect ratio, padding, corner radius, shadow, solid or gradient background |
| Zoom | Added automatically where you click and where you point by circling the cursor. Zooms can be added, selected, moved, resized, and deleted in the timeline |
| Input overlays | Click effect, cursor highlight, keystroke display, and mouse action display (a mouse figure in a corner of the frame indicates left, right, and middle click, double click, and scrolling) |
| Camera overlay | A shape (circle, rounded, square) or a person cutout with the background removed, processed on the Mac. For shapes, the background behind the person can be replaced with an image and blurred. Position, size, margin, and outline are adjustable |
| Avatar | Shows a character whose mouth moves with the audio (the recorded microphone or the character voice) in place of the camera. Use the built-in character or one image per state (idle, speaking, blink, blink + speaking). Also available for recordings without camera video. Position, height, margins, mouth sensitivity, and motion are adjustable |
| Captions | Transcription with Whisper, processed on the Mac. Captions can be added, selected, moved, resized, and deleted in the timeline. Text editing and SRT export |
| Character voice | Synthesizes speech from the caption text and replaces the recorded audio |
| Split, delete, speed | Split clips, delete them (leaving a gap), delete gaps (closing them), and set the speed of each clip (×0.5 to ×16; audio is muted unless the speed is ×1) |
| Undo and redo | Undo (`⌘Z`) and redo (`⇧⌘Z`) edits |
| Volume | Separate levels for microphone, system audio, and character voice |

For the cutout, Katsuben detects the person area across the whole recording and positions the overlay based on that area. A negative margin places the overlay beyond the edge of the frame.

Projects are saved automatically in the `.katsuben` format. The default location is `~/Movies/Katsuben/`.

### Timeline shortcuts

| Key | Action |
|---|---|
| `V` | Selection Tool. Click a clip, gap, zoom, or caption to select it |
| `C` | Razor Tool. Click to split the clip at that point |
| `Delete` / `Backspace` | Delete the selected item. A clip becomes a gap; a gap is closed |
| `⌘Z` / `⇧⌘Z` | Undo / Redo |
| `Space` | Play/Pause |
| `Esc` | Return to the Selection Tool / clear the selection |

- Deleting a clip leaves a gap of the same length (black video, no audio). Select the gap and delete it to move the following clips forward.
- To shorten the export range, split at the boundary of the unwanted part and delete that clip (there is no separate trim feature).
- To change the speed, select a clip and use Speed in the transport bar.
- Drag a zoom or caption block to move it, or drag either edge to resize it. Double-click the zoom track or the caption track to add one.
- Times in the timeline match the times in the exported video.
- Reordering (moving) clips is not supported.

### Export

- MP4 (H.264 / HEVC)
- Selectable resolution, frame rate, and quality

### Interface language

By default Katsuben follows the macOS language setting. To change it, choose Katsuben > Settings… (`⌘,`) and select a Language. The app's interface switches immediately. Standard menu bar items and save dialogs switch after you relaunch the app.

## Character voices and terms of use

There are two voice engines. **Review the terms of the voice you used before publishing a video.**

| Engine | Setup | Conditions for use in videos |
|---|---|---|
| VOICEVOX | Install the VOICEVOX app separately and keep it running | **Credit required** (for example `VOICEVOX:ずんだもん`). Conditions and restrictions differ by character |
| AI Voice (Qwen3-TTS) | None (the model is downloaded on first use) | No credit requirement has been identified. Noting that the voice is AI-generated is recommended |

Related features in the app:

- The Audio tab in the editor shows the terms and the credit line (copyable) for the selected voice
- With VOICEVOX, Show Character Terms of Use displays the full terms
- When Show Credit in Video is on (off by default), the credit appears in the video. Position, timing (always, first 5 seconds, last 5 seconds), text size, and text are adjustable. While it is off, include the credit elsewhere, such as the video description
- The export sheet shows the same credit line and notes
- Katsuben > Licenses and Acknowledgments… contains an overview

See [THIRD_PARTY_NOTICES.en.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.en.md) for details.

### Working with VOICEVOX

Katsuben does not bundle VOICEVOX. When you install and launch [VOICEVOX](https://voicevox.hiroshiba.jp/), Katsuben connects to the instance on the same Mac (`http://127.0.0.1:50021`) to generate speech. Katsuben only connects to VOICEVOX on this Mac, even if a project file points to another server. Caption text is never sent off the Mac.

## Build and run

Xcode 16 or later is required.

```bash
xcodebuild -project Katsuben.xcodeproj -scheme Katsuben -configuration Debug -derivedDataPath build -skipMacroValidation -skipPackagePluginValidation build
```

```bash
open build/Build/Products/Debug/Katsuben.app
```

You can also open [Katsuben.xcodeproj](Katsuben.xcodeproj) in Xcode and run it.

### Tests

```bash
cd KatsubenKit && swift test
```

The tests verify compositing and export with generated footage. Screen recording permission is not needed.

## Permissions (Privacy & Security)

| Permission | Used for | Without it |
|---|---|---|
| Screen & System Audio Recording | Recording | Recording is not possible |
| Input Monitoring | Recording keystrokes | Only mouse activity is recorded |
| Camera | Recording the camera overlay | Records without the camera |
| Microphone | Recording your voice | Records without the microphone |

### Development note: permissions stop working after a rebuild

The default signature is ad hoc. It builds without a certificate, but macOS treats every build as a different app, so granted permissions stop working. The switch in System Settings may still look on even though it has no effect.

There are two ways to deal with this.

**1. Sign with a local certificate (recommended; permissions persist across rebuilds)**

1. In Keychain Access, choose Certificate Assistant > Create a Certificate…, and set the name to `Katsuben Local Signing`, the identity type to Self-Signed Root, and the certificate type to Code Signing
2. Create `Config/Local.xcconfig` with the following line (this file is not tracked by git)

```
CODE_SIGN_IDENTITY = Katsuben Local Signing
```

3. Build. The first build asks for keychain access; choose Always Allow
4. The first time only, reset the existing permissions with the commands below and grant them again

Signing is configured in [Config/Signing.xcconfig](Config/Signing.xcconfig). If `Config/Local.xcconfig` exists, its value is used; otherwise the build is ad hoc signed. To use an Apple Developer certificate, put its name in the same file.

**2. Reset and re-grant permissions after each build**

```bash
tccutil reset ScreenCapture dev.katsuben.Katsuben
```

If keystrokes are not recorded, reset Input Monitoring the same way.

```bash
tccutil reset ListenEvent dev.katsuben.Katsuben
```

## Project layout

```
App/                     App entry point (@main), icon, localized Info.plist strings
Config/Info.plist        .katsuben file association and related settings
Config/Signing.xcconfig  Signing settings (Local.xcconfig takes precedence if present)
Design/Katsuben.icon     Icon source (Icon Composer format)
Katsuben.xcodeproj
KatsubenKit/             All logic and UI (Swift package)
  Sources/KatsubenKit/
    Model/               Project format, saving and loading, interface language
    Recording/           Screen, camera, and input event recording
    Render/              Compositing, zoom, person-area detection, time mapping, export
    Speech/              Transcription, voice synthesis, voice terms
    UI/                  Recording screen, editor, settings
    Resources/           License documents shown in the app
  Tests/
docs/
  distribution-checklist.md   Checklist before distribution (Japanese)
```

- **Icon**: Xcode can use `Design/Katsuben.icon` directly only from Xcode 26. For now, a PNG with the layers flattened is placed in `App/Assets.xcassets/AppIcon.appiconset`. Regenerate the PNGs when the source changes.
- **Project format**: a `.katsuben` project is a folder containing `project.json`, `screen.mov`, `mic.m4a`, `camera.mov`, `events.json`, `voice/`, and `avatar/`.
- **Projects from other people**: files outside the project folder are never read. Media whose file name contains `../` or links outside the folder is ignored.
- **Interface strings**: written in code as Japanese and English pairs, `L("日本語", "English")`.

## License

Katsuben's source code is released under the [MIT License](LICENSE).

For third-party software and models, see [THIRD_PARTY_NOTICES.en.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.en.md). For the pre-distribution checklist, see [docs/distribution-checklist.md](docs/distribution-checklist.md) (Japanese).

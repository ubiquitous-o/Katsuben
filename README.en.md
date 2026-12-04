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

The Japanese README is the source of truth. This file is a translation of it.

## Installation

A prebuilt app is not distributed at this time. Build Katsuben from source with Xcode (16 or later).

Get this repository and run the following command in its folder.

```bash
xcodebuild -project Katsuben.xcodeproj -scheme Katsuben -configuration Debug -derivedDataPath build -skipMacroValidation -skipPackagePluginValidation build
```

Launch the built app.

```bash
open build/Build/Products/Debug/Katsuben.app
```

You can also open [Katsuben.xcodeproj](Katsuben.xcodeproj) in Xcode and run it.

## Usage

### 1. Record

1. Launch Katsuben and select what to record: an entire display or a single window.
2. Set the microphone, system audio, camera, cursor visibility, and keystroke recording.
3. Click Start Recording. A countdown (3, 2, 1) appears at the center of the recording target, and then recording starts. Click Cancel during the countdown to cancel.
4. To finish, click Stop in the control panel at the top of the screen (or press `⌘.`). The control panel does not appear in the video.
5. When recording stops, the editor opens.

In addition to video and audio, Katsuben records mouse activity (movement, kinds of clicks, scrolling) and keystrokes. The editor uses them for zooms and input overlays.

Choose which keystrokes to record: All Keys, Shortcuts Only, or Off. The default is All Keys, and the setting is kept across launches.

> [!WARNING]
> All Keys also records the text you type and shows it in the video. Choose Shortcuts Only when you will type passwords or other sensitive text.

### 2. Edit

The editor consists of a preview, a timeline, and a settings panel. Each tab of the settings panel adjusts the following.

| Tab | Description |
|---|---|
| Canvas | Aspect ratio, padding, corner radius, shadow, solid or gradient background |
| Zoom | Added automatically where you click and where you point by circling the cursor. Zooms can be added, selected, moved, resized, and deleted in the timeline |
| Input | Click effect, cursor highlight, keystroke display, and mouse action display (a mouse figure in a corner of the frame indicates left, right, and middle click, double click, and scrolling) |
| Camera | A shape (circle, rounded, square) or a person cutout with the background removed. For shapes, the background behind the person can be replaced with an image and blurred. Position, size, margin, and outline are adjustable |
| Captions | Transcription with Whisper. Captions can be added, selected, moved, resized, and deleted in the timeline. Text editing and SRT export |
| Audio | Separate levels for microphone, system audio, and character voice. Synthesizes a character voice from the caption text and replaces the recorded audio |

- **Zoom**: zooms are added automatically right after recording. After changing the settings, use Regenerate Auto Zoom in the Zoom tab to apply them. Zooms you added manually are kept.
- **Camera cutout**: Katsuben detects the person area across the whole recording and positions the overlay based on that area. A negative margin places the overlay beyond the edge of the frame.
- **Captions and character voices**: the model is downloaded on first use.

#### Timeline shortcuts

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
- To change the speed, select a clip and use Speed in the transport bar (×0.5 to ×16; audio is muted unless the speed is ×1).
- Drag a zoom or caption block to move it, or drag either edge to resize it. Double-click the zoom track or the caption track to add one.
- Times in the timeline match the times in the exported video.
- Reordering (moving) clips is not supported.

### 3. Export

Click Export (`⌘E`) in the editor, choose the codec (H.264 / HEVC), resolution, frame rate, and quality, and export to MP4.

When the video uses a character voice, the export sheet shows the credit line and notes.

## Projects

- Recordings and edits are saved automatically as a project (`.katsuben`). The default location is `~/Movies/Katsuben/`.
- Open a saved project from Recent Projects on the launch screen, or with Open Project… (`⌘O`).
- A `.katsuben` project is a folder containing the project settings (`project.json`), screen video (`screen.mov`), microphone audio (`mic.m4a`), camera video (`camera.mov`), recorded input (`events.json`), and character voices (`voice/`). Back up or move the whole folder.
- When you open a project received from someone else, files outside the project folder are never read.

## Your data

- Recorded video, audio, and input are stored on your Mac. Katsuben does not send them to any external server.
- Transcription, person cutout, and voice synthesis are processed on the Mac.
- The network is used only to download the transcription and AI voice models on first use.
- Katsuben only connects to VOICEVOX running on the same Mac.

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

## Interface language

By default Katsuben follows the macOS language setting. To change it, choose Katsuben > Settings… (`⌘,`) and select a Language. The app's interface switches immediately. Standard menu bar items and save dialogs switch after you relaunch the app.

## License

Katsuben's source code is released under the [MIT License](LICENSE).

For third-party software and models, see [THIRD_PARTY_NOTICES.en.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.en.md).

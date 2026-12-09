<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="Katsuben icon">
</p>

<h1 align="center">Katsuben</h1>

<p align="center">
  <a href="README.md">日本語</a> | English
</p>

A screen recorder and editor for macOS. Katsuben adds zooms, input overlays, a camera overlay, an avatar, captions, and character voices to your recording, and exports the result as MP4.

<p align="center">
  <img src="docs/demo.gif" width="640" alt="A video recorded and edited with Katsuben">
</p>

- Requirements: macOS 15 or later, Apple Silicon

## Installation

### Use the prebuilt app

1. Download `Katsuben-(version).zip` from [Releases](https://github.com/ubiquitous-o/Katsuben/releases/latest) and unzip it.
2. Move `Katsuben.app` to the Applications folder.
3. Open `Katsuben.app`.

The prebuilt app is not notarized by Apple, so a warning that it cannot be opened appears the first time. Click Open Anyway under Security in System Settings > Privacy & Security to allow it.

If a permission such as Screen Recording has no effect after you replace the app with a new version, even though its switch is on, remove (−) Katsuben from the list in System Settings > Privacy & Security and grant the permission again.

### Build from source

Use Xcode (26 or later). Get this repository and run the following command in its folder.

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

When a game controller is connected, Katsuben also records its input (buttons, sticks, and triggers). No setting or permission is required. Input is recorded while another app is in front as well.

Choose which keystrokes to record: All Keys, Shortcuts Only, or Off. The default is All Keys, and the setting is kept across launches.

> [!WARNING]
> All Keys also records the text you type and shows it in the video. Choose Shortcuts Only when you will type passwords or other sensitive text.

#### Import an existing video

You can also import a video recorded with another app and edit it as a project.

1. Choose Import Video… on the launch screen, or File > Import Video… (`⌘I`) in the menu.
2. Select a video file (`.mov`, `.mp4`, or `.m4v`).
3. A project with the same name as the video is created in `~/Movies/Katsuben/`, and the editor opens.

- The video is copied into the project. The original file is not changed, and the project still opens after you move or delete the original. The picture is copied as is, without recompression (a video with a rotation setting is converted to the correct orientation).
- The video's audio is handled like recorded audio. You can adjust its volume, transcribe it, replace it with a character voice, and use it to move the avatar's mouth. When a video has more than one audio track, the first track is used.
- An imported video has no recorded mouse activity or keystrokes. Auto zoom, zooms that follow the cursor, and input overlays (clicks, cursor highlight, mouse actions, keystrokes) are not available. Add zooms manually by double-clicking the zoom track. The canvas, captions, character voices, avatars, timeline editing, and export work the same as for a recording.
- Videos in formats that macOS cannot play (such as `.mkv` and `.webm`) and copy-protected videos cannot be imported.

### 2. Edit

The editor consists of a preview, a timeline, and a settings panel. Each tab of the settings panel adjusts the following.

| Tab | Description |
|---|---|
| Canvas | Aspect ratio, padding, corner radius, shadow, solid or gradient background |
| Zoom | Added automatically where you click and where you point by circling the cursor. Zooms can be added, selected, moved, resized, and deleted in the timeline |
| Input | Click effect, cursor highlight, keystroke display, and mouse action display (a mouse figure in a corner of the frame indicates left, right, and middle click, double click, and scrolling). Switch the device to Game Controller to show a controller figure that indicates pressed buttons, stick movement, and trigger pressure |
| Camera | A shape (circle, rounded, square) or a person cutout with the background removed. For shapes, the background behind the person can be replaced with an image and blurred. Position, size, margin, and outline are adjustable. In place of the camera, you can show an avatar that moves with the voice (a 2D character built from layered part images, or a 3D model in VRM format). A 3D model also offers modes that move its arms and hands as if it were typing on a keyboard or using a game controller (the keyboard mode follows the recorded keystrokes when the recording contains character keys; the size and the position (horizontal, vertical, and distance) of the keyboard and the game controller can be adjusted). Also available for recordings without camera video ([Avatar assets and terms of use](#avatar-assets-and-terms-of-use)) |
| Captions | Transcription with Whisper. Captions can be added, selected, moved, resized, and deleted in the timeline. Text editing and SRT export |
| Audio | Separate levels for microphone, system audio, and character voice. Synthesizes a character voice from the caption text and replaces the recorded audio |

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
- To change the speed, select a clip and use Speed in the transport bar (×0.5 to ×16; audio is muted unless the speed is ×1).
- Drag a zoom or caption block to move it, or drag either edge to resize it. Double-click the zoom track or the caption track to add one.
- Times in the timeline match the times in the exported video.
- Reordering (moving) clips is not supported.

### 3. Export

Click Export (`⌘E`) in the editor, choose the codec (H.264 / HEVC), resolution, frame rate, and quality, and export to MP4.

When the video uses a character voice, the export sheet shows the credit line and notes.

## Projects

- Recordings and edits are saved automatically as a project (`.katsuben`). The default location is `~/Movies/Katsuben/`. Imported videos are saved as projects in the same location.
- Open a saved project from Recent Projects on the launch screen, or with Open Project… (`⌘O`).
- A `.katsuben` project is a folder containing the project settings (`project.json`), screen video (`screen.mov`), microphone audio (`mic.m4a`), camera video (`camera.mov`), recorded input (`events.json`), character voices (`voice/`), and the avatar's 3D model and camera motion analysis (`avatar/`). 2D character materials are not included. In a project made from an imported video, `screen.mov` is the video's picture, `mic.m4a` is the video's audio, and there is no recorded input. Back up or move the whole folder.
- When you open a project received from someone else, files outside the project folder are never read.

## Your data

- Recorded video, audio, and input are stored on your Mac. Katsuben does not send them to any external server.
- Transcription, person cutout, voice synthesis, and the camera analysis for the avatar are processed on the Mac.
- The network is used only to download the transcription and AI voice models on first use.
- Katsuben only connects to VOICEVOX running on the same Mac. It runs the AquesTalkPlayer installed on the same Mac.

## Character voices and terms of use

There are three voice engines. **Review the terms of the voice you used before publishing a video.**

| Engine | Setup | Conditions for use in videos |
|---|---|---|
| AI Voice (Qwen3-TTS) | None (the model is downloaded on first use) | No credit requirement has been identified. Noting that the voice is AI-generated is recommended |
| VOICEVOX | Install the VOICEVOX app separately and keep it running | **Credit required** (for example `VOICEVOX:ずんだもん`). Conditions and restrictions differ by character |
| AquesTalk | Install the AquesTalkPlayer app (Mac version) separately | **Free only for personal, non-commercial use.** Anything else (use by a company, sole proprietor, school, or organization, monetized videos, promotional videos) requires purchasing a use license from AQUEST |

Related features in the app:

- The Audio tab in the editor shows the terms and the credit line (copyable) for the selected voice
- With VOICEVOX, Show Character Terms of Use displays the full terms
- When Show Credit in Video is on (off by default), the credit appears in the video. Position, timing (always, first 5 seconds, last 5 seconds), text size, and text are adjustable. While it is off, include the credit elsewhere, such as the video description
- The export sheet shows the same credit line and notes
- Katsuben > Licenses and Acknowledgments… contains an overview

See [THIRD_PARTY_NOTICES.en.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.en.md) for details.

### Working with VOICEVOX

Katsuben does not bundle VOICEVOX. When you install and launch [VOICEVOX](https://voicevox.hiroshiba.jp/), Katsuben connects to the instance on the same Mac (`http://127.0.0.1:50021`) to generate speech. Katsuben only connects to VOICEVOX on this Mac, even if a project file points to another server. Caption text is never sent off the Mac.

### Working with AquesTalkPlayer

Katsuben bundles neither the AquesTalk libraries nor AquesTalkPlayer. When you install [AquesTalkPlayer](https://www.a-quest.com/products/aquestalkplayer.html) (Mac version, macOS 14 or later) in the Applications folder, Katsuben runs it from the command line, without showing its window, to generate an audio file for each caption. Caption text is never sent off the Mac.

- Voice type, speaking rate, and pitch are set in AquesTalkPlayer presets. In the Audio tab in Katsuben, enter the name of the preset to use. If left empty, the preset last selected in AquesTalkPlayer is used.
- If you purchased a use license, set the license key in AquesTalkPlayer (the license settings in its menu). There is no setting for it in Katsuben.
- For the terms, see the AQUEST pages on [use in videos](https://www.a-quest.com/licence_video.html) and [personal use](https://www.a-quest.com/licence_free.html) (in Japanese).

## Avatar assets and terms of use

Katsuben bundles one sample 3D model. No other assets (2D characters or 3D models) are bundled. It loads assets that you provide. **Review the terms of the assets you used before publishing a video.**

| Type | What can be loaded | Where it is stored |
|---|---|---|
| 2D Character | Character material folders (キャラ素材, "kyara-sozai") in the layout distributed at [nicotalk](http://nicotalk.com/charasozai.html) (as of its script Ver4), and folders in YukkuriMovieMaker4's animated character layout (動く立ち絵) | On this Mac only (`~/Library/Application Support/Katsuben/characters`). Not included in the project |
| 3D Model (VRM) | Files in VRM format (VRM 0.x / 1.0), or the bundled sample. Formats other than VRM are not supported | Inside the project (`.katsuben`); the sample uses the file inside the app. Imported files are also stored on this Mac (`~/Library/Application Support/Katsuben/avatar-models`) and can be chosen from the menu afterwards |

### Where to find 3D models

VRM models can be found at sites such as [Open Source Avatars](https://www.opensourceavatars.com/en). Most collections are CC0, but some use other licenses such as CC-BY, so check the license of each model (collection) before use.

### Bundled sample 3D model

The Model menu in the Camera tab offers Choose File… and Use a Sample. The sample is the file distributed at [vrm-c/vrm-specification](https://github.com/vrm-c/vrm-specification/tree/master/samples), bundled unchanged.

| Model | Author | License | Credit |
|---|---|---|---|
| VRM1_Constraint_Twist_Sample | pixiv Inc. | [VRM Public License 1.0](https://vrm.dev/licenses/1.0/) | Not required (antisocial or hate use is not allowed) |

### Terms of use

- **Terms differ for each asset.** Follow the terms set by the asset's author for use in videos, commercial use (including monetization), credit, and modification.
- Materials distributed at nicotalk set conditions such as no commercial use (with exceptions such as ad revenue for individuals who do not belong to a company), a request to register the parent work, and compliance with the guidelines of the character's original work (for example, Touhou Project). Conditions differ by material and may change. Check the distribution page and the documents supplied with the material (they can be opened from the editor and the export sheet).
- Katsuben does not use the nicotalk script (キャラ素材スクリプト). It reads the folder layout (the naming rules for part folders and files) and renders the figure with its own code. Layouts introduced in script Ver5 and later (such as 服上 and 服下) and vowel-specific mouth shapes are not supported.
- A 3D model in VRM format can carry terms of use written by its author. Katsuben shows the terms stated in the loaded model (author, who may use it as an avatar, commercial use, credit, and so on) in the Camera tab of the editor and in the export sheet. For a model that requires credit, Show Credit in Video adds the credit to the video (while it is off, include the credit elsewhere, such as the video description). Some terms appear only on the distribution page, so check the distributor's description as well.
- A 3D model you choose is copied into the project (`.katsuben`) and into the model library on this Mac (`~/Library/Application Support/Katsuben/avatar-models`). If you move or delete the original file, the project still opens, and the model can be chosen from Use an Imported Model in the Model menu. Imported 2D characters can be chosen from their menu in the same way. Do not share a project that contains an asset whose redistribution is not allowed.

## Interface language

By default Katsuben follows the macOS language setting. To change it, choose Katsuben > Settings… (`⌘,`) and select a Language. The app's interface switches immediately. Standard menu bar items and save dialogs switch after you relaunch the app.

## License

Katsuben's source code is released under the [MIT License](LICENSE).

For third-party software and models, see [THIRD_PARTY_NOTICES.en.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.en.md).

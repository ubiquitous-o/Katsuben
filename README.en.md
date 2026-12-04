<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="Katsuben icon">
</p>

<h1 align="center">Katsuben</h1>

<p align="center">
  <a href="README.md">日本語</a> | English
</p>

A screen recorder and editor for macOS. Katsuben adds zooms, input overlays, a camera overlay, an avatar, captions, and character voices to your recording, and exports the result as MP4.

- Requirements: macOS 15 or later, Apple Silicon
- Interface languages: Japanese, English

## Installation

A prebuilt app is not distributed at this time. Build Katsuben from source with Xcode (26 or later).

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
| Camera | A shape (circle, rounded, square) or a person cutout with the background removed. For shapes, the background behind the person can be replaced with an image and blurred. Position, size, margin, and outline are adjustable. In place of the camera, you can show an avatar that moves with the voice (a 2D character built from layered part images, or a 3D model in VRM format). Also available for recordings without camera video ([Avatar assets and terms of use](#avatar-assets-and-terms-of-use)) |
| Captions | Transcription with Whisper. Captions can be added, selected, moved, resized, and deleted in the timeline. Text editing and SRT export |
| Audio | Separate levels for microphone, system audio, and character voice. Synthesizes a character voice from the caption text and replaces the recorded audio |

- **Zoom**: zooms are added automatically right after recording. After changing the settings, use Regenerate Auto Zoom in the Zoom tab to apply them. Zooms you added manually are kept.
- **Camera cutout**: Katsuben detects the person area across the whole recording and positions the overlay based on that area. A negative margin places the overlay beyond the edge of the frame.
- **Avatar**: set it up in the Camera tab. For assets, animation, and terms, see [Avatar assets and terms of use](#avatar-assets-and-terms-of-use).
- **Captions and character voices**: the model is downloaded on first use (for AI Voice).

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
- A `.katsuben` project is a folder containing the project settings (`project.json`), screen video (`screen.mov`), microphone audio (`mic.m4a`), camera video (`camera.mov`), recorded input (`events.json`), character voices (`voice/`), and the avatar's 3D model and camera motion analysis (`avatar/`). 2D character materials are not included. Back up or move the whole folder.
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

Katsuben bundles one sample 3D model and body animations made for Katsuben (idle, talking, and greetings). No other assets (2D characters or 3D models) are bundled. It loads assets that you provide. **Review the terms of the assets you used before publishing a video.**

| Type | What can be loaded | Where it is stored |
|---|---|---|
| 2D Character | Character material folders (キャラ素材, "kyara-sozai") in the layout distributed at [nicotalk](http://www.nicotalk.com/) (as of its script Ver4), and folders in YukkuriMovieMaker4's animated character layout (動く立ち絵) | On this Mac only (`~/Library/Application Support/Katsuben/characters`). Not included in the project |
| 3D Model (VRM) | Files in VRM format (VRM 0.x / 1.0), or the bundled sample. Formats other than VRM are not supported | Inside the project (`.katsuben`); the sample uses the file inside the app. Imported files are also stored on this Mac (`~/Library/Application Support/Katsuben/avatar-models`) and can be chosen from the menu afterwards |

### Bundled sample 3D model

The Model menu in the Camera tab offers Choose File… and Use a Sample. The sample is the file distributed at [vrm-c/vrm-specification](https://github.com/vrm-c/vrm-specification/tree/master/samples), bundled unchanged.

| Model | Author | License | Credit |
|---|---|---|---|
| VRM1_Constraint_Twist_Sample | pixiv Inc. | [VRM Public License 1.0](https://vrm.dev/licenses/1.0/) | Not required (antisocial or hate use is not allowed) |

### Animation

| Animation | What it does |
|---|---|
| Automatic | The face (mouth, blinking, expression) moves with the loudness and intonation (pitch) of the voice and with the words in the captions. Joy, anger, sorrow, surprise, and questions are judged simply from words and marks (such as "!" and "?") in the captions; the meaning of sentences is not analyzed. The body of a 3D model moves with the body animations included in the app (idle while not speaking, talking while speaking, and a greeting at the end of the video). For 2D characters, a simple motion that follows the voice is used (adjust its amount with Body Sensitivity) |
| From Camera | Copies the mouth opening, blinking, expression (smile, raised brows), head direction, shoulder lean, and arm movement of the person in the camera video. The analysis runs entirely on the Mac (using the Vision framework in macOS). Parts that are not visible, and times when no person is visible, use automatic motion. The result is stored inside the project. Body Sensitivity sets how strongly the body movement is copied |

#### Body animations (3D model, Automatic)

- Body animations use the six included in Katsuben. All of them were made for Katsuben. There is no feature for importing animation files.

| Animation | When it is used |
|---|---|
| Idle | Repeated while not speaking |
| Nod, Present, Talking | Used in random order while speaking (the same one is not used twice in a row) |
| Wave, Bow | One of them is used at the end of the video |

- Speech starts from and returns to the idle pose smoothly. The same audio and edits always produce the same assignment.
- The closing greeting starts so that it finishes shortly before the video ends. If you change where the video ends by trimming or cutting, the greeting moves with it.
- Present raises the hand on the inner side of the screen: the hand on the viewer's left when the avatar is on the right side of the screen, and the hand on the viewer's right otherwise.
- Motions that spread or raise the arms are drawn beyond the avatar's area (the area set by its position and size).

- A 3D model gets mouth, expression, head, arm, and leg motion. The Framing slider sets how close the view is, from the full body to the face. Dragging the model in the preview turns it left/right and up/down (Reset returns it to the front). The Light Brightness slider sets the brightness of the light on the model; lower it when a light-colored model looks washed out.
- For a 2D character you can choose the combination of parts (body, face, hair, brows, eyes, mouth, back, other), a body to use while speaking, and eyes, brows, and a mouth to swap in for each emotion. The mouth and blinking move for parts that have open/closed frames (marked "animated" in the lists).
- 2D characters move as a whole (parts do not move separately). With From Camera, the mouth and blinking also follow the person in the video.

### Terms of use

- **Terms differ for each asset.** Follow the terms set by the asset's author for use in videos, commercial use (including monetization), credit, and modification.
- **Most character materials prohibit redistribution.** Katsuben therefore stores an imported material only on this Mac and does not include it in the project. To open the project on another Mac, import the material folder on that Mac as well. Do not pass the material itself to others.
- Materials distributed at nicotalk set conditions such as no commercial use (with exceptions such as ad revenue for individuals who do not belong to a company), a request to register the parent work, and compliance with the guidelines of the character's original work (for example, Touhou Project). Conditions differ by material and may change. Check the distribution page and the documents supplied with the material (they can be opened from the editor and the export sheet).
- Katsuben does not use the nicotalk script (キャラ素材スクリプト). It reads the folder layout (the naming rules for part folders and files) and renders the figure with its own code. Layouts introduced in script Ver5 and later (such as 服上 and 服下) and vowel-specific mouth shapes are not supported.
- A 3D model in VRM format can carry terms of use written by its author. Katsuben shows the terms stated in the loaded model (author, who may use it as an avatar, commercial use, credit, and so on) in the Camera tab of the editor and in the export sheet. For a model that requires credit, Show Credit in Video adds the credit to the video (while it is off, include the credit elsewhere, such as the video description). Some terms appear only on the distribution page, so check the distributor's description as well.
- **The bundled body animations were made for Katsuben.** They contain no data from other distributions.
- A 3D model you choose is copied into the project (`.katsuben`) and into the model library on this Mac (`~/Library/Application Support/Katsuben/avatar-models`). If you move or delete the original file, the project still opens, and the model can be chosen from Use an Imported Model in the Model menu. Imported 2D characters can be chosen from their menu in the same way. Do not share a project that contains an asset whose redistribution is not allowed.

### Where to find 3D models

VRM models can be found at sites such as [Open Source Avatars](https://www.opensourceavatars.com/en). Most collections are CC0, but some use other licenses such as CC-BY, so check the license of each model (collection) before use.

## Interface language

By default Katsuben follows the macOS language setting. To change it, choose Katsuben > Settings… (`⌘,`) and select a Language. The app's interface switches immediately. Standard menu bar items and save dialogs switch after you relaunch the app.

## License

Katsuben's source code is released under the [MIT License](LICENSE).

For third-party software and models, see [THIRD_PARTY_NOTICES.en.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.en.md).

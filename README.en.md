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
- Built with: Swift / SwiftUI / ScreenCaptureKit / AVFoundation / RealityKit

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
| Avatar | Shows a character whose mouth moves with the audio (the recorded microphone or the character voice) in place of the camera. Use a 2D character (a figure built from layered part images, in the nicotalk or YukkuriMovieMaker4 folder layout) or a 3D model (VRM format). For a 3D model, a slider sets the framing (from full body to face), and dragging the model in the preview turns it. Animation can be Automatic (the face follows the voice and the words in the captions; the body of a 3D model uses imported body animations while speaking) or From Camera (copies the mouth, eyes, expression, head, shoulders, and arms of the person in the camera video). Also available for recordings without camera video. Position, size, margins, and mouth sensitivity are adjustable. One sample 3D model is bundled ([Avatar assets and terms of use](#avatar-assets-and-terms-of-use)) |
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

## Avatar assets and terms of use

Katsuben bundles one sample 3D model and body animations made for Katsuben (idle, talking, greetings, and so on). No other assets (2D characters, 3D models, or body animations from other sources) are bundled. It loads assets that you provide. **Review the terms of the assets you used before publishing a video.**

| Type | What can be loaded | Where it is stored |
|---|---|---|
| 2D Character | Character material folders (キャラ素材, "kyara-sozai") in the layout distributed at [nicotalk](http://www.nicotalk.com/) (as of its script Ver4), and folders in YukkuriMovieMaker4's animated character layout (動く立ち絵) | On this Mac only (`~/Library/Application Support/Katsuben/characters`). Not included in the project |
| 3D Model (VRM) | Files in VRM format (VRM 0.x / 1.0), or the bundled sample. Formats other than VRM are not supported | Inside the project (`.katsuben`); the sample uses the file inside the app. Imported files are also stored on this Mac (`~/Library/Application Support/Katsuben/avatar-models`) and can be chosen from the menu afterwards |
| Body animations (for 3D models) | The bundled animations. To add more: binary FBX files that use the Mixamo skeleton (mixamorig), such as animations downloaded from [Mixamo](https://www.mixamo.com/) | On this Mac only (`~/Library/Application Support/Katsuben/animations`). Not included in the project |

### Bundled sample 3D model

The Model menu in the Camera tab offers Choose File… and Use a Sample. The sample is the file distributed at [vrm-c/vrm-specification](https://github.com/vrm-c/vrm-specification/tree/master/samples), bundled unchanged.

| Model | Author | License | Credit |
|---|---|---|---|
| VRM1_Constraint_Twist_Sample | pixiv Inc. | [VRM Public License 1.0](https://vrm.dev/licenses/1.0/) | Not required (antisocial or hate use is not allowed) |

### Animation

| Animation | What it does |
|---|---|
| Automatic | The face (mouth, blinking, expression) moves with the loudness and intonation (pitch) of the voice and with the words in the captions. Joy, anger, sorrow, surprise, and questions are judged simply from words and marks (such as "!" and "?") in the captions; the meaning of sentences is not analyzed. The body of a 3D model uses the idle animation while not speaking and talking animations while speaking. For 2D characters, a simple motion that follows the voice is used |
| From Camera | Copies the mouth opening, blinking, expression (smile, raised brows), head direction, shoulder lean, and arm movement of the person in the camera video. The analysis runs entirely on the Mac (using the Vision framework in macOS). Parts that are not visible, and times when no person is visible, use automatic motion. The result is stored inside the project. Body Sensitivity sets how strongly the body movement is copied |

#### Body animations (3D model, Automatic)

- Katsuben includes body animations (idle, three talking motions, wave, bow, nod, think, joy, surprise, two presenting motions, refusal, and sorrow). All of them were made for Katsuben and work without any additional assets.
- To add animations, open the Body Animations menu in the Camera tab, choose Choose Files…, and select FBX files (or a folder that contains them). Imported animations are used for the situations they cover, and the bundled animations for the rest. Binary FBX files that use the Mixamo skeleton (mixamorig) are supported. Only the bone motion is read; the mesh and images inside the FBX are not used.
- What each animation is used for is judged from its file name. A file with none of the words below is used as a talking gesture.

| Words in the file name (examples) | Used for |
|---|---|
| Talking and others (anything not listed below) | Talking (used in turn while speaking) |
| Idle, Breathing | Idle (repeated while not speaking) |
| Waving, Greeting, Hello, Bow | Greetings ("hello", "welcome", "thanks for watching", and so on) |
| Agreeing, Nod, Yes | Agreement (a caption that starts with "yes", "right", and so on) |
| Thoughtful, Thinking, Shrug | Thinking and questions ("?") |
| Happy, Cheering, Clapping | Joy |
| Crazy, Surprised, Shocked | Surprise |
| Dismissing, Angry, Shaking, No | Refusal and anger |
| Sad, Crying, Defeated | Sorrow |
| Forward, Pointing, Presenting | Explaining and emphasis ("this is", "first", "important", and so on) |

- While not speaking, the idle animation repeats. Speech starts from and returns to the idle pose smoothly. The same audio, captions, and files always produce the same assignment.
- Imported files are stored only on this Mac and are not included in the project. To open the project on another Mac, import the files on that Mac as well. To delete files, use Show in Finder in the menu and delete them in Finder.

- A 3D model gets mouth, expression, head, arm, and leg motion. The Framing slider sets how close the view is, from the full body to the face. Dragging the model in the preview turns it left/right and up/down (Reset returns it to the front).
- For a 2D character you can choose the combination of parts (body, face, hair, brows, eyes, mouth, back, other), a body to use while speaking, and eyes, brows, and a mouth to swap in for each emotion. The mouth and blinking move for parts that have open/closed frames (marked "animated" in the lists).
- 2D characters move as a whole (parts do not move separately). With From Camera, the mouth and blinking also follow the person in the video.

### Terms of use

- **Terms differ for each asset.** Follow the terms set by the asset's author for use in videos, commercial use (including monetization), credit, and modification.
- **Most character materials prohibit redistribution.** Katsuben therefore stores an imported material only on this Mac and does not include it in the project. To open the project on another Mac, import the material folder on that Mac as well. Do not pass the material itself to others.
- Materials distributed at nicotalk set conditions such as no commercial use (with exceptions such as ad revenue for individuals who do not belong to a company), a request to register the parent work, and compliance with the guidelines of the character's original work (for example, Touhou Project). Conditions differ by material and may change. Check the distribution page and the documents supplied with the material (they can be opened from the editor and the export sheet).
- Katsuben does not use the nicotalk script (キャラ素材スクリプト). It reads the folder layout (the naming rules for part folders and files) and renders the figure with its own code. Layouts introduced in script Ver5 and later (such as 服上 and 服下) and vowel-specific mouth shapes are not supported.
- A 3D model in VRM format can carry terms of use written by its author. Katsuben shows the terms stated in the loaded model (author, who may use it as an avatar, commercial use, credit, and so on) in the Camera tab of the editor and in the export sheet. For a model that requires credit, Show Credit in Video adds the credit to the video (while it is off, include the credit elsewhere, such as the video description). Some terms appear only on the distribution page, so check the distributor's description as well.
- **The bundled body animations were made for Katsuben. Animation files from other sources are not bundled.** Mixamo (Adobe) animations may be used in works such as videos, but redistributing the animation files themselves as assets is not permitted (see [the guidance on Adobe Community](https://community.adobe.com/t5/mixamo-discussions/mixamo-faq-licensing-royalties-ownership-eula-and-tos/td-p/13234775); check the distributor's terms for the current conditions). Katsuben therefore stores imported files only on this Mac and does not include them in the project. For animations from other sources, follow the terms of that source.
- A 3D model you choose is copied into the project (`.katsuben`) and into the model library on this Mac (`~/Library/Application Support/Katsuben/avatar-models`). If you move or delete the original file, the project still opens, and the model can be chosen from Use an Imported Model in the Model menu. Imported 2D characters can be chosen from their menu in the same way. Do not share a project that contains an asset whose redistribution is not allowed.

### Where to find 3D models

VRM models can be found at sites such as [Open Source Avatars](https://www.opensourceavatars.com/en). Most collections are CC0, but some use other licenses such as CC-BY, so check the license of each model (collection) before use.

## Build and run

Xcode 26 or later (Swift 6.2 or later) is required.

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
- **Project format**: a `.katsuben` project is a folder containing `project.json`, `screen.mov`, `mic.m4a`, `camera.mov`, `events.json`, `voice/`, and `avatar/`. `avatar/` holds the avatar's 3D model and the camera motion analysis (2D character materials and body animations are not included).
- **Projects from other people**: files outside the project folder are never read. Media whose file name contains `../` or links outside the folder is ignored.
- **Interface strings**: written in code as Japanese and English pairs, `L("日本語", "English")`.

## License

Katsuben's source code is released under the [MIT License](LICENSE).

For third-party software and models, see [THIRD_PARTY_NOTICES.en.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.en.md). For the pre-distribution checklist, see [docs/distribution-checklist.md](docs/distribution-checklist.md) (Japanese).

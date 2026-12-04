# Katsuben: Third-Party Software and Voice Terms

Last checked: 2026-12-04. Terms can change. Review the original documents linked below before publishing a video. The Japanese version of this document is the source of truth; this is a translation.

## 1. Software included in the app

### Argmax OSS (WhisperKit / TTSKit) 1.1.1
- Used for: transcription (WhisperKit), on-device AI voice (TTSKit)
- License: MIT License
- Copyright (c) 2024 argmax, inc.
- Full text: "Argmax OSS (WhisperKit / TTSKit) LICENSE" in this window
- Source: https://github.com/argmaxinc/WhisperKit

Parts of Argmax OSS are based on swift-transformers (Copyright 2022 Hugging Face SAS, Apache License 2.0). The notice and the full text of the Apache License 2.0 are in "Argmax OSS NOTICES" in this window.

### VRMKit 0.11.0
- Used for: loading and rendering 3D avatar models (VRM format)
- License: MIT License
- Copyright (c) 2018 Tatsuya Tanaka
- Full text: "VRMKit LICENSE" in this window
- Source: https://github.com/tattn/VRMKit

## 2. Downloaded on use (not included in the app)

| Item | When | Source | License |
|---|---|---|---|
| Whisper model | The first time you transcribe | argmaxinc/whisperkit-coreml (Hugging Face) | MIT. The original Whisper (OpenAI) code and weights are also MIT |
| Qwen3-TTS model | The first time you generate a voice with AI Voice | argmaxinc/ttskit-coreml (Hugging Face) | The original model (Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice) is Apache License 2.0. No license statement was found on the converted model's page (unverified) |

Stored in: `~/Library/Application Support/Katsuben/models`

## 3. Software Katsuben works with (not included in the app)

### VOICEVOX
Katsuben does not bundle VOICEVOX. You install and launch the VOICEVOX app yourself, and Katsuben sends text to the VOICEVOX instance running on the same Mac (by default `http://127.0.0.1:50021`) and receives audio. You agree to the VOICEVOX terms of use when you install VOICEVOX.

- VOICEVOX: https://voicevox.hiroshiba.jp/
- Terms of use: https://voicevox.hiroshiba.jp/term/

### AquesTalkPlayer
Katsuben bundles neither the AquesTalk libraries nor AquesTalkPlayer. You install the AquesTalkPlayer app (AQUEST Corp.) yourself, and Katsuben runs the AquesTalkPlayer on the same Mac from the command line, without showing its window, and receives an audio file. The AquesTalkPlayer terms apply to you when you obtain and use AquesTalkPlayer.

- AquesTalkPlayer: https://www.a-quest.com/products/aquestalkplayer.html

## 4. Conditions for using voices in videos

### VOICEVOX (character voices)
- **A credit is required.** It must make clear that VOICEVOX was used and which character was used.
  - Examples: `VOICEVOX:ずんだもん`, `VOICEVOX:四国めたん`
  - Some characters use a different format, for example `VOICEVOX:もち子(cv 明日葉よもぎ)` and `VOICEVOX:Voidoll(CV:丹下桜)`
  - For a video, put the credit in the video or in its description. The terms do not specify where. If you publish somewhere without a description field, show the credit in the video.
  - In Katsuben, Show Credit in Video (the Audio tab in the editor, and the export sheet) adds the credit to the video automatically. If you turn it off, you need to add the credit yourself.
- Both commercial and non-commercial use are allowed, but **the conditions differ by character**.
  - Some require prior approval for use involving a company (for example 青山龍星, もち子さん)
  - Some are limited to personal non-commercial use (for example No.7, ユーレイちゃん)
- Some uses are prohibited. For ずんだもん and 四国めたん these include uses contrary to public order and morals, political or religious activity, get-rich-quick information products, spreading false information, and others.
- Using a voice without a credit requires a paid agreement with the rights holder (per the terms for ずんだもん and 四国めたん).
- If you let someone else use the generated audio, you must require them to follow the same conditions.
- Decompiling and reverse engineering are prohibited.

For the exact conditions, use Show Character Terms of Use in the editor, which displays the text held by the VOICEVOX app.

Sources:
- VOICEVOX terms of use https://voicevox.hiroshiba.jp/term/
- VOICEVOX voice model terms https://github.com/VOICEVOX/voicevox_vvm/blob/main/TERMS.txt
- Voice terms for ずんだもん, 四国めたん and others https://zunko.jp/con_ongen_kiyaku.html

### AI Voice (Qwen3-TTS)
- The model is licensed under the Apache License 2.0. The model card did not state any restriction on the use of generated audio or any credit requirement.
- Noting in the video description that the voice is AI-generated is recommended (a suggestion from Katsuben, not a requirement of the license).

Source: https://huggingface.co/Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice

### AquesTalk (AquesTalkPlayer)
- **It is free only for personal, non-commercial use** (no direct or indirect commercial purpose).
- A use license from AQUEST is required if any of the following applies.
  - Use by a company, sole proprietor, school, or organization, or a video made at their request
  - A video with ads enabled, a video in a monetization program, or a video that is sold
  - A video meant to promote a product or service, or to lead viewers to monetized videos or sites
- One use license is required for each Mac used. The license key is set in AquesTalkPlayer.
- The AQUEST pages did not state a requirement to credit the voice in videos.
- Using generated audio as training data for generative AI and distributing or publishing the result to others is prohibited.

Check the AQUEST pages for the exact conditions and prices (checked on 2026-12-04; the pages are in Japanese).

Sources:
- Use in videos https://www.a-quest.com/licence_video.html
- Personal use https://www.a-quest.com/licence_free.html
- Licenses https://www.a-quest.com/licence.html

## 5. Transcription (Whisper)
There is no credit requirement for generated captions. Whisper's code and models are under the MIT License.

Source: https://github.com/openai/whisper

## 6. Avatar assets

Katsuben bundles one sample 3D model and body animations made for Katsuben. No other assets (2D characters or 3D models) are bundled. It loads assets that you provide.

### Sample 3D model (included in the app)

| Model | Author | License | Credit | Source |
|---|---|---|---|---|
| VRM1_Constraint_Twist_Sample | pixiv Inc. ((c) 2022 pixiv Inc.) | VRM Public License 1.0 | Not required | https://github.com/vrm-c/vrm-specification/tree/master/samples/VRM1_Constraint_Twist_Sample |

- Under the terms its author wrote into the file, it allows redistribution, use as an avatar by everyone, commercial use including by corporations, and modification (including redistribution of modified versions). The file is bundled unchanged from the source.
- Credit is not required. Antisocial or hate use is not allowed.
- All items of the terms are shown in the Camera tab of the editor when a model is selected. Full license text: https://vrm.dev/licenses/1.0/

- **Terms differ for each asset.** Follow the terms set by the asset's author for use in videos, commercial use (including monetization), credit, and modification.

### 2D characters
- Character material folders (キャラ素材, "kyara-sozai") in the layout distributed at nicotalk (as of its script Ver4) and folders in YukkuriMovieMaker4's animated character layout (動く立ち絵) can be imported.
- Katsuben does not use the nicotalk script (キャラ素材スクリプト). It reads the folder layout (the naming rules for part folders and files) and renders the figure with its own code.
- **Most character materials prohibit redistribution.** An imported material is stored only on this Mac (`~/Library/Application Support/Katsuben/characters`) and is not included in the project (`.katsuben`). Do not pass the material itself to others.
- Materials distributed at nicotalk set conditions such as no commercial use (with exceptions such as ad revenue for individuals who do not belong to a company), a request to register the parent work, and compliance with the guidelines of the character's original work. Conditions differ by material and may change. Check the distribution page and the documents supplied with the material.

### 3D models (VRM format)
- Only 3D models in VRM format (VRM 0.x / 1.0) can be loaded.
- A model can carry terms of use written by its author. Katsuben shows the terms stated in the loaded model (author, who may use it as an avatar, commercial use, credit, and so on) in the Camera tab of the editor and in the export sheet. Some items may be missing, and some terms appear only on the distribution page, so check the distributor's description as well.
- For a model that requires credit (Credit: Required in VRM 1.0, or a CC BY family license in VRM 0.x), Katsuben prepares the credit text automatically. With Show Credit in Video on, it appears in the video. While it is off, include the credit elsewhere, such as the video description.

### Where 3D models are stored
- The 3D model you choose is copied into the project (`.katsuben`) and onto this Mac (`~/Library/Application Support/Katsuben/avatar-models`). Sharing the project also shares the model. Do not share a project that contains an asset whose redistribution is not allowed.

### Body animations (for 3D models)
- The body animations included in the app (idle, talking, and greetings) were made for Katsuben (they are part of Katsuben's code, under the MIT License). They contain no data from other distributions.
- There is no feature for importing animation files.

### Camera video analysis
- When From Camera is selected for Animation, the joint positions and the shape of the face (mouth, eyes, brows) of the person in the camera video are read with the Vision framework in macOS. The analysis runs on this Mac, and neither the video nor the result is sent anywhere. The result (joint directions and numbers such as mouth opening and eye closure) is stored inside the project (`avatar/camera-motion.plist`). No face image or identifying feature is stored.

Sources: VRM license items https://vrm.dev/licenses/1.0/ ; nicotalk script terms (キャラ素材スクリプト利用規約) http://www.nicotalk.com/kiyaku.html ; YukkuriMovieMaker4 animated characters (動く立ち絵) https://manjubox.net/ymm4/faq/立ち絵機能/動く立ち絵の作り方/

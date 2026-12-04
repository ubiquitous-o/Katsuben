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

## 5. Transcription (Whisper)
There is no credit requirement for generated captions. Whisper's code and models are under the MIT License.

Source: https://github.com/openai/whisper

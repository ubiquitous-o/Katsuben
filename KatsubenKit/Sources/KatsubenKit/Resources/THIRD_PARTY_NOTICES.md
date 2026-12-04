# Katsuben：第三者のソフトウェアと音声の利用条件

確認日：2026-12-04。規約は変更される場合があります。動画を公開する前に、リンク先の原文を確認してください。

## 1. アプリに含まれるソフトウェア

### Argmax OSS（WhisperKit / TTSKit）1.1.1
- 用途：文字起こし（WhisperKit）、オンデバイス AI 音声（TTSKit）
- ライセンス：MIT License
- Copyright (c) 2024 argmax, inc.
- 全文：この画面の「Argmax OSS（WhisperKit / TTSKit）LICENSE」
- 入手元：https://github.com/argmaxinc/WhisperKit

Argmax OSS の一部は swift-transformers（Copyright 2022 Hugging Face SAS、Apache License 2.0）に基づいています。表示と Apache License 2.0 の全文は、この画面の「Argmax OSS NOTICES」に掲載しています。

## 2. 使用時にダウンロードされるもの（アプリには含まれません）

| 対象 | タイミング | 入手元 | ライセンス |
|---|---|---|---|
| Whisper モデル | 初回の文字起こし時 | argmaxinc/whisperkit-coreml（Hugging Face） | MIT。元の Whisper（OpenAI）もコードと重みが MIT |
| Qwen3-TTS モデル | 「AI 音声」での初回の音声生成時 | argmaxinc/ttskit-coreml（Hugging Face） | 元のモデル（Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice）は Apache License 2.0。変換版のページにはライセンス表記が確認できませんでした（未確認） |

保存先：`~/Library/Application Support/Katsuben/models`

## 3. 連携するソフトウェア（アプリには含まれません）

### VOICEVOX
Katsuben は VOICEVOX を同梱していません。利用者が VOICEVOX アプリをインストールして起動し、Katsuben は同じ Mac 上で動作している VOICEVOX（既定 `http://127.0.0.1:50021`）にテキストを送信して音声を受け取ります。VOICEVOX の利用規約には、利用者が VOICEVOX をインストールする際に同意します。

- VOICEVOX：https://voicevox.hiroshiba.jp/
- 利用規約：https://voicevox.hiroshiba.jp/term/

## 4. 音声を動画で使用する際の条件

### VOICEVOX（キャラクター音声）
- **クレジット表記が必要です**。VOICEVOX を使用したことと、キャラクター名がわかるように記載します。
  - 例：`VOICEVOX:ずんだもん`、`VOICEVOX:四国めたん`
  - 表記形式が異なるキャラクターがあります。例：`VOICEVOX:もち子(cv 明日葉よもぎ)`、`VOICEVOX:Voidoll(CV:丹下桜)`
  - 動画の場合は、動画内または概要欄に記載します。規約は記載場所までは定めていません。概要欄のない場所で使用する場合は、動画内に表示してください。
  - Katsuben では「動画にクレジットを表示」（編集画面の「音声」タブ、書き出し画面）により、動画内に自動で表示できます。オフにした場合は、別途記載が必要です。
- 商用・非商用のどちらでも使用できます。ただし、**条件はキャラクターごとに異なります**。
  - 法人が関わる利用に事前確認が必要なもの（例：青山龍星、もち子さん）
  - 個人の非商用利用に限定されるもの（例：No.7、ユーレイちゃん）
- 禁止されている利用があります。ずんだもん・四国めたんの場合：公序良俗に反する利用、政治活動・宗教活動、情報商材、虚偽の情報の発信、ほか。
- クレジット表記なしで使用する場合は、権利者との有償契約が必要です（ずんだもん・四国めたんの規約）。
- 生成した音声を第三者に使用させる場合は、その第三者にも同じ条件の遵守を求める必要があります。
- 逆コンパイルおよびリバースエンジニアリングは禁止されています。

正確な条件は、編集画面の「キャラクターの利用規約を表示」で確認できます（VOICEVOX アプリが保持している本文を表示します）。

出典：
- VOICEVOX 利用規約 https://voicevox.hiroshiba.jp/term/
- VOICEVOX 音声モデルの利用規約 https://github.com/VOICEVOX/voicevox_vvm/blob/main/TERMS.txt
- ずんだもん・四国めたんほかの音源利用規約 https://zunko.jp/con_ongen_kiyaku.html

### AI 音声（Qwen3-TTS）
- モデルは Apache License 2.0 です。モデルの説明ページには、生成した音声の利用に関する制限やクレジット表記の義務は記載されていませんでした。
- AI 生成音声であることを、動画の説明に記載することを推奨します（Katsuben からの提案であり、規約上の義務ではありません）。

出典：https://huggingface.co/Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice

## 5. 文字起こし（Whisper）
生成した字幕にクレジット表記の義務はありません。Whisper のコードとモデルは MIT License です。

出典：https://github.com/openai/whisper

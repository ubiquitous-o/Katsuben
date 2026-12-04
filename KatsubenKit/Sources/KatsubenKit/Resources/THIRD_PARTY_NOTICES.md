# Katsuben：他者のソフトウェアと、声の利用条件

確認日：2026-12-04。規約は変わることがある。動画を公開する前に、リンク先の原文を確かめて。

## 1. アプリに入っているソフトウェア

### Argmax OSS（WhisperKit / TTSKit）1.1.1
- 用途：文字起こし（WhisperKit）、Mac 内 AI 音声（TTSKit）
- ライセンス：MIT License
- Copyright (c) 2024 argmax, inc.
- 全文：この画面の「Argmax OSS（WhisperKit / TTSKit）LICENSE」
- 入手元：https://github.com/argmaxinc/WhisperKit

Argmax OSS の一部は swift-transformers（Copyright 2022 Hugging Face SAS、Apache License 2.0）をもとにしている。表示と Apache License 2.0 の全文は、この画面の「Argmax OSS NOTICES」。

## 2. 使うときにダウンロードするもの（アプリには入っていない）

| もの | いつ | 入手元 | ライセンス |
|---|---|---|---|
| Whisper モデル | 初めて文字起こしするとき | argmaxinc/whisperkit-coreml（Hugging Face） | MIT。元の Whisper（OpenAI）もコードと重みが MIT |
| Qwen3-TTS モデル | 初めて「AI 音声」で声を作るとき | argmaxinc/ttskit-coreml（Hugging Face） | 元のモデル（Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice）は Apache License 2.0。変換版のページにはライセンス表記が見当たらなかった（未確認） |

保存先：`~/Library/Application Support/Katsuben/models`

## 3. 連携するが、入っていないもの

### VOICEVOX
Katsuben は VOICEVOX を同梱していない。使う人が VOICEVOX アプリを自分で入れて起動し、Katsuben はこの Mac の中で動いている VOICEVOX（既定 `http://127.0.0.1:50021`）に文面を送って音声を受け取る。VOICEVOX の利用規約には、使う人が VOICEVOX を入れるときに同意する。

- VOICEVOX：https://voicevox.hiroshiba.jp/
- 利用規約：https://voicevox.hiroshiba.jp/term/

## 4. 声を動画に使うときの条件

### VOICEVOX（キャラクターの声）
- **クレジット表記が必要**。VOICEVOX を使ったことと、キャラクター名がわかるように書く。
  - 例：`VOICEVOX:ずんだもん`、`VOICEVOX:四国めたん`
  - 形が違うキャラクターがある。例：`VOICEVOX:もち子(cv 明日葉よもぎ)`、`VOICEVOX:Voidoll(CV:丹下桜)`
  - 動画なら、動画の中か概要欄に書く。規約は書く場所までは決めていない。概要欄が無い場所で使うなら、動画の中に入れる。
  - Katsuben は「動画にクレジットを入れる」（編集画面の「音声」タブ、書き出し画面）で、動画の隅に自動で入れられる。オフにしたときは自分で書く。
- 商用・非商用どちらでも使える。ただし**キャラクターごとに条件が違う**。
  - 企業が関わる利用に事前の確認が要るもの（例：青山龍星、もち子さん）
  - 個人の非商用に限るもの（例：No.7、ユーレイちゃん）
- 禁止されている使い方がある。ずんだもん・四国めたんの場合：公序良俗に反する利用、政治活動・宗教活動、情報商材、嘘やフェイク、ほか。
- クレジットを書かずに使う場合は、権利者との有料の契約が要る（ずんだもん・四国めたんの規約）。
- 作った音声を他の人に使わせるときは、その人にも同じ条件を守ってもらう。
- 逆コンパイルやリバースエンジニアリングは禁止。

正確な条件は、編集画面の「このキャラクターの利用規約を見る」で確かめられる（VOICEVOX アプリが持っている文面を表示する）。

出典：
- VOICEVOX 利用規約 https://voicevox.hiroshiba.jp/term/
- VOICEVOX 音声モデルの利用規約 https://github.com/VOICEVOX/voicevox_vvm/blob/main/TERMS.txt
- ずんだもん・四国めたんほかの音源利用規約 https://zunko.jp/con_ongen_kiyaku.html

### AI 音声（Qwen3-TTS）
- モデルは Apache License 2.0。モデルの説明ページには、作った音声の使い方についての制限やクレジットの義務は書かれていなかった。
- AI で作った声であることを、動画の説明に書いておくのをすすめる（Katsuben からの提案。規約上の義務ではない）。

出典：https://huggingface.co/Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice

## 5. 文字起こし（Whisper）
作った字幕にクレジットの義務は無い。Whisper のコードとモデルは MIT License。

出典：https://github.com/openai/whisper

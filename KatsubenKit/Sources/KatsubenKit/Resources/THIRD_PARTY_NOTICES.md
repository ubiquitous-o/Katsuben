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

### VRMKit 0.11.0
- 用途：アバターの 3D モデル（VRM 形式）の読み込みと描画
- ライセンス：MIT License
- Copyright (c) 2018 Tatsuya Tanaka
- 全文：この画面の「VRMKit LICENSE」
- 入手元：https://github.com/tattn/VRMKit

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

### AquesTalkPlayer
Katsuben は AquesTalk のライブラリも AquesTalkPlayer も同梱していません。利用者が AquesTalkPlayer アプリ（株式会社アクエスト）をインストールし、Katsuben は同じ Mac 上の AquesTalkPlayer を、画面を表示しないコマンド実行で呼び出して音声ファイルを受け取ります。AquesTalkPlayer の利用条件には、利用者が AquesTalkPlayer を入手して使用する際に従います。

- AquesTalkPlayer：https://www.a-quest.com/products/aquestalkplayer.html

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

### AquesTalk（AquesTalkPlayer）
- **無償で使用できるのは、個人が非営利目的で使用する場合に限られます**（直接・間接を問わず、営利を目的としない場合）。
- 次のいずれかに当てはまる場合は、アクエストの使用ライセンスの購入が必要です。
  - 会社・個人事業・学校・団体での使用、またはそれらの依頼で作成する動画
  - 広告を設定する動画、収益化プログラムに参加する動画、販売する動画
  - 商品・サービスの宣伝や、収益化している動画・サイトへの誘導を目的とする動画
- 使用ライセンスは、使用する Mac の台数分が必要です。ライセンスキーは AquesTalkPlayer で設定します。
- アクエストのページには、動画へのクレジット表記の義務は記載されていませんでした。
- 生成した音声を、生成 AI などの学習データに使用し、その結果を第三者に配布・公開することは禁止されています。

正確な条件と価格は、アクエストのページで確認してください（2026-12-04 確認）。

出典：
- 動画での利用 https://www.a-quest.com/licence_video.html
- 個人利用の規定 https://www.a-quest.com/licence_free.html
- ライセンス https://www.a-quest.com/licence.html

## 5. 文字起こし（Whisper）
生成した字幕にクレジット表記の義務はありません。Whisper のコードとモデルは MIT License です。

出典：https://github.com/openai/whisper

## 6. アバターに使用する素材

Katsuben は、サンプルの 3D モデル 1 点と、Katsuben のために作成した体のアニメーションを同梱しています。それ以外の素材（キャラ素材、動く立ち絵、3D モデル）は同梱していません。利用者が用意した素材を読み込みます。

### サンプルの 3D モデル（アプリに含まれます）

| モデル | 作者 | ライセンス | クレジット表記 | 入手元 |
|---|---|---|---|---|
| VRM1_Constraint_Twist_Sample | pixiv Inc.（(c) 2022 pixiv Inc.） | VRM Public License 1.0 | 不要 | https://github.com/vrm-c/vrm-specification/tree/master/samples/VRM1_Constraint_Twist_Sample |

- 作者がファイルに記載した条件で、再配布、アバターとしての使用（全員）、法人を含む商用利用、改変（改変後の再配布を含む）が許可されています。ファイルは、入手元のものを変更せずに同梱しています。
- クレジット表記は求められていません。反社会的・憎悪表現での使用は許可されていません。
- 条件の全項目は、モデルを選択したときに、編集画面の「カメラ」タブに表示します。ライセンスの原文：https://vrm.dev/licenses/1.0/

- **利用条件は素材ごとに異なります**。動画での使用、商用利用（収益化を含む）、クレジット表記、改変の可否は、素材の作者が定めた条件に従ってください。

### キャラ素材・動く立ち絵
- nicotalk＆キャラ素材配布所の「キャラ素材」（キャラ素材スクリプト Ver4 相当の構成）のフォルダと、ゆっくり MovieMaker4 の「動く立ち絵」のフォルダを読み込めます。
- Katsuben は、「キャラ素材スクリプト」を使用していません。フォルダの構成（部品のフォルダ名とファイル名の規則）を読み取り、独自に描画しています。
- **キャラ素材の多くは、再配布（二次配布）を禁止しています**。読み込んだ素材は、この Mac の中（`~/Library/Application Support/Katsuben/characters`）にだけ保存し、プロジェクト（`.katsuben`）には含めません。素材そのものを第三者に渡さないでください。
- nicotalk＆キャラ素材配布所で配布されている素材には、商用利用の禁止（企業に所属しない個人の広告収益は許可、など）、親作品登録の依頼、キャラクターの原作のガイドラインへの準拠といった条件が定められています。条件は素材ごとに異なり、変更されることがあります。配布ページと、素材に付属の文書を確認してください。

### 3D モデル（VRM 形式）
- 3D モデルは、VRM 形式（VRM 0.x / 1.0）のみ読み込めます。
- 作者が利用条件を記載できます。Katsuben は、読み込んだモデルに記載された条件（作者、アバターとして使用できる人、商用利用、クレジット表記ほか）を、編集画面の「カメラ」タブと書き出し画面に表示します。記載のない項目や、配布ページにのみ書かれた条件もあります。配布元の説明もあわせて確認してください。
- クレジット表記が必要なモデル（VRM 1.0 で「クレジット表記：必要」、VRM 0.x で CC BY 系のライセンス）では、表記の文面を自動で用意します。「動画にクレジットを表示」をオンにすると動画内に表示します。オフの場合は、概要欄などに記載してください。

### 3D モデルの保存先
- 選択した 3D モデルは、プロジェクト（`.katsuben`）の中と、この Mac の中（`~/Library/Application Support/Katsuben/avatar-models`）にコピーされます。プロジェクトを第三者に渡すと、素材も渡ることになります。再配布が許可されていない素材を含むプロジェクトは、共有しないでください。

### 体のアニメーション（3D モデル用）
- アプリに入っている体のアニメーション（待機、会話、あいさつ）は、Katsuben のために作成したものです（Katsuben のコードの一部で、MIT ライセンス）。ほかの配布物のデータは含みません。
- アニメーションのファイルを読み込む機能はありません。

### カメラ映像の解析
- アニメーションで「カメラ映像から」を選択すると、カメラ映像に映っている人の関節の位置と、顔の形（口・目・眉）を、macOS の Vision で読み取ります。解析はこの Mac の中で行い、映像や解析結果を外部に送信しません。解析結果（関節の向きと、口の開き・目の閉じ具合などの数値）は、プロジェクトの中（`avatar/camera-motion.plist`）に保存します。顔の画像や、個人を識別するための特徴は保存しません。

出典：VRM の利用条件の項目 https://vrm.dev/licenses/1.0/ 、キャラ素材スクリプト利用規約 http://www.nicotalk.com/kiyaku.html 、ゆっくり MovieMaker4 の「動く立ち絵」 https://manjubox.net/ymm4/faq/立ち絵機能/動く立ち絵の作り方/

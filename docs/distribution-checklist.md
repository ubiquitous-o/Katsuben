# Katsuben を配る前の確認リスト

確認日：2026-12-04。これは調べた結果のメモで、法律の助言ではない。有料で配る・会社として配る場合は、各権利者に確かめること。

使う人に見せる文書は [THIRD_PARTY_NOTICES.md](../KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.md)。アプリの中では メニュー「Katsuben」→「ライセンスと謝辞…」で開く。

## いまの構成と、配るときの義務

| 部品 | アプリに入るか | 配るときにやること | 状態 |
|---|---|---|---|
| Argmax OSS（WhisperKit / TTSKit、MIT） | 入る | 著作権表示と MIT の全文を一緒に届ける | 済（アプリ内に同梱） |
| swift-transformers 由来部分（Apache 2.0） | 入る | 表示と Apache 2.0 の全文を一緒に届ける | 済（NOTICES を同梱） |
| Whisper モデル（MIT） | 入らない（初回ダウンロード） | 再配布しないので義務なし。出どころを明記 | 済 |
| Qwen3-TTS モデル（Apache 2.0） | 入らない（初回ダウンロード） | 同上 | 済。変換版のライセンス表記は未確認 |
| VOICEVOX | 入らない（別アプリと連携） | 再配布しないので義務なし。使う人にクレジットと規約を伝える | 済（編集画面・書き出し画面に表示） |
| AquesTalkPlayer（アクエストの公式アプリ） | 入らない（別アプリをコマンド実行で呼ぶ。AquesTalk のライブラリも入れない） | 再配布しないので義務なし。使う人に利用条件（無償は個人の非営利だけ）を伝える。**公開の前にアクエストへ確かめる**（下の項目） | 注意書きは済。確認は未 |
| VRMKit（MIT） | 入る | 著作権表示と MIT の全文を一緒に届ける | 済（アプリ内に同梱） |
| サンプルの 3D モデル（VRM1_Constraint_Twist_Sample。VRM Public License 1.0） | 入る | 作者・ライセンス・入手元を示す。ファイルは変更しない。クレジット表記は求められていない | 済（注意書きに記載） |
| 同梱の体のアニメーション（待機・会話・あいさつ。ファイルを読み込む機能は無い） | 入る（コードで作る。ファイルは無い） | Katsuben のために作成したもの。ほかの配布物のデータを写していない。MIT | 済 |
| キャラ素材（nicotalk の「キャラ素材」、YMM4 の「動く立ち絵」） | 入らない（使う人が読み込む。プロジェクトにも入れない） | 再配布しないので素材の義務なし。使う人に規約を伝える。**公開の前に nicotalk へ一報する**（下の項目） | 注意書きは済。連絡は未 |
## まだ決まっていない・確かめていないこと

- [x] **Katsuben 自身のライセンス**（2026-12-04 に決定）。MIT License。リポジトリ直下の `LICENSE` に置いた。
- [ ] **argmaxinc/ttskit-coreml のライセンス**。Hugging Face のページに表記が無かった。Argmax に確かめるか、表記が付くのを待つ。
- [x] **署名と公証**（2026-12-04 に決定）。GitHub にアプリを置くだけにして、App Store には出さない。Developer ID の署名と公証はしない。アドホック署名のまま配る。
  - 使う人に伝えること：初回は「開けません」と出るので、システム設定 →「プライバシーとセキュリティ」→「このまま開く」。新しい版を入れたら、画面収録と入力監視の許可を付け直す（`tccutil reset ScreenCapture dev.katsuben.Katsuben` のあと許可）。
  - 配る用のビルドは `Config/Local.xcconfig` が無い状態で作る（あると、その Mac 専用の証明書で署名される）。
  - 未確認の案：配る版も同じ自己署名の証明書で署名し続ければ、使う人の許可が版をまたいで残るかもしれない。試していない。やるなら証明書の秘密鍵を失くさないこと。
- [ ] **nicotalk への連絡**。キャラ素材スクリプト利用規約（http://www.nicotalk.com/kiyaku.html）は、スクリプトを使わないソフトでも「キャラ素材に関連したソフトである以上、公開の際は必ずご一報下さい」としている。キャラ素材の読み込みを入れた版を公開する前に連絡する。同じ規約は「○○用キャラ素材」という言い方を避け、開発者と対応する版を示すことも求めている（Katsuben は Ver4 相当の構成に対応、と書いてある）。サイトは 2026 年 7 月末での閉鎖を告知していた（2026-12-04 時点で、下の階層のページは読めた）。連絡先が無くなっていた場合の扱いは未定。
- [ ] **アクエストへの確認**。Katsuben は AquesTalk のライブラリを含まず、公式アプリの AquesTalkPlayer をコマンド実行で呼ぶだけ。AquesTalkPlayer のページは「バッチ処理や外部アプリからの呼び出しも可能」としている。一方、個人利用の規定は「当社製品を使用するアプリやプログラム（ソースコードを含む）」の公開に、開発ライセンスと事前の許諾を求めている。ライブラリを組み込まない Katsuben はこれに当たらない、というのは Katsuben 側の読みで、規定に明記は無い。AquesTalk の音声エンジンを入れた版を公開する前に、問い合わせる（https://www.a-quest.com/support.html）。
- [ ] **サンプルの 3D モデルを差し替え・追加するとき**：ファイルの中の利用条件（再配布の可否、クレジット表記）を確かめ、`AvatarSample.swift`、注意書き（日英）、README（日英）、`testBundledSamples` を合わせて直す。Seed-san（VirtualCast, Inc.、クレジット表記が必要）は、いちど入れたが 2026-12-04 に外した。入れ直すなら、VirtualCast の wiki で配っている zip は再配布不可なので、vrm-c/vrm-specification のファイルを使う。ニコニ立体ちゃん（AliciaSolid）は再配布の条項が無く、法人利用も除かれているので入れない。
- [ ] **依存の版を上げたとき**：`ArgmaxOSS-LICENSE.txt` と `ArgmaxOSS-NOTICES.txt` を、新しい版の `LICENSE` と `NOTICES` で置き換える（`build/SourcePackages/checkouts/WhisperKit/` にある）。

## VOICEVOX を同梱しないと決めた理由（2026-12-04）

使いやすさでは同梱が上。それでも別アプリ連携にしたのは、Katsuben には VOICEVOX 以外の音声エンジン（AI 音声）も入っていて、VOICEVOX を使わない人にまで規約への同意やライセンス表示を背負わせたくないため。

## macOS 標準音声を外した理由（2026-12-04）

以前は macOS 標準音声（AVSpeechSynthesizer）も声の選択肢にあった。外した理由：

- 過去の macOS の使用許諾（例：macOS Sierra）では、標準音声の利用は個人的・非商用の範囲に限られ、公開や商用での利用は認められていなかった。
- 現行の macOS の使用許諾の文面は確認できていない（PDF を読めなかった）。
- Katsuben は公開する動画を作るためのアプリなので、公開に使えないおそれのある声は選択肢に置かない。

戻すなら、先に現行の使用許諾の「System Voices」の項を確かめること（https://www.apple.com/legal/sla/）。標準音声が保存された古いプロジェクトは、既定のエンジン（VOICEVOX）で開く。

## AquesTalk を、ライブラリの組み込みではなく AquesTalkPlayer の呼び出しにした理由（2026-12-04）

- ライブラリを組み込んで配るには、開発ライセンス（個人利用は発行手数料 1,980 円）と、配布前のアクエストの許諾が要る。配れるのは無料の単独アプリだけ。
- ライブラリとライセンスキーは、第三者から見える場所に置けない。公開リポジトリには入れられない。
- 評価版のライブラリは、ナ行・マ行がすべて「ヌ」になる。評価のほかには使えず、再配布もできない。
- AquesTalkPlayer（Mac 版、macOS 14 以降）は、引数（`-F` テキストファイル、`-P` プリセット名、`-W` 出力する WAV）を付けて起動すると、画面を出さずに音声ファイルを書く。Katsuben はこれを呼ぶ。実行ファイルの場所は Katsuben が決め、プロジェクトのファイルからは指定できない。
- 声の一覧を取る方法は、マニュアルに無い。そのため、プリセットは名前の入力にしている。

### もし将来、VOICEVOX CORE を埋め込むなら

規約の上では、埋め込んで配ることは認められている。そのときに要ること：

1. VOICEVOX CORE は 0.16 以降を使う（MIT）。それより前のビルド済みは別ライセンス。
2. 声のモデル（VVM）と VOICEVOX ONNX Runtime は、どちらも専用の利用規約のもとで、アプリに組み込んでの再配布が認められている。条件：クレジット表記、リバースエンジニアリングの禁止、各キャラクターの規約に従うこと、作った音声を他人に使わせるときに同じ遵守を義務づけること。
3. アプリの紹介画面など、探せばわかる場所にクレジットを出す（例：`VOICEVOX:ずんだもん`）。
4. 初めて使うときに規約を見せて同意をもらう（「義務づける」の実装方法は規約に書かれていない。これは Katsuben 側の解釈）。
5. 入れるキャラクターを絞る。企業利用に事前確認が要るもの、個人の非商用限定のものがある。ずんだもんと四国めたんは同じファイル（`0.vvm`）に入っている。
6. Open JTalk（Modified BSD）の著作権表示・条件・免責を添える。辞書（NAIST 辞書）自体のライセンスは未確認。
7. VOICEVOX アプリ本体やエンジンを丸ごと同梱する形は避ける。アプリ本体の規約には無断での再配布の禁止がある。エンジンは LGPL v3 と別ライセンスのデュアルライセンス。

### 出典
- VOICEVOX CORE：https://github.com/VOICEVOX/voicevox_core （README、LICENSE、リリース 0.17.1）
- 音声モデルの利用規約：https://github.com/VOICEVOX/voicevox_vvm/blob/main/TERMS.txt
- VOICEVOX ONNX Runtime 利用規約：https://github.com/VOICEVOX/onnxruntime-builder/releases
- VOICEVOX 利用規約：https://voicevox.hiroshiba.jp/term/
- ずんだもん・四国めたんほかの音源利用規約：https://zunko.jp/con_ongen_kiyaku.html
- VOICEVOX ENGINE：https://github.com/VOICEVOX/voicevox_engine
- Open JTalk：https://open-jtalk.sourceforge.net/
- AquesTalk のライセンス：https://www.a-quest.com/licence.html 、個人利用：https://www.a-quest.com/licence_free.html 、動画での利用：https://www.a-quest.com/licence_video.html
- AquesTalkPlayer：https://www.a-quest.com/products/aquestalkplayer.html 、Mac 版マニュアル：https://www.a-quest.com/products/aquestalkplayer_mac_man.html
- Qwen3-TTS：https://huggingface.co/Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice
- Argmax OSS：https://github.com/argmaxinc/WhisperKit
- Whisper：https://github.com/openai/whisper
- Apple ソフトウェア使用許諾：https://www.apple.com/legal/sla/

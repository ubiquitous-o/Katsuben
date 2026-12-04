# Katsuben

Mac の画面を録画して、ズーム・入力表示・顔のワイプ・字幕・キャラクターの声を付けて、MP4 に書き出すアプリ。

- macOS 15 以降、Apple Silicon
- Swift / SwiftUI / ScreenCaptureKit / AVFoundation

## できること

**録画**
- ディスプレイ全体、またはアプリのウィンドウを選んで録画
- Mac の音、マイク、カメラ、マウス、キー入力を同時に記録
- キー入力は既定で「すべてのキー」（打った文字も記録して動画に出す）。パスワードなどを打つ録画では「ショートカットのみ」にする。選んだものは次の起動でも使う

**編集**
- 背景と余白、角丸、影
- ズーム：カーソルがとどまった場所へ自動でズーム。手で追加・移動・削除もできる
- クリックの波紋、押したキーの表示
- カメラのワイプ：図形（円・角丸・四角）に入れるか、人物の形に切り抜いて背景を消す（Mac の中で人物を判定）。位置、大きさ、ふちどり
- 字幕：Mac の中の Whisper で文字起こし。編集、SRT 保存
- キャラクターの声：字幕を読み上げ直して、自分の声と入れ替える
- トリム：始まりと終わりを決める
- カット・早送り：タイムラインの「映像」の行をドラッグして範囲を選び、取り除く、または ×2〜×16 の速さにする（早送りの間、音は消える）。あとから長さを変えたり、元に戻したりできる
- 音量
- プロジェクト（`.katsuben`）として自動保存。既定の保存先は `~/Movies/Katsuben/`

**書き出し**
- MP4（H.264 / HEVC）、解像度・fps・画質を選択

## キャラクターの声と、その利用条件

声のエンジンは 2 つ。**動画を公開する前に、使った声の条件を確かめること。**

| エンジン | 準備 | 動画に使うときの条件 |
|---|---|---|
| VOICEVOX | VOICEVOX アプリを別に入れて、起動しておく | **クレジット表記が必要**（例：`VOICEVOX:ずんだもん`）。条件と禁止事項はキャラクターごとに違う |
| AI 音声（Qwen3-TTS） | なし。初回にモデルをダウンロード | クレジットの義務は見当たらない。AI の声だと書いておくのをすすめる |
アプリの中での助け：
- 編集画面の「音声」タブに、選んだ声の利用条件とクレジット文（コピーできる）が出る
- VOICEVOX では「このキャラクターの利用規約を見る」で、規約の文面を読める
- 「動画にクレジットを入れる」をオンにすると、クレジット文が動画の隅に入る（既定でオン）。位置、出す時間（ずっと・最初の 5 秒・最後の 5 秒）、文字の大きさ、文面を変えられる。オフにしたときは、概要欄などに自分で書く
- 書き出し画面にも、同じクレジット文と注意、入れる・入れないの切り替えが出る
- メニュー「Katsuben」→「ライセンスと謝辞…」で、全体のまとめを読める

くわしくは [THIRD_PARTY_NOTICES.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.md)。

### VOICEVOX について
Katsuben は VOICEVOX を同梱していない。[VOICEVOX](https://voicevox.hiroshiba.jp/) を自分で入れて起動すると、Katsuben がこの Mac の中の VOICEVOX（`http://127.0.0.1:50021`）につないで声を作る。既定の接続先はこの Mac の中なので、文面は Mac の外へ出ない。

## ビルドと起動

Xcode 16 以降が要る。

```bash
xcodebuild -project Katsuben.xcodeproj -scheme Katsuben -configuration Debug -derivedDataPath build -skipMacroValidation -skipPackagePluginValidation build
```

```bash
open build/Build/Products/Debug/Katsuben.app
```

Xcode で [Katsuben.xcodeproj](Katsuben.xcodeproj) を開いて実行してもよい。

### テスト

```bash
cd KatsubenKit && swift test
```

合成と書き出しを、偽の素材で確かめる。画面収録の許可は要らない。

## 許可（プライバシーとセキュリティ）

| 許可 | 何に使うか | 無いとどうなるか |
|---|---|---|
| 画面収録とシステムオーディオ | 録画 | 録画できない |
| 入力監視 | キー入力の記録 | マウスだけ記録される |
| カメラ | 顔のワイプ | ワイプなしで録画 |
| マイク | 声の録音 | マイクなしで録画 |

### 開発中の注意：ビルドし直すと許可が消える
既定の署名は「その場かぎり」の署名（アドホック署名）。証明書が無くてもビルドできるが、ビルドのたびに macOS が別のアプリとして扱い、許可が効かなくなる。システム設定のスイッチがオンに見えても効いていない。

直し方は 2 つ：

**1. 自分の Mac 専用の証明書で署名する（おすすめ。許可がビルドをまたいで残る）**

1. 「キーチェーンアクセス」→ メニュー「証明書アシスタント」→「証明書を作成…」。名前は `Katsuben Local Signing`、固有名のタイプは「自己署名ルート」、証明書のタイプは「コード署名」
2. `Config/Local.xcconfig` を作って、次の 1 行を書く（このファイルは git に入れない）

```
CODE_SIGN_IDENTITY = Katsuben Local Signing
```

3. ビルドする。初回はキーチェーンの確認が出るので「常に許可」
4. 最初の 1 回だけ、下のコマンドで古い許可を消して、付け直す

署名の設定は [Config/Signing.xcconfig](Config/Signing.xcconfig)。`Config/Local.xcconfig` があればその値を使い、無ければアドホック署名になる。Apple Developer の証明書を持っているなら、同じファイルにその名前を書いてもよい。

**2. ビルドのたびに許可を消して付け直す**

```bash
tccutil reset ScreenCapture dev.katsuben.Katsuben
```

キー入力が記録されないときは、入力監視も同じように消して付け直す：

```bash
tccutil reset ListenEvent dev.katsuben.Katsuben
```

## 中身

```
App/                     アプリの入口（@main）と、アイコン（Assets.xcassets）
Config/Info.plist        .katsuben ファイルの関連付けなど
Config/Signing.xcconfig  署名の設定（Local.xcconfig があれば、そちらが優先）
Design/Katsuben.icon     アイコンの元データ（Icon Composer 形式）
Katsuben.xcodeproj
KatsubenKit/             すべての処理と画面（Swift パッケージ）
  Sources/KatsubenKit/
    Model/               プロジェクトの形式、保存と読み込み
    Recording/           画面・カメラ・入力イベントの記録
    Render/              合成、ズーム、カット・早送りの時間の対応、書き出し
    Speech/              文字起こし、声の合成、声の利用条件
    UI/                  録画画面、編集画面
    Resources/           アプリ内で見せるライセンス文書
  Tests/
docs/
  distribution-checklist.md   配る前の確認リスト
```

アイコンについて：`Design/Katsuben.icon` を Xcode がそのまま使えるのは Xcode 26 から。いまは、レイヤーを 1 枚に重ねた PNG を `App/Assets.xcassets/AppIcon.appiconset` に入れている。元データを変えたら PNG も作り直す。

プロジェクト（`.katsuben`）はフォルダで、中身は `project.json`、`screen.mov`、`mic.m4a`、`camera.mov`、`events.json`、`voice/`。

## ライセンス

Katsuben 自身のライセンスは未定。

使っている他者のソフトウェアとモデルは [THIRD_PARTY_NOTICES.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.md)。配る前に確かめることは [docs/distribution-checklist.md](docs/distribution-checklist.md)。

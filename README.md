<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="Katsuben のアイコン">
</p>

<h1 align="center">Katsuben</h1>

<p align="center">
  日本語 | <a href="README.en.md">English</a>
</p>

macOS 用の画面収録・編集アプリです。収録した映像にズーム、入力表示、カメラ映像、字幕、キャラクター音声を追加し、MP4 として書き出します。

- 動作環境：macOS 15 以降、Apple Silicon
- 表示言語：日本語、英語
- 使用技術：Swift / SwiftUI / ScreenCaptureKit / AVFoundation

## 機能

### 収録

- ディスプレイ全体、または任意のウィンドウを収録
- システム音声、マイク、カメラ、マウス操作、キー入力を同時に記録
- キー入力の記録対象は「すべてのキー」「ショートカットのみ」「記録しない」から選択（既定は「すべてのキー」。設定は次回起動時も保持）

> [!WARNING]
> 「すべてのキー」では入力した文字も記録され、動画に表示されます。パスワードなどを入力する収録では「ショートカットのみ」を選択してください。

### 編集

| 項目 | 内容 |
|---|---|
| 背景 | アスペクト比、余白、角丸、シャドウ、単色またはグラデーション |
| ズーム | カーソルの静止位置を検出して自動追加。手動での追加・移動・削除に対応 |
| 入力表示 | クリックエフェクト、カーソルのハイライト、キー入力の表示 |
| カメラ映像 | 図形（円形・角丸・四角形）または人物の切り抜き（背景除去、処理は Mac 上で完結）。位置、サイズ、マージン、縁取りを設定可能 |
| 字幕 | Whisper による文字起こし（Mac 上で完結）。テキスト編集、SRT 書き出し |
| キャラクター音声 | 字幕のテキストから音声を合成し、収録音声と置き換え |
| トリム | 書き出し範囲の開始点・終了点を設定 |
| 分割・削除・速度変更 | クリップの分割、削除（前後を詰める）、×2〜×16 の速度変更（その区間は無音）。いずれも後から復元可能 |
| 音量 | マイク、システム音声、キャラクター音声を個別に調整 |

切り抜きでは、録画全体から人物の範囲を検出し、その範囲を基準に配置します。マージンを負の値にすると、画面の端より外側に配置できます。

プロジェクトは `.katsuben` 形式で自動保存されます。既定の保存先は `~/Movies/Katsuben/` です。

### タイムラインの操作

| キー | 動作 |
|---|---|
| `V` | 選択ツール。クリップをクリックして選択、ドラッグで範囲を選択 |
| `C` | レーザーツール。クリックした位置でクリップを分割 |
| `Delete` / `Backspace` | 選択中のクリップまたは範囲を削除 |
| `Space` | 再生／一時停止 |
| `Esc` | 選択ツールに戻る／選択を解除 |

- 削除した区間はタイムライン上に残り、選択して「復元」で元に戻せます。
- 分割位置は右クリックから解除できます。
- クリップの並べ替え（移動）には対応していません。

### 書き出し

- MP4（H.264 / HEVC）
- 解像度、フレームレート、画質を選択可能

### 表示言語

既定では macOS の言語設定に従います。変更する場合は、メニュー「Katsuben」>「設定…」（`⌘,`）の「表示言語」で選択します。アプリ内の表示はすぐに切り替わります。メニューバーの標準項目と保存ダイアログは、アプリの再起動後に切り替わります。

## キャラクター音声と利用条件

音声エンジンは 2 種類です。**動画を公開する前に、使用した音声の利用条件を確認してください。**

| エンジン | 準備 | 動画で使用する際の条件 |
|---|---|---|
| VOICEVOX | VOICEVOX アプリを別途インストールし、起動しておく | **クレジット表記が必要**（例：`VOICEVOX:ずんだもん`）。条件と禁止事項はキャラクターごとに異なる |
| AI 音声（Qwen3-TTS） | 不要（初回にモデルをダウンロード） | クレジット表記の義務は確認されていない。AI 生成音声である旨の記載を推奨 |

アプリ内の関連機能：

- 編集画面の「音声」タブに、選択中の音声の利用条件とクレジット表記（コピー可能）を表示
- VOICEVOX 使用時は「キャラクターの利用規約を表示」から規約の本文を確認可能
- 「動画にクレジットを表示」をオンにすると、クレジットを動画内に表示（既定でオン）。位置、表示タイミング（常時・冒頭 5 秒・末尾 5 秒）、文字サイズ、テキストを変更可能。オフにした場合は、概要欄などへの記載が必要
- 書き出し画面にも同じクレジット表記と注意事項を表示
- メニュー「Katsuben」>「ライセンスと謝辞…」に全体の概要を掲載

詳細は [THIRD_PARTY_NOTICES.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.md) を参照してください。

### VOICEVOX との連携

Katsuben は VOICEVOX を同梱していません。[VOICEVOX](https://voicevox.hiroshiba.jp/) をインストールして起動すると、Katsuben は同じ Mac 上の VOICEVOX（`http://127.0.0.1:50021`）に接続して音声を生成します。接続先はこの Mac 上の VOICEVOX に限定されます（プロジェクトファイルが外部のサーバーを指定していても接続しません）。字幕のテキストが Mac の外部に送信されることはありません。

## ビルドと起動

Xcode 16 以降が必要です。

```bash
xcodebuild -project Katsuben.xcodeproj -scheme Katsuben -configuration Debug -derivedDataPath build -skipMacroValidation -skipPackagePluginValidation build
```

```bash
open build/Build/Products/Debug/Katsuben.app
```

Xcode で [Katsuben.xcodeproj](Katsuben.xcodeproj) を開いて実行することもできます。

### テスト

```bash
cd KatsubenKit && swift test
```

合成と書き出しを、生成した素材で検証します。画面収録の許可は不要です。

## アクセス許可（プライバシーとセキュリティ）

| 許可 | 用途 | 許可がない場合 |
|---|---|---|
| 画面収録とシステムオーディオ録音 | 収録 | 収録不可 |
| 入力監視 | キー入力の記録 | マウス操作のみ記録 |
| カメラ | カメラ映像の収録 | カメラ映像なしで収録 |
| マイク | 音声の収録 | マイクなしで収録 |

### 開発時の注意：再ビルドで許可が無効になる

既定の署名はアドホック署名です。証明書がなくてもビルドできますが、ビルドのたびに macOS が別のアプリとして扱うため、許可が無効になります。システム設定のスイッチがオンに見えても、実際には機能しません。

対処方法は 2 つあります。

**1. ローカル専用の証明書で署名する（推奨。再ビルド後も許可が保持されます）**

1. 「キーチェーンアクセス」のメニュー「証明書アシスタント」>「証明書を作成…」を選択し、名前を `Katsuben Local Signing`、固有名のタイプを「自己署名ルート」、証明書のタイプを「コード署名」に設定
2. `Config/Local.xcconfig` を作成し、次の 1 行を記述（このファイルは git の管理対象外）

```
CODE_SIGN_IDENTITY = Katsuben Local Signing
```

3. ビルドを実行。初回はキーチェーンの確認が表示されるため、「常に許可」を選択
4. 初回のみ、後述のコマンドで既存の許可をリセットし、許可し直す

署名の設定は [Config/Signing.xcconfig](Config/Signing.xcconfig) にあります。`Config/Local.xcconfig` が存在する場合はその値を使用し、存在しない場合はアドホック署名になります。Apple Developer の証明書を使用する場合は、同じファイルにその名前を記述します。

**2. ビルドのたびに許可をリセットして許可し直す**

```bash
tccutil reset ScreenCapture dev.katsuben.Katsuben
```

キー入力が記録されない場合は、入力監視も同様にリセットします。

```bash
tccutil reset ListenEvent dev.katsuben.Katsuben
```

## 構成

```
App/                     アプリのエントリポイント（@main）、アイコン、Info.plist の各言語の文字列
Config/Info.plist        .katsuben ファイルの関連付けなど
Config/Signing.xcconfig  署名の設定（Local.xcconfig がある場合はそちらを優先）
Design/Katsuben.icon     アイコンの元データ（Icon Composer 形式）
Katsuben.xcodeproj
KatsubenKit/             すべての処理と画面（Swift パッケージ）
  Sources/KatsubenKit/
    Model/               プロジェクト形式、保存と読み込み、表示言語
    Recording/           画面・カメラ・入力イベントの記録
    Render/              合成、ズーム、人物範囲の検出、時間の対応、書き出し
    Speech/              文字起こし、音声合成、音声の利用条件
    UI/                  収録画面、編集画面、設定
    Resources/           アプリ内で表示するライセンス文書
  Tests/
docs/
  distribution-checklist.md   配布前の確認事項
```

- **アイコン**：`Design/Katsuben.icon` を Xcode が直接扱えるのは Xcode 26 以降です。現在は、レイヤーを 1 枚に統合した PNG を `App/Assets.xcassets/AppIcon.appiconset` に配置しています。元データを変更した場合は、PNG も再生成してください。
- **プロジェクト形式**：`.katsuben` はフォルダで、`project.json`、`screen.mov`、`mic.m4a`、`camera.mov`、`events.json`、`voice/` を含みます。
- **外部から受け取ったプロジェクト**：フォルダの外にあるファイルは読み込みません（ファイル名に `../` やフォルダ外へのリンクが含まれる場合、その素材は使用しません）。
- **表示文字列**：コード内で日本語と英語を並べて `L("日本語", "English")` の形式で記述します。

## ライセンス

Katsuben のソースコードは [MIT License](LICENSE) で公開しています。

使用している第三者のソフトウェアとモデルについては [THIRD_PARTY_NOTICES.md](KatsubenKit/Sources/KatsubenKit/Resources/THIRD_PARTY_NOTICES.md) を、配布前の確認事項については [docs/distribution-checklist.md](docs/distribution-checklist.md) を参照してください。

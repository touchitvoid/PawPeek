# PawPeek

[简体中文](README.md) · [English](README.en.md) · **日本語**

PawPeek は Codex デスクトップアプリの入力欄の上に AI キャラクターと使用量バーを表示します。生成速度、トークン数、コンテキスト使用率がひと目でわかります。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/preview-dark.png">
  <img src="assets/preview.png" alt="PawPeek のキャラクター全 11 人と 8 項目の使用量データ（数値はサンプル）">
</picture>

## インストール

ローカルセッション対応の Codex を用意し、[GitHub Releases](https://github.com/touchitvoid/PawPeek/releases) から PawPeek をダウンロードします。

| 環境 | ファイル | 準備 |
| --- | --- | --- |
| macOS 13 以降（Apple Silicon） | `PawPeek-macOS-arm64.dmg` | DMG を開き、PawPeek を「アプリケーション」に移動 |
| Windows x64（プレビュー版） | `PawPeek-Windows-x64.exe` | EXE を常用するフォルダーに保存 |
| Windows ARM64（プレビュー版） | `PawPeek-Windows-arm64.exe` | EXE を常用するフォルダーに保存 |

1. PawPeek を開き、検出された Codex を確認して「Codex と連携」をクリックします。
2. 実行中のタスクが終わったら、PawPeek 経由で Codex を起動します。
   - **macOS** では必要に応じてログイン項目で PawPeek を許可し、「Codex を開く」または「再起動して接続」をクリックします。Dock から起動すると Codex が一度再起動します。
   - **Windows** では Codex を完全に終了し、「Codex を開く」をクリックするか、スタートメニューの「Codex (PawPeek)」から起動します。次回以降もこのショートカットを使います。
3. ローカルセッションでメッセージを送ると、使用量が表示されます。

初期設定ではシステムの言語に従います。日本語、英語、中国語（簡体字・繁体字）、韓国語に対応し、その他の言語では英語で表示されます。macOS でも Windows でも、PawPeek の「言語」を変更すると管理画面と使用量バーの表示が同時に切り替わります。

### 複数アプリとの連携とキャラごとのアニメーション（ソースビルド版）

v0.0.15 の配布版は Codex のみに対応しています。現在のソースからビルドすると、1 つの PawPeek で Codex、[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)（DSH）、Antigravity（AGY）と同時に連携できます。初回は Codex だけにチェックが入っています。ほかのアプリも管理画面で選べます。使用量のプレビューを切り替えても接続は維持され、チェックを外してもアプリは終了しません。

- **macOS** では、選択したアプリすべてで PawPeek のログイン項目を 1 つだけ使います。初回の接続時にすでに起動しているアプリは、そのアプリだけを再起動するか、次回起動時の自動接続を待ちます。AGY のモニタープラグインを使う場合は、Antigravity (Monitor) または Antigravity (Debug) から起動してください。既存のローカル接続を利用できるので、AGY の再起動は不要です。
- **Windows** では、選択したアプリごとにスタートメニューのショートカットを作成し、そこから起動します。ほかのアプリは起動したまま使えます。

DeepSeek Harness では会話全体の平均デコード速度（TPS）、最初のトークンまでの平均時間、キャッシュヒット率を表示します。ヒット率は、キャッシュの読み書きを含む全入力トークンに占めるキャッシュ読み取り分の割合です。累計トークン数、累計出力、直近のリクエストの入力、コンテキスト使用量と使用率、ターン数も表示できます。取得できない項目は非表示になります。

Antigravity では画面上のコンテキスト使用率とターン数を優先します。[Usage Monitor](https://github.com/yuhuan-dev/antigravity-usage-monitor) に現在のセッションの記録があれば、TPS、最初のトークンまでの時間、キャッシュヒット率、累計トークン数、直近の入力、現在のターンの出力、コンテキスト使用量の推定値、圧縮回数も表示できます。

AGY の TPS と初回応答時間には、現在のセッションでそれぞれ直近の有効な計測値を使います。TPS は 1 回のモデルリクエストの出力トークン数（推論を含む）を所要時間で割った値です。初回応答時間はモデルが最初のトークンを返すまでの時間です。キャッシュヒット率は入力のある直近のリクエストから計算します。ヒットがゼロなら 0%、計測値がなければ「—」と表示します。

**「キャラ選択」** で **「Live2D」** をオンにすると、全 12 種類のうち動かしたいキャラを選べます。豆姐と Seed は個別に設定できます。チェックを外したキャラは元のイラストのまま表示されます。Live2D をオフにしても選択は保存されます。「よだれ」の表情は別に設定できます。

## 使い方

「累計」は現在のセッションの累計トークン数、「文脈」はコンテキストの使用量と使用率です。「ターン」は進行中・中断したものを含むターン数、「圧縮」は現在のセッションで文脈が圧縮された回数です。数値にマウスを合わせると推移がわかります。「グラフ」で「クリック時」を選ぶと、クリックでグラフが開きます。

- **「表示項目」** で 10 項目から表示するものを選び、ドラッグで並べ替えます。「スタイル…」でラベルや色、アイコンを変更できます。ウィンドウが狭いと一部の項目は非表示になります。
- **「キャラ選択」** でグループや大きさ、表情を選べます。上の画像と同じにするには「全員」（全 11 人）を選び、大きさを 125% にします。「使用量バー」をオフにすると、キャラクターだけが残ります。
- **「Live2D」** をオンにすると、どのキャラもクリックに反応します。Codex が考えている間は頭の上で「？」や「！」が点滅し、しばらく操作しないとうたた寝します。Doubao は赤いマフラーの豆姐も Seed も動きます。

<p>
  <img src="assets/settings.png" width="53%" alt="全員と 8 項目を表示した macOS 版の管理画面">
  <img src="assets/companions.png" width="43%" alt="macOS 版のキャラクター選択画面で全 11 人を選び、大きさを 125% に設定">
</p>

## プライバシー・更新・連携の解除

PawPeek は通常、専用のデバッグ用パイプで選択したアプリの会話画面にアクセスします。アプリのファイルは変更しません。macOS で AGY のモニター接続を利用する場合は、実行中の AGY プロセスのものと確認できたループバックアドレスにだけ接続します。新たな待ち受けポートは開きません。Codex では `CODEX_HOME`（既定は `~/.codex`）のセッション情報とログ、DeepSeek Harness では `DSH_HOME`（既定は `~/.dsh`）にある現在のセッションの使用量キャッシュを読み取ります。Antigravity では画面上の指標に加え、`~/.gemini/antigravity/sidecar_data/usage-monitor/panel/data/trajectory_store.sqlite` から現在のセッションの使用量を示す数値だけを読み取ります。アカウントや利用枠の情報は取得しません。

標準ビルドには Apple の公証や Windows の Authenticode 署名がありません。配布元と `SHA256SUMS` を確認してください。

PawPeek は定期的に GitHub で更新を確認します。会話やキー、使用量は送信しません。手動で確認するには「更新を確認」をクリックします。再起動はタスクが終わってから行ってください。

「連携を解除」（Windows は「Codex 連携解除」）をクリックしても、Codex と会話履歴は残ります。EXE を移動する前にも連携を解除してください。

<details>
<summary>ビルドとリリース</summary>

リポジトリのルートで実行します。出力先は `dist/` です。

- macOS（Xcode コマンドラインツール）`./scripts/package-macos.sh`
- Windows（Go 1.22 以降と Bash）`bash scripts/package-windows.sh`

`VERSION` に一致する `vX.Y.Z` タグをプッシュすると、[GitHub Actions](.github/workflows/release.yml) がリリースの下書きを作成します。シークレットに `SPARKLE_PRIVATE_KEY` を設定すると自動で署名されます。ローカルで署名する場合は `./build.sh` を実行し、下書きの DMG と 2 つの EXE を `dist/` に置いてから `SPARKLE_KEY_ACCOUNT=PawPeek ./scripts/package-macos.sh --sign-release` を実行します。公開前に `appcast.xml`、`SHA256SUMS`、`SHA256SUMS.sig` を添付し、内容を確認してください。

</details>

## 謝辞

PawPeek は各モデルの提供元とは関係のない非公式ツールです。イラストは、[上善无形、ZipZipPipe らによる擬人化キャラクター](https://www.bilibili.com/opus/1233069202138464289)、[甶丶の MiMo 娘](https://selinlee.github.io/ai-moe-atlas/zh/characters/fuh-mimo/)、豆包のアバターを参考に AI で生成しました。キャラクターと商標の権利は各権利者に帰属します。

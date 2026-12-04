# HANDOFF（2026-12-05）

## 最新（2026-12-05 未明）：Mac 版・Android 版を公開、Windows 0.2.6 は保留
- 作業の進め方（ユーザーの決定、muse＝bug-bounty-muse 経由）：手を動かす作業は T3 Code のレーン（bounty2、`C:\Users\thebi\muse-watch\<lane>\prompt.txt` → `drop6\launch-one-t3.ps1 -Lane <lane> -Account bounty2`）に回し、このセッションは管理と報告。レーンは GitHub に push できないので、push は親セッションが行う
- **Mac 版 0.1.4 公開**：https://github.com/sosakubito-cyber/takomic/releases/tag/mac-v0.1.4 （ブランチ `mac-host` c5703ef、Developer ID 署名＋公証、SHA-256 9718ea6e…2f08）。メニューバー常駐＋仮想マイク「Takomic Microphone」（自作の HAL プラグイン）＋「PC の音を聞く」（process tap）。説明 `docs/mac_host.md`。実機：iPhone 13 Pro で組んで声が届くことは確認、「PC の音を聞く」は未確認
  - Developer ID Application / Installer 証明書（2028-01-04 まで）は developer.apple.com で発行し、Mac のログインキーチェーンに入れた。公証は notarytool のプロファイル `takomic-notary`（App Store Connect のチーム API キー）
- **Android 1.0.0 試験版公開**：https://github.com/sosakubito-cyber/takomic/releases/tag/android-v1.0.0 （ブランチ `android-app` 12a21ac、`io.github.sosakubito_cyber.takomic`、エミュレーターで9項目合格・実機未確認）。Google Play は使わない（ユーザー）。署名鍵 `F:\AndroidDev\signing\takomic-release.p12`、控えは Bitwarden のセキュアメモ `bundle/takomic-android/release-keystore-p12`（base64）、パスワードは `app-password/takomic-android/release-keystore`。道具は F:\AndroidDev（C ドライブを使わない）。説明 `docs/android_app.md`
- **Windows 0.2.6**（メインの窓・トレイの湯気アニメ・デスクトップのショートカット・設定の案内）：ブランチ `windows-window` d2f83d2、試験 5/5、見本 `design/windows-0.2.6/`。ユーザー「急がない」で保留（未統合・未公開）
- GitHub の「Latest」は Windows v0.2.5 のまま（`releases/latest/download/Takomic.exe` を守るため、Mac/Android は `--latest=false`）
- まだ main に統合していないブランチ：mac-host、android-app、windows-window、camera-spike。README とサポートページには Mac/Android をまだ載せていない
- iOS 1.0.4 は審査待ち

## 2026-12-04 夜：iPhone から別の iPhone を招く・複数の PC（Windows 0.2.5 公開、iOS 1.0.4 は未提出）
- **招待の QR**（ユーザー発案）：登録済みの iPhone の「…」→「別の iPhone を追加（QR を表示）」で、PC が発行した一回きりの `takomic://pair` を iPhone の画面に QR で出す。新しい iPhone は普通に「PC を追加」で読む（古いアプリでも読める）。仕様 `docs/protocol.md` §3.3（`/v1/invite`、hello と同じ認証、5分・1回）。PC は有効な合言葉を最大8個同時に持つ（PC の QR 画面と招待が打ち消し合わない）。0.2.4 以前の PC は 404 → iPhone は「PC の Takomic を新しくして」と出す
  - 試験：`tests/fake_phone.py invite`（7項目 PASS：未登録は拒否、2台目が組める、同じ招待の2回目は拒否、約5分、後の招待が前を消さない、新しい端末も招待できる）。実機：13 Pro の QR で iPhone 17（App Store の 1.0.2）がつながった（ユーザー確認）
- **複数の PC**：iPhone が PC を何台でも覚える（`PairingStore` は一覧＋使用中の hostId。秘密は従来どおり hostId ごとにキーチェーン。1.0.3 以前の1台は初回に一覧へ移す）。メイン画面の PC の欄を押すと一覧（切り替え・ゴミ箱で解除・PC を追加）。切り替えてもマイクと「PC の音を聞く」は元の状態を保つ。**2台の PC での実切り替えは未試験**（PC が1台しかない）
- **メニュー**：システムの Menu は暗い画面で項目が灰色に見えて「押せない」と誤解された。popover はとんがりの付け根が四角く見えた。→ **自前のドロップダウン**（`ContentView.dropdowns`、`MenuAnchorKey` で「…」ボタンと PC の欄の位置を取る。四隅丸・白文字・外を押すと閉じる）。シミュレーターでの確認用に DEBUG 専用の起動引数 `-TakomicOpenMenu` / `-TakomicOpenPCs`（`-TakomicDemoStreaming` と併用。デモでは PC が2台）。ユーザー確認「これでいい」
- **公開**：main に統合（4a84c69）。**Windows 0.2.5 を GitHub Releases に公開**（タグ v0.2.5＝7afecc1、SHA-256 `0A6A69ED…BED673`、ダウンロードして一致を確認）。この PC も 0.2.5。サポートページ・README に手順を追記（Pages は1回目のデプロイが GitHub 側の一時エラーで失敗、再実行で成功）
- iOS 1.0.4（MARKETING_VERSION 1.0.4）は TestFlight へアップロード済み（**ビルド 202612042141**、main 4a84c69 から）。**ユーザー指示「1.0.3 の申請を上書きしてよい」で、1.0.3 を審査から取り下げ（Developer Rejected）、同じ版を 1.0.4 に改めてビルド 202612042141 で再提出（12/04 21:57、Waiting for Review、自動公開）**。新機能（日英）は招待の QR・複数の PC・新アイコン・3D・長押し・メニュー・GitHub。URL・説明文・審査メモは 1.0.3 で直したものがそのまま入っている
- 作業用の worktree `~/Projects/iphone-mic-invite`（ブランチ invite-qr、main と同じ）が Windows に残っている。カメラの試作は別ブランチ `camera-spike`（`docs/camera_plan.md`。Windows のカメラアプリにも映った。試作版はこの PC から削除済み）。共有フォルダ `~/Projects/iphone-mic` は camera-spike をチェックアウトしたまま

## 2026-12-04：配布を GitHub へ移した（会社サイトと切り離す）
- ユーザー指示：「しべはす .com（会社）とは結びつけない方がいい。GitHub から配布して」。決定（ユーザー選択）：リポジトリ名 `takomic`、説明ページは GitHub Pages、旧サイトは「しばらく転送してから消す」
- **リポジトリ**：`sosakubito-cyber/iphone-mic` → **`sosakubito-cyber/takomic` に改名し、公開（PUBLIC）にした**（ユーザー承認済み）。Windows・Mac の clone の remote も新 URL に変更済み。フォルダ名 `~/Projects/iphone-mic` はそのまま
  - 公開前に全履歴を検査：秘密情報・個人のパス・メール・UDID・Tailscale の機械名なし（作者は noreply）
  - 公開を止めていた鍵は2つ。ユーザーが自分で `~/.claude/hooks/guard.py` の公開に関する deny 3か所を ask に、`~/.claude/settings.json` の公開に関する deny 4件を ask に移した（控え `settings.json.bak-before-public-ask`）。**共有設定の正本（claude-config）にはまだ反映していない**
- **Windows 版の配布**：GitHub Releases（タグ `v0.2.4`＝1488359、`Takomic.exe` と `.sha256`）。固定リンク `https://github.com/sosakubito-cyber/takomic/releases/latest/download/Takomic.exe`。ダウンロードして SHA-256 一致を確認。新しい版は `gh release create vX.Y.Z Takomic.exe Takomic.exe.sha256` で出す（R2 へのアップロードは不要になった）
- **説明ページ**：`site/public` → **`pages/`** に移し、`.github/workflows/pages.yml` が push のたびに GitHub Pages へ公開。https://sosakubito-cyber.github.io/takomic/ （/support/・/privacy/）。リンクは相対パス、CSP は meta で（Pages は `_headers` 不可）、security.txt は削除
  - お問い合わせはメール（developer@shibehasu.com）と「運営：株式会社シベハス」をやめて **GitHub Issues** に。フッターも会社名をやめて「open source (Apache 2.0) · GitHub」。プライバシーポリシーに最終更新 2026-12-04
  - サポートページと README（日英）に「あとから別の iPhone をつなぐ」手順を追加（トレイ右クリック →「スマホをつなぐ」、QR は5分・1回、「つないだスマホ…」で解除、iPhone 側は「…」→「別の PC につなぐ」）
- **旧サイト takomic.shibehasu.com**：Worker `takomic-site` を**転送専用**に置き換えてデプロイ（`site/src/worker.js`）。/ ・/support/・/privacy/ は Pages へ、/download/* は Releases へ 301。確認済み。R2 バケット `takomic-downloads` とサブドメインは残っている。**消すのは App Store の URL を書き換えたあと、ユーザーに確認してから**
- 会社名が残る所：App Store の販売元「Shibehasu Inc.」（Apple のアカウント名なので変えられない）、NOTICE と csproj の著作権表記（法的な権利者なので残した）、bundle ID `jp.shibehasu.koemic`（変えられない）
- iOS 1.0.2 は 2026-11-28 に公開済み（App Store の lookup で確認）。PC の QR を iPhone 17 用に表示した（12/04）
- **iOS 1.0.3 を審査に提出（2026-12-04 18:57 JST ごろ、ビルド 202611272000、Waiting for Review、自動公開）**。同時に App Store の URL を GitHub 側へ：サポート `…github.io/takomic/support/`、マーケティング `…github.io/takomic/`、プライバシーポリシー `…/privacy/`（英語は `#en`。プライバシーポリシー URL は新しい版でしか変えられず、この提出に含まれた）。説明文（日英）のダウンロード先と「タップ」→「長押し」、3D とオープンソースの1行、新機能（日英）、審査メモのダウンロード先を Releases に書き換え。著作権欄「2026 Shibehasu Inc.」はそのまま
- **次の一手**：1.0.3 の審査結果を待つ。公開されたら、旧サイト takomic.shibehasu.com（Worker・カスタムドメイン・R2 `takomic-downloads`）の撤去をユーザーに確認してから行う。`docs/appstore_metadata.md` の新機能と説明文の追記分は未反映（App Store Connect 側が正）
- カメラ機能（iPhone を PC のカメラにも）はユーザーの発案。別セッションで Windows 11 仮想カメラの試作中（ブランチ `camera-spike`、計画は `docs/camera_plan.md` に書く予定）

## 以前（2026-11-25〜27）
- **「送信中」なのに音が届かない不具合を修正（iOS 1.0.2・Windows 0.2.3）。** 原因：マイク・ノイズ抑制（voice processing）・スピーカーが全部オンだと、iPhone の AVAudioEngine は開始から約0.4秒で構成変更の通知とともに止まる（iPhone 13・iOS 26 で毎回再現）。旧コードは開始後1秒以内の通知を無視していたので止まったまま「送信中」を表示し、PC 側も2秒ごとの ping だけで「受信中」としていた。対策：
  - iOS：構成変更のたびに**同じエンジンを、入力の受け口（tap）を新しい形式で付け直して再開**する（作り直すと同じ通知が繰り返されて止まる）。1秒ごとの見張り（エンジン停止・マイクのバッファが2秒来ない・完全な無音10秒）、終わりの通知が来ない中断の再試行、PC が「ping は来るが音声が来ない」と返したら再接続。原因調査用に `os.Logger`（subsystem `jp.shibehasu.koemic`, category `audio`）を残してある
  - Windows：接続ごとに音声の到着を追い、pong に `rx_ms`（最後に音声を受け取ってからのミリ秒）を足した（`docs/protocol.md`）。「ping だけ」「完全な無音」をログとトレイに出す。試験 `tests/fake_phone.py flow`
  - 確認：修正後の実機で PC の CABLE Output に部屋の音が −70 dBFS 前後で届く（修正前は −180 dBFS＝完全な無音）
  - iPhone のログの読み方：Mac で `/tmp/tako_console.sh`（devicectl で `OS_ACTIVITY_DT_MODE` 付きで起動し直し、出力を読む。中身は `ssh mac cat /tmp/tako_console.sh`。Mac の /tmp なので再起動で消える）
- **GitHub（2026-11-27）**：README を英語（`README.md`）と日本語（`README.ja.md`）に分け、画面写真・回る GIF・図を `docs/images/` に置いた。公開に備えて**履歴を1コミットにまとめて force push**（初期コミットにあった Tailscale の機械名を消すため。ユーザー承認済み）。旧履歴の控えは Windows の `~/Backups/iphone-mic-history-2026-11-27.bundle`（git 管理外）。リポジトリはまだ**非公開**で、公開への切り替えはユーザーが自分で行う
- **iOS 1.0.3（TestFlight、未申請、2026-11-27）：たこ焼きで遊べるように。** 1.0.2 は審査待ち（自動公開）。1.0.2 が通ってから 1.0.3 を申請する
  - 画面のたこ焼きは **SceneKit でその場で描く 3D**（`TakoyakiScene.swift`・`TakoyakiToy.swift`）。コマ送り画像169枚（6.6MB）は廃止。指でなぞると好きな向きに転がる（トラックボール）、弾くと慣性で回り正面に戻る、タップで跳ねて回る、**長押し0.6秒でマイクのオン／オフ**（金色の輪が一周したら切替。読み上げ機能はダブルタップで切替）。描画は動いているときだけ（回転60fps・鰹節の揺れ30fps・静止中は停止）。3D の読み込み（約1.5秒）は裏で行い、マイクの開始を待たせない
  - 作り方：`tools/blender_takoyaki.py --only export`（形を USD に、焼き色・ソース・凹凸を画像に焼き付け）→ `tools/export_takoyaki_model.py`（`ios/iPhoneMic/Takoyaki3D/` に書き出し）。見た目の確認は Mac で `tools/takoyaki_preview.swift`（使い方は冒頭のコメント。iPhone なしで PNG に描く）
  - 材質（同日にユーザーの「もっとおいしそうに」で調整）：ソースを黒から赤茶色へ、ふちを不規則に、生地をこんがり色に、マヨネーズを細く、青のりを多く、鰹節を薄く。串は付けない（ユーザー判断）
  - アイコン：1個のたこ焼き（最初と同じ大きさ。1.3倍は大きすぎると却下）＋**アプリの最初の画面と同じ藍の青海波と、たこ焼きの後ろのオレンジの光**（`tools/compose_takoyaki.py` の `icon_background`）。明るい紺に白い青海波も試したが「チープ」とユーザーが却下（2026-11-27）。最新 TestFlight ビルド 202611272000（ユーザー確定）。**Windows 0.2.4（新アイコンだけの更新、0.2.4+1488359、SHA-256 `7DD8C4D0…8DB1`）を takomic.shibehasu.com に公開し、ダウンロードしてハッシュ一致を確認。この PC も 0.2.4 に更新済み**。サイトの `site/public/icon.png` も新アイコンにして `wrangler deploy` 済み（配信中の画像のハッシュ一致を確認）
- **Bluetooth イヤホンで PC の音を聞けるようにした（iOS 1.0.2 に同梱、2026-11-27）。** マイクと「PC の音を聞く」が両方オンだと、voice processing は A2DP を使えず出力を iPhone のスピーカーに戻す。そこで出力がヘッドホン／Bluetooth（A2DP・LE・HFP）のあいだは voice processing を切る（耳で聞く音はマイクに回り込まないので PC 側に自分の音は返らない）。作り直しの前に古いエンジンの voice processing を外してから経路を読む。機器の接続／切断（routeChange の newDeviceAvailable／oldDeviceUnavailable）で 0.5 秒後に作り直す。実機（AirPods Pro）で「iPhone マイク → AirPods Pro[BluetoothA2DPOutput]、vp=false」とユーザーの耳で確認。**イヤホンを外して元に戻る経路は実機で未確認**。置き型の Bluetooth スピーカーだとマイクが拾って PC に返りうる
- **再起動後に自動でつながらなかった件（2026-11-25）**：下の「失敗とその理由」の先頭
- 配布：Windows 0.2.3 を takomic.shibehasu.com に公開済み（SHA-256 `BC5A3549…7133`）。iOS 1.0.2 は Bluetooth 対応を入れたビルド 202611271841 を TestFlight へアップロード（202611271648 は旧）。App Store Connect に版 1.0.2 を作成し、「新機能」を日英で保存済み。ビルドの選択と審査への提出は下の「次の一手」
- **PowerShell の `Get-Content -Raw … | Set-Content -Encoding utf8` で日本語ファイルを書き換えない**（cp932 で読まれて文字化けする。project.yml と本ファイルが壊れ、git から戻した）。書き換えは Edit ツールで

## 要約
**2026-11-23 に Koemic から Takomic（タコマイク）に改名した**（ユーザーの提案。たこ焼きの見た目に合わせる）。利用者に見えない識別子（Bundle ID `jp.shibehasu.koemic`、キーチェーン名、Mac のビルド係、TestFlight グループ名）は互換のため旧名のまま。Windows 版は初回起動で `%APPDATA%\Koemic` の登録データを `%APPDATA%\Takomic` にコピーし、インストール時に旧 Koemic（自動起動・スタートメニュー・アプリ一覧・プログラムフォルダ）を片付ける。この PC で入れ替え済み、iPhone も再登録なしでつながることを確認。App Store Connect のアプリ名も 2026-11-23 に「Takomic」へ変更・保存済み（名前は空いていた。SKU `koemic-ios` と TestFlight グループ名「Koemic 内部テスト」は旧名のまま）。

Takomic（スマホを Windows 全体のマイクにするアプリ）は、Windows 版（C#）と iPhone 版（Swift）が QR ペアリング・証明書の指紋照合・TLS 1.3 でつながり、作者の環境で音声入力に使える状態。次は「新しい PC に入れて3分で使える」ためのインストーラ（VB-CABLE の導入込み）と、TestFlight 版の更新。

## 完了したこと
- 通信仕様 v1：`docs/protocol.md`。設計案：`docs/product_plan.md`。調査メモ：`docs/research_product_2026-11-22.md`
- Windows 版：`windows/Takomic.Host`（.NET 10, WinForms トレイ常駐, Kestrel TLS 1.3, NAudio WASAPI → CABLE Input, QRCoder, dnsapi mDNS）
  - 発行先：`%LOCALAPPDATA%\Programs\Takomic\Takomic.exe`、自動起動はログオン時のタスク「Takomic」（タスク スケジューラ、0.2.2〜）と HKCU Run の二本立て（どちらも `--autostart`、後から起きた方は黙って終わる）、データ `%APPDATA%\Takomic`、ログ `%LOCALAPPDATA%\Takomic\host.log`
  - 試験：`tests/fake_phone.py`（pair / stream / badfp / badsecret）で、合言葉の再利用・偽の指紋・未登録端末の拒否を確認済み（Debug ビルドのみ pair URI を `%LOCALAPPDATA%\Takomic\pair-uri.debug.txt` に書く）
- iPhone 版：`ios/`（Bundle ID `jp.shibehasu.koemic`、チーム J8KL9H5KRL）。QR 読み取り（VisionKit）、`takomic://` URL スキーム、Keychain、Bonjour 再発見、裏での送信・中断からの自動再開
  - iPhone 13 Pro に開発版 0.2.0 を導入し、実機でペアリングと送信を確認（2026-11-23 00:37）
  - TestFlight：「Koemic 内部テスト」グループ（自動配信）。0.2.1（ビルド 202611230104、QR ペアリング版）をアップロード済み（2026-11-23）
- 旧方式（Python `server.py` + Tailscale serve 14443 + Safari / 旧 iPhone Mic アプリ）は停止し、自動起動も削除。コードは `legacy/` に移した（保守しない）
- README を Takomic 用に英語＋日本語で書き直し。GitHub Actions `.github/workflows/windows.yml` で `Takomic.exe` を自動ビルド（成果物として SHA-256 つきで保存）
- ライセンス Apache-2.0（`LICENSE`, `NOTICE`）
- Google Play 開発者アカウントのリマインド：スケジュールタスク `koemic-google-play-reminder`（毎朝10時）。アカウント作成後に止める

- 2026-11-23 の修正：iPhone が1台なのに時々「別のスマホが送信中」で締め出される不具合。原因は、PC 側が同じ iPhone の古い（半開きの）接続を生きていると思い込み、新しい接続を断っていたこと。**同じ端末からの再接続は古い接続を切って受け入れる**、**8秒無音の接続は片付ける**、WebSocket の KeepAliveTimeout 10秒、断った理由を記録、に変更。`tests/fake_phone.py takeover` と `idle` で確認済み
- 試験は本番と並べて動かせる：`TAKOMIC_PROFILE=test` で別のデータ・ログ・ロック・ポートの PC 側が起動する（mDNS なし）
- インストール：`windows/dist/Takomic.exe`（単一ファイル 61MB）を実行すると、権限なしで `%LOCALAPPDATA%\Programs\Takomic` に入り、スタートメニュー・自動起動・「アプリ」の削除項目を登録。`--install` で確認なし（更新用）、`--uninstall`、`--fix-speaker`、`--selftest-audio`

## 失敗とその理由
- **2026-11-25：再起動後に Takomic が起動せず、iPhone がつながらなかった。** 原因は、Claude デスクトップアプリ（MSIX パッケージ）のシェルから入れていたこと。その中からの AppData と HKCU への書き込みは `%LOCALAPPDATA%\Packages\Claude_pzs8sxrjxfjjc\LocalCache` と専用のレジストリに振り替えられ、Windows 本体（Explorer）からは見えない。Run キーもデータもそこにあった。対策：0.2.2 でタスク スケジューラにも登録（サービスが登録するので振り替えを受けない）。この PC はエクスプローラー経由で `windows/dist/fix-takomic-on-this-pc.cmd`（git 管理外）を実行し、データを本来の場所へ移した（振り替え側は `*.moved-20261125` に改名して残してある）。**今後、実際に使う Takomic を Claude のシェルから起動・インストールしない。** 更新は `windows/dist/release/update-takomic.cmd` を `explorer.exe` 経由で開く。起動し直しは `schtasks /Run /TN Takomic`。iPhone 側は無変更で、PC 側が起きれば数秒でつながり直す（確認済み）
- 初回の iPhone ペアリングが「PC に届きませんでした」：iOS のローカルネットワーク許可の初回表示中に接続が失敗したと推測。2回目で成功。**初回失敗の自動再試行かエラー理由の表示を足すべき**
- `build_install.sh` が旧ファイル名（iPhoneMic.app）を参照して失敗 → 修正済み
- SSH 経由の署名はキーチェーンが閉じているため、毎回本人が Mac のパスワードを入力する必要がある

## 設計判断
- 発見（mDNS）は信用しない。毎回、QR で受け取った証明書の指紋だけで相手を判断（LocalSend の CVE-2025-54792 の教訓）
- 端末の秘密は PC 側に SHA-256 のみ保存。ホストの鍵は DPAPI で保護
- 仮想マイクは VB-CABLE を同梱予定（公式 licensing ページで同梱・サイレントインストール可を確認。出典表示と寄付案内が条件）
- 署名は SignPath（無料）に申請 → 断られたら Certum

- 見た目（2026-11-23）：和風（藍・青海波・朱・金・生成り・明朝体）の1画面・スクロールなし。マイクのスイッチは Blender で作った立体のたこ焼き
  - 原本：`tools/blender_takoyaki.py`（Cycles。ソースは生地の表面にシェーダーで塗る。鰹節は縮れた薄い板を driver で揺らす48コマのループ）→ `tools/compose_takoyaki.py`（アイコン・確認シート・GIF）→ `tools/export_takoyaki_assets.py`（iOS の WebP 49枚 2.4MB、AppIcon、Windows の takomic.ico）
  - 床の影（shadow catcher）が全面にうっすら乗るので、書き出し時に枠の値を差し引き、円形に切っている
  - 声が大きいほど鰹節が速く踊る。湯気は SwiftUI の Canvas。「視差効果を減らす」設定では止まる
  - 「別の PC につなぐ」「登録を解除」は右上の「…」メニューへ移した
- スピーカー機能（2026-11-23）：iPhone の3つ目のトグル「PC の音を聞く」。PC は既定の出力を WASAPI ループバックで取り込み（`windows/Takomic.Host/LoopbackSource.cs`）、同じ `/v1/stream` の接続で 48 kHz ステレオ 20 ms を送る（`docs/protocol.md` §4.1）。iPhone は `SpeakerOutput.swift` の受け皿（80 ms ためて開始、300 ms 超は捨てる）から鳴らす。マイクがオフで聞くだけのときは `.playback` にしてマイクを使わない。既定の出力が CABLE Input なら、こだまになるので取り込まない
  - 確認済み：`tests/fake_phone.py listen`（試験音が 3840 バイトのフレームで届く）、シミュレーターでペアリング→聞く→PC 側が取り込み開始。実機（iPhone 13）で PC の音が聞こえることをユーザーが確認（2026-11-23）。マイクと同時に使ったときの回り込みは `tests/echo_check.py` で測定（2026-11-23、ノイズ抑制オンの既定設定、iPhone 13）：PC で 660 Hz・-17 dBFS の試験音を鳴らしても、CABLE Output の 660 Hz は無音時と同じ約 -100 dBFS で、戻りは見られなかった（送った音より 80 dB 以上小さい）。全体の音量は2回の測定で +20 dB と +8 dB とばらつき、試験音の周波数を含まないので、部屋の物音と見ている【推測】。ノイズ抑制オフでの測定はしていない
  - デバッグ版だけの起動引数 `-TakomicPairURL <URI>`：シミュレーターで「Open in Takomic?」を出さずにペアリングする

- 多言語対応（2026-11-23）：日本語＋英語
  - iOS：コードの日本語がキー。英訳は `tools/make_ios_strings.py` が `Localizable.xcstrings` / `InfoPlist.xcstrings` を生成（表を直して再実行）。developmentLanguage ja
  - Windows：`L.T("日本語")` / `L.F("…{0}…", x)`、英訳は `windows/Takomic.Host/L.cs`。英語以外の Windows では英語表示。`TAKOMIC_LANG=en` で試せる。`python tests/check_windows_strings.py` で訳漏れを検査
- 初回画面（2026-11-23 ユーザー指示）：中央上に大きな明朝「Takomic」＋金のカナ「タコマイク」、たこ焼き、説明、はじめかた、最下部に「PC を追加」ボタン（親指の届く位置）。タグライン「声を、PC へ」は削除
- 公開サイト（2026-11-23 公開・ユーザー承認済み「一番リスクが少ない方法で」）：https://takomic.shibehasu.com
  - `site/`：Cloudflare Worker `takomic-site`（静的ページ＋`/download/Takomic.exe` と `.sha256` だけを R2 `takomic-downloads` から配る）。R2 は非公開（r2.dev 無効）、workers.dev なし、http→https 301、CSP 等のヘッダー（`site/public/_headers`）、`/.well-known/security.txt`
  - デプロイ（Mac）：`cd ~/Projects/iphone-mic/site && wrangler deploy`。exe 更新は `site/wrangler.toml` の冒頭のコメントの2行
  - 会社サイト shibehasu.com（`~/Projects/Shibehasu/shibehasu-site`）には触っていない（下書きブランチがあり、Direct Upload で丸ごと上書きになるため）
  - 公開中の exe：SHA-256 3A0E6569…F3B7E8（未署名）
- **App Store 審査に提出済み（2026-11-23 17:54、1.0.1 ビルド 202611231737、Waiting for Review）**。審査に通れば自動で公開される設定（ユーザー指定）
  - 最初は 17:20 にビルド 202611231653 で提出したが、初回画面のボタン位置を直すため取り下げ（Developer Rejected）、ビルドと初回画面のスクリーンショット（日英）を差し替えて再提出した（ユーザー指示）
  - 初回画面は上から固定の間隔で積み、余りを上下に分ける。ボタンは画面の高さの約85%（17 Pro Max・16e で確認）
  - 掲載文・キーワード・審査メモの原本：`docs/appstore_metadata.md`。スクリーンショット：`design/appstore/*_1206.png`（1206×2622。1320×2868 は受け付けられなかった）
  - カテゴリ 仕事効率化／ユーティリティ、年齢 4+、データ収集なし、無料、174 の国と地域（中国本土は除外：セキュリティ評価と AIGC 申告が要るため）、Apple Silicon Mac での配布はオフ
  - 審査の連絡先は Kotoball と同じ（ユーザー指定）。ASC の入力欄は React で、値の代入だけでは保存されない欄がある（連絡先・Notes・Sign-in チェック）。InputEvent を送るか実クリックで入れ、再読込して確認すること
  - App Store Connect は Mac の Chrome がサインイン済み（Windows の Chrome ではサインイン画面のままだった）

## 次の一手
1. 審査の結果を待つ（最大48時間、メールで通知）。リジェクトなら理由を読んで対応（想定：Windows が必要なことによる 2.1 指摘 → デモ動画を用意して返信）
2. Windows 版のコード署名（SignPath 申請 → だめなら Certum）。今は未署名で SmartScreen が出る
3. ~~公開リポジトリ化~~ 済み（2026-12-04）。App Store の URL 書き換えと 1.0.3 の提出、そのあと旧サイトの撤去（確認してから）
4. Android 版（Google Play アカウントができてから）

## コマンド
- 試験用の Python 環境は 2026-11-23 に削除した。使うときは作り直す：`py -3 -m venv .venv` → `.venv\Scripts\python -m pip install numpy sounddevice websockets aiohttp pillow`
- Windows ビルド：`dotnet publish windows/Takomic.Host -c Release -o %LOCALAPPDATA%\Programs\Takomic`
- **iPhone のビルドはパスワード不要**（2026-11-23〜）：Mac のログイン中の画面側で動く LaunchAgent `jp.shibehasu.koemic.build` に頼む。Mac にログインしていることが条件
  - 開発版の導入：`ssh mac ~/Projects/iphone-mic/ios/remote.sh install <UDID>`（開発用 iPhone の UDID は git 管理外の `CLAUDE.local.md`。リポジトリを公開しても見えないように外した）
  - TestFlight：`ssh mac ~/Projects/iphone-mic/ios/remote.sh testflight`（再アップロードだけなら `upload`）
  - 常駐の入れ直し：`ssh mac ~/Projects/iphone-mic/ios/remote.sh setup`
  - 受け付ける作業はこの3つだけ（任意のコマンドは実行しない）
- 旧手順（毎回パスワードが要る）：`ssh -t mac ~/Projects/iphone-mic/ios/build_install.sh <UDID>` / `ios/testflight.sh`

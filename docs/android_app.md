# Takomic for Android

## まとめ（先に結論）

- Android のスマホを Windows のマイクにするアプリ。iPhone 版と同じ通信のしかた（`docs/protocol.md`）で、同じ Windows 版の Takomic につながる
- ビルドが通り、Android エミュレーターで主な機能をすべて確かめた（組む・送る・画面オフ・PC の再起動からの復帰・偽の PC の拒否・PC の切り替え・招待の QR・「PC の音を聞く」・日英の画面・署名済み Release）。記録は [android_test_log.md](android_test_log.md)
- **本物のスマホでは、まだ一度も動かしていない**。マイクの音質、メーカー独自の省電力、Bluetooth、カメラでの QR 読み取りなどは未確認（下の「確かめていないこと」）
- 署名済みの APK はこの PC の F: にだけある。GitHub Releases への公開と Google Play への登録はまだ（オーナーが決める）
- アプリの識別子（applicationId）は **`io.github.sosakubito_cyber.takomic` に決定**（会社のドメイン shibehasu.com と切り離しておくため）

## アプリがすること

- PC の Takomic が出す QR コードを読む（または `takomic://pair?...` のリンクを開く）と、その PC と組む。PC の鍵（証明書の指紋）を QR の値と照らし合わせ、違えばつながない
- たこ焼きを 0.6 秒長押しすると、スマホのマイクの音を PC に送り始める（もう一度長押しで止める）。PC 側では VB-CABLE を通して、Windows のどのアプリからもマイクとして使える
- 画面を消しても、ほかのアプリを使っていても送り続ける（「マイク」の種類の常駐サービス＝フォアグラウンドサービス）。通信が切れたら自分でつなぎ直す
- PC を何台でも覚え、PC の欄から切り替えられる。マイクはオンのまま
- 「別のスマホを追加」で、PC が発行した一回きり・5 分の QR をスマホの画面に出す（新しいスマホがそれを読む）
- 「PC の音を聞く」をオンにすると、PC で鳴っている音をスマホで聞ける
- 日本語と英語。見た目は iPhone 版と同じ（藍と青海波、朱と金、たこ焼き）

## ビルドのしかた

C ドライブを使わないよう、道具はすべて `F:\AndroidDev` に置いてある（JDK 21、Android SDK、Gradle のキャッシュ、エミュレーターの AVD、一時ファイル）。Android Studio は入れていない。環境変数はその場のシェルだけに設定する（システムの設定は変えない）。

```powershell
# PowerShell
. C:\Users\thebi\Projects\takomic-android\android\env.ps1
cd C:\Users\thebi\Projects\takomic-android\android
.\gradlew.bat assembleDebug          # 試験用（試験音あり、パッケージ名の末尾に .debug）
```

```bat
rem cmd
call C:\Users\thebi\Projects\takomic-android\android\env.cmd
cd /d C:\Users\thebi\Projects\takomic-android\android
gradlew.bat assembleDebug
```

（`env.ps1` / `env.cmd` / `env.sh` は `JAVA_HOME`、`ANDROID_HOME`、`ANDROID_AVD_HOME`、`GRADLE_USER_HOME`、`TEMP` などを F: に向ける。ビルドの成果物も `TAKOMIC_BUILD_DIR`（= `F:\AndroidDev\build`）に出るので、リポジトリのある C: は使わない。別の場所に置くときは `TAKOMIC_ANDROID_ROOT` で変えられる。env を読み込まずにビルドすると、成果物は従来どおり `android\app\build` に出る。）

できあがるファイル：

- Debug：`F:\AndroidDev\build\app\outputs\apk\debug\app-debug.apk`（約 35 MB。縮小なし）
- Release：`F:\AndroidDev\build\app\outputs\apk\release\app-release.apk`（約 11 MB。R8 で縮小）

主な版：AGP 9.5.3（Kotlin は AGP に内蔵）、Kotlin Compose コンパイラ 2.5.0、Gradle 9.9.3、Compose BOM 2026.12.00、OkHttp 5.5.1、Conscrypt 2.5.3、CameraX 1.7.0、ZXing 3.5.4。

- **compileSdk は 37.2**（Android 17 の小改訂版）。Compose BOM 2026.12.00（Compose 1.13）が「37.1 以上でコンパイルすること」を求めるため。書き方は AGP 9 の `compileSdk { version = release(37) { minorApiLevel = 2 } }`
- **targetSdk は 36（Android 16）のまま**。37 にすると Android 17 の「ローカルネットワークの許可」（`ACCESS_LOCAL_NETWORK`）が必要になり、同じ Wi-Fi の PC につなぐ前に利用者に許可を求める画面と処理を足さなければならない（[Android の説明](https://developer.android.com/privacy-and-security/local-network-permission)：「targetSdk 37 以上のアプリだけが必要。36 以下は INTERNET の許可で暗黙に許される」）。Google Play の今の要件（新規・更新とも targetSdk 36 以上、2026-08-31 から）は 36 で満たしている
- minSdk は 26（Android 8.0）

### SDK の部品について（この PC で起きたこと）

新しい `sdkmanager`（中身は `android` CLI に置き換わった）で入れようとしたところ、外付けの F: ドライブ上での展開が非常に遅く（毎秒 0.3 MB ほど）、入れ直した Android 17 のプラットフォームは `android.jar` が消えた状態になった。そこで、システムイメージ（API 36 と API 26 の x86_64 Google APIs）とプラットフォーム 37.0／37.2 は Google の公式サーバーから `curl` で取り、公式の一覧（repository XML）の SHA-1 と照らし合わせてから `tar` で展開し、SDK が部品を認識するための `package.xml` を書いた。build-tools 36.0.0 と platforms 36 は `sdkmanager` で入ったもの。

## エミュレーターで動かす

```powershell
. C:\Users\thebi\Projects\takomic-android\android\env.ps1
$env:ANDROID_ADB_SERVER_PORT = '5039'   # 別の作業の adb（5037）と混ざらないように
Start-Process emulator -ArgumentList '-avd','takomic-api36','-no-window','-no-audio','-no-boot-anim','-gpu','swiftshader_indirect' -WindowStyle Hidden
adb install -r F:\AndroidDev\build\app\outputs\apk\debug\app-debug.apk
adb shell pm grant io.github.sosakubito_cyber.takomic.debug android.permission.RECORD_AUDIO
```

Debug ビルドだけの操作（画面を触らずに試すため）：
`adb shell am start -n io.github.sosakubito_cyber.takomic.debug/app.takomic.MainActivity --es takomic_action <操作>`
（`start` `stop` `listen_on` `listen_off` `tone_on` `tone_off` `invite` `main` `list` `switch:<hostId>`）。
カメラを使わずに組むには `adb shell "am start -a android.intent.action.VIEW -d 'takomic://pair?...'"`。

本物のスマホに入れるときは、USB デバッグをオンにして `adb install -r app-release.apk`。または APK をスマホに移して開く（「提供元不明のアプリ」を許可する）。

## どう確かめたか

[android_test_log.md](android_test_log.md) に、手順・ログ（PC 名と IP は伏せた）・画面写真（`docs/images/android/`）をまとめた。要点：

- 試験用の PC 側は Windows 版の Debug ビルドを `TAKOMIC_PROFILE` で 3 つ別々に動かした（本物の Takomic には触れていない）
- 実機もマイクも無いので、Debug ビルドの「試験音」（440 Hz、約 −46 dBFS）を送った
- 画面オフ＋Doze 強制で 2 分 40 秒以上、毎秒約 103 KB の送信が続いた。常駐サービスの種類は microphone
- PC 側の再起動から約 1 秒でつながり直した。指紋を 1 文字変えた QR は拒否した
- Release（R8 で縮小）でも組めて送れた
- Android 8.0（API 26）のエミュレーターでも、同梱の Conscrypt で TLS 1.3 を話して組めて送れた（末尾の追記）
- 画面の崩れを 4 か所見つけて直した（暗い背景で読めない上端のアイコン、英語での文字の重なり、下で切れる行、画面の低い機種で潰れる設定欄）

## 確かめていないこと（理由）

- **本物のマイクの音質と、Android の雑音抑制**：エミュレーターに本物のマイクが無い（`-no-audio`）。雑音抑制（`VOICE_COMMUNICATION` と NoiseSuppressor／AEC）の効き方は機種ごとに違う
- **「PC の音を聞く」中の回り込み（エコー）**：マイクと雑音抑制を使ったまま通話として再生するので、スマホのスピーカーの音がマイクに戻らないかは実機の耳でしか確かめられない
- **メーカー独自の省電力（Xiaomi、Huawei、OPPO、Samsung など）**：標準の Android（エミュレーター）では画面オフ・Doze でも止まらなかったが、メーカーが独自にアプリを止める機種がある。必要なら利用者に「電池の最適化をしない」設定を案内する
- **Bluetooth のヘッドセット・イヤホン**：エミュレーターでは試せない
- **NSD／mDNS で PC を探し直す動き**：エミュレーターの NAT はマルチキャストを通さず、試験用の PC 側も mDNS を出さないため。今回はアドレスが変わらないので不要だった
- **アプリ内のカメラでの QR 読み取り**：エミュレーターの仮想カメラでは試していない。今回はリンクで組んだ
- **Android 9（API 28）と、Android 8 の実機**：TLS 1.3 は Android 8.0（API 26）のエミュレーターで確かめた（末尾の追記）。API 28 と実機では試していない
- **Android 17（API 37）の端末**：エミュレーターは Android 16 と 8 だけで試した。targetSdk 36 のアプリは Android 17 でもローカルネットワークの許可なしで動く想定（Google の説明による）だが、未確認
- **PC 側の待ちが増えたまま戻らない件**：「PC の音を聞く」を切り替えると、PC 側の待ちが 10〜30 ms から約 200 ms に増えたまま戻らなかった（エミュレーターで観察）。PC 側は 250 ms を超えたときしか詰めないため。実機で起きるか、PC 側で詰める改善が要るかは未確認
- **組むのに失敗したときマイクがオフのまま**：今つないでいる PC への送信もいったん止まる。設計どおり（iPhone 版と同じ考え方）なので変えていない

## 署名（Release）

- 鍵：`F:\AndroidDev\signing\takomic-release.p12`（PKCS12、別名 `takomic`、RSA 4096 bit）。git には入れていない
- パスワード：Bitwarden の項目 `app-password/takomic-android/release-keystore`。ビルドのときだけ secrets-toolkit（プロファイル `takomic-android`）が環境変数 `TAKOMIC_KEYSTORE_PASSWORD` として渡す。パスワードそのものはどこにも書かない
- **鍵のファイル自体は Bitwarden に入っていない**（base64 にした中身の登録が断られたため）。**この鍵をなくすと、GitHub で配る APK を上書き更新できなくなる**（Android は同じ鍵で署名された更新しか受け付けない）。オーナーは別の安全な場所（暗号化した USB メモリなど）にもう一部コピーしておくこと
- 署名の証明書の SHA-256：`19:7B:2D:4E:24:7F:28:4A:AA:25:61:A8:D6:78:B4:5A:18:B7:15:68:9F:18:35:68:D3:07:90:19:1C:50:E1:D5`（公開してよい値。利用者が本物の APK か確かめるのに使える）

作り方（PowerShell 5.1。secrets-run は子が stderr に書くと止まるので cmd でくるむ）：

```powershell
$env:TAKOMIC_KEYSTORE = 'F:\AndroidDev\signing\takomic-release.p12'
& C:\Users\thebi\.local\bin\secrets-run.ps1 takomic-android -- cmd /c "cd /d C:\Users\thebi\Projects\takomic-android\android && call env.cmd && gradlew.bat assembleRelease > F:\AndroidDev\tmp\release.log 2>&1"
apksigner verify --print-certs android\app\build\outputs\apk\release\app-release.apk
```

## 決まったこと・オーナーが決めること

- **applicationId：`io.github.sosakubito_cyber.takomic` に決定**。Takomic を会社のサイト（shibehasu.com）と切り離しておくため。iPhone 版の bundle ID は `jp.shibehasu.koemic`（変えられない）なので、Android とは別の名前になる。applicationId は一度公開すると変えられない（別のアプリ扱いになる）
- **GitHub Releases で APK を公開するか**：オーナーが決める。公開する場合は APK と SHA-256、署名証明書の SHA-256 を添える
- （この作業の中で決めたこと）compileSdk 37.2・targetSdk 36・minSdk 26、署名は APK Signature Scheme v2（minSdk 26 なので v1 は不要）、Debug ビルドのパッケージ名は末尾に `.debug` を付けて Release と並べて入れられるようにした

## Google Play に出すなら

Google の Play Console ヘルプで 2026-12-05 に確認した内容：

1. **開発者アカウント**：登録料は 1 回だけ 25 米ドル（[Play Console を使い始める](https://support.google.com/googleplay/android-developer/answer/6112435)）
2. **2023-11-13 以降に作った個人のアカウントは、本番公開の前に「クローズドテスト」が必要**：「最低 12 人のテスターが、14 日間続けて参加している」こと。その後に本番公開を申請する（[新しい個人デベロッパー アカウントのテスト要件](https://support.google.com/googleplay/android-developer/answer/14151465)）
3. **Play アプリ署名**：Google がアプリの署名鍵を管理し、F: の鍵は「アップロード鍵」（Play に上げる App Bundle に署名する鍵）になる。新しいアプリは Google が作る鍵で自動的に登録される（[Play アプリ署名](https://support.google.com/googleplay/android-developer/answer/9842756)）。このため Play 版と GitHub 版は別の鍵で署名されることになり、同じスマホで互いに上書き更新はできない。Play には APK ではなく App Bundle（`gradlew bundleRelease` の `.aab`）を上げる（「新しいアプリは AAB 必須」という一文はそのページでは確認できなかった。未確認）
4. **フォアグラウンドサービスの申告**：Android 14 以上を対象にするアプリは、使う種類（Takomic は microphone）を Play Console の「アプリのコンテンツ」で申告する。機能の説明、止められたときの影響、**機能を見せる動画のリンク**、用途（microphone は「Background Audio Access」）が要る。動画では「利用者が自分でマイクの録音を始める様子」を見せる（[フォアグラウンド サービスの要件](https://support.google.com/googleplay/android-developer/answer/13392821)）
5. **データ セーフティ**：Play で公開するアプリはすべて「データ セーフティ」の表を出す。データを集めないアプリも、プライバシーポリシーのリンクを付けて出す（[データ セーフティ](https://support.google.com/googleplay/android-developer/answer/10787469)）。Takomic は音声を同じネットワークの PC に直接送るだけで、開発者のサーバーには何も送らない
6. **targetSdk の要件**：新しいアプリと更新は Android 16（API 36）以上が対象であること（2026-08-31 から。11-01 までの延長申請あり）（[対象 API レベルの要件](https://support.google.com/googleplay/android-developer/answer/11926878)）。今の 36 で満たしている。来年 Android 17（API 37）が必須になったら、上のローカルネットワークの許可に対応する必要がある

## 追記：Android 8.0（API 26）での TLS 1.3

Android 8 と 9 は TLS 1.3 を内蔵していないので、アプリは起動時に同梱の Conscrypt を一番目の暗号の提供元にする。PC 側は TLS 1.3 しか受け付けない。
Android 8.0（API 26）のエミュレーターに署名済み Release を入れて試した結果、組む・送る（`ready`、PC 側 `streaming from` と `audio from ... arriving`）までできた。つまり Conscrypt の TLS 1.3 と、証明書の指紋の照合が Android 8 でも働いている。詳しくは [android_test_log.md](android_test_log.md) の「26」。

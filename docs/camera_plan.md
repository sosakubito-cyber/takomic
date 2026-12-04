# カメラモードの実現可能性（試作の報告と計画）

## 要約

- **Windows 11 で「Takomic Camera」という仮想のカメラを作れることを確かめた。** Windows 11 に標準で入っている仕組み（`MFCreateVirtualCamera`）を使い、動くテスト画面を流す小さな部品を作った。**Windows のカメラアプリと Chrome のカメラの両方で、1280×720・30 fps の動く映像が映った。** 結果は「1. 試作の結果」に証拠（スクリーンショット）とともにまとめた。
- カメラアプリで映るまでに時間がかかった原因は、Takomic Camera ではなく **Windows の許可の仕組み**だった。カメラアプリは「カメラとマイク」両方の使用許可が要るが、この PC では許可を尋ねる画面が出ないまま許可管理サービスが詰まっていた。サービスを再起動し、設定で両方の許可をオンにしたら映った（1.3）。製品では、サポートページにこの手順を書いておく必要がある。
- いちばん難しいと見ていた Windows 側は、**管理者権限での1回の登録**が要ることを除けば、追加のドライバーも署名済みドライバーも要らない。
- iPhone 側の最大の制約は、**iPhone のカメラはアプリが画面の前にあるあいだしか動かない**こと。マイクのように「画面を消してポケットに入れたまま」は使えない。カメラモードは「iPhone を台に立て、Takomic を開いたまま使う」前提で設計する。
- 映像は iPhone の部品（VideoToolbox）で H.264 に圧縮し、今の音声とは**別の WebSocket 接続**（同じ暗号化・同じ認証）で送り、PC 側で Windows 標準の H.264 デコーダーで戻す案を勧める。
- **Windows 10 は今回の仕組みが使えない。** 対応するなら OBS と同じ方式（DirectShow フィルター）を別に作る必要があり、それでも Windows 標準のカメラアプリには映らない。まず Windows 11 だけで出すことを勧める。
- この先の作業（iPhone 側の実装、配布中の Windows 版への組み込み、公開）は、ユーザーの承認を得てから始める。

用語：
- **仮想カメラ**：実物のカメラがなくても、Windows からはカメラとして見える装置。Zoom や Teams などで普通のカメラと同じように選べる。
- **メディアソース**：Windows に映像のコマを渡す部品（COM という Windows の部品の形式で作る DLL）。
- **Frame Server（フレームサーバー）**：Windows 10/11 に入っているサービス。カメラの映像を受け取り、複数のアプリに同時に配る。

---

## 1. 試作の結果

### 1.1 作ったもの

`windows/Takomic.Camera/`（ブランチ `camera-spike`。配布中の Windows 版には触っていない）

| ファイル | 役目 |
|---|---|
| `source/` | メディアソースの DLL（`takomic_camera_source.dll`）。1280×720・30 fps のテスト画面（カラーバー、跳ねるたこ焼き色の玉、流れる虹色の帯、時刻とコマ番号）を NV12 と RGB32 の2形式で出す |
| `ctl/` | 仮想カメラを入れたり消したりする小さなコンソールアプリ（`takomic-camera.exe`）。起動中だけカメラが現れ、Enter か窓を閉じると消える。`selftest` で DLL を登録なしに直接動かしてコマを画像に保存できる |
| `install-camera.cmd` / `uninstall-camera.cmd` | 管理者権限で DLL を `C:\Program Files\TakomicCameraSpike\` に置いて登録する／消す |
| `run-camera.cmd` | カメラをオンにする（制御アプリを最小化で起動。`takomic-camera stop` か窓を閉じるとオフ） |
| `restart-camera-services.cmd` | 開発用。Frame Server が固まったときに管理者権限で再起動する |
| `tools/camera-test.html` | ブラウザのカメラ試験ページ（`getUserMedia`） |

作り方の要点：
- **言語は Rust**（Microsoft 公式の `windows` クレート 0.58）。この PC には C++ のコンパイラ（Visual Studio）が入っておらず、入れるには数 GB と管理者権限が要るため、すでに入っている Rust の GNU 版で作った。DLL が使うのは Windows に最初から入っている DLL だけ（追加の実行時ライブラリは不要）
  - `windows` クレートの最新版（0.101）は、ビルドに GNU の補助ツール（dlltool とアセンブラ）を要求するため使えなかった。0.58 は必要なものを同梱しているのでそのまま通る
  - 製品にするときは GitHub Actions（Visual Studio 入り）でビルドすればよく、言語は C++ に変えてもよい。手本にした公開サンプル（smourier/VCamSample、MIT ライセンス）は C++
- **登録は HKLM（PC 全体）でなければ Windows に見えない。** Frame Server はサービスとして動くので、ユーザー単位（HKCU）の登録は読まない。つまり**管理者権限が1回必要**。今の Takomic は管理者権限なしで入るので、カメラモードを入れるときだけ「はい」を押してもらう流れになる
- **DLL はサービスが読める場所に置く。** Frame Server は「Local Service」、もう1つのサービス（Frame Server Monitor）は「Local System」という別のアカウントで動き、ユーザーのフォルダ（`C:\Users\…`）は読めない。だから `Program Files` に置く
- 仮想カメラの寿命は「起動したアプリが動いているあいだ」（Session）にした。Takomic が止まれば、カメラも Windows から消える

### 1.2 確かめたことと証拠

確認した環境：Windows 11 Home 26H2（ビルド 26300）、カメラアプリ 2026.2608.1.0、Chrome（試験用の別プロファイル）。2026-12-04。

| 確認 | 結果 | 証拠 |
|---|---|---|
| DLL を直接動かす自己テスト（登録なし） | **できた。** NV12・RGB32 とも、開始 → コマ 3 枚 → 停止 → 形式の切替 → 終了の手順が通った | `images/camera/selftest_nv12.png` |
| Windows への登録 | **できた。** 管理者権限で HKLM に登録。`MFCreateVirtualCamera` → `Start` が通り、デバイス `SWD\VCAMDEVAPI\…`（「Windows Virtual Camera Device」）が現れた。Frame Server（svchost）が DLL を読み込んだことをログで確認 | `C:\ProgramData\TakomicCamera\camera.log` |
| Media Foundation のアプリから見える | **見えた。** 一覧に「Takomic Camera (Windows 仮想カメラ)」の名前で出る（Windows が「(Windows 仮想カメラ)」を自動で付ける）。Frame Server 経由でコマを読み、画像に保存できた | `images/camera/frameserver_rgb32.png` |
| **ブラウザ（Chrome）のカメラに映る** | **映った。** `getUserMedia` で「Takomic Camera (Windows 仮想カメラ)」を選ぶと 1280×720・30 fps で動く映像が出た。DLL 側の記録では 10.0 秒で 300 コマ（30 fps ちょうど） | `images/camera/chrome_1.png`、`chrome_2.png`（数秒あけて撮影。時刻とコマ番号が進んでいる） |
| カメラアプリと同じ API（WinRT の `MediaCapture`）で開く | **開けた。** 共有モード・排他モード・GPU を使う設定の 3 通りすべてで初期化 → 受信開始 → 3 秒で 30 コマ | `takomic-camera winrt [exclusive] [gpu]` の出力（付録の手順 4） |
| **Windows のカメラアプリに映る** | **映った**（許可の問題を解いたあと。経緯は 1.3）。動画モードのプレビューに、動く映像が 30 fps で出た（DLL 側の記録で 10.000 秒に 300 コマ） | `images/camera/camera_app_1.jpg`、`camera_app_2.jpg`（約 6 秒あけて撮影。20:41:47 → 20:41:53、#001723 → #001912） |
| Zoom / Teams | **未確認。** Zoom は入っていない。Teams は入っているがサインインが要るため、今回は試していない | — |

![自己テストで取り出したコマ（NV12 を RGB に戻したもの）](images/camera/selftest_nv12.png)

![Chrome のカメラ試験ページに映った Takomic Camera](images/camera/chrome_1.png)

![数秒後。時刻とコマ番号が進んでいる](images/camera/chrome_2.png)

![Windows のカメラアプリに映った Takomic Camera](images/camera/camera_app_1.jpg)

![約 6 秒後。時刻とコマ番号が進んでいる](images/camera/camera_app_2.jpg)

**見つけた不具合と直したこと（製品にするときの注意点でもある）**

1. **コマの間隔は映像源が自分で守る必要がある。** Frame Server はコマを渡すとすぐ次を要求してくるので、即答すると毎秒 370 コマ近く流れ、受け手（このときは Chrome）が毎秒数百コマを受け取る状態になった。1/30 秒ごとに出すよう直した
2. **終了処理で互いに待ち合って止まる（デッドロック）おそれ。** 自分の鍵を持ったまま Windows 側の終了処理を呼んでいたため、Frame Server サービスが「停止処理中」から抜けなくなることがあった。鍵を放してから呼ぶよう直した。直したあとの版では、サービスの停止で固まる現象は再現していない（試行は 1 回だけ）【要確認：Phase 1 で繰り返し試す】
3. **使用中の DLL は上書きできない。** 入れ直しのときは古い DLL を別名に変えてから置き、サービスを再起動する（`install-camera.cmd` に反映済み）
4. 制御アプリを 2 つ同時に起動すると、2 つ目が失敗してカメラが一覧から消えた。1 つしか起動しないようにした
5. Claude アプリの中から起動した制御アプリは、`takomic-camera stop` で止まらないことが 1 回あった（エクスプローラーから起動したものは止まった）。製品では Takomic 本体が仮想カメラを持つので、この仕組みは使わない【要確認】

### 1.3 カメラアプリで映らなかった原因（Windows の許可の仕組み）

カメラアプリは最初、起動画面（カメラのアイコン）のまま止まった。調べた順に書く。

1. **仮想カメラを消すと、カメラアプリはすぐ「カメラが見つかりません（0xA00F4244）」を出す。** 仮想カメラがあるときだけ止まる
2. **カメラアプリは、Takomic Camera を開きにすら来ていなかった。** Frame Server の動作記録（イベントログ `Microsoft-Windows-MF-FrameServer/Camera_FrameServer`）に、カメラアプリのプロセスが一度も出てこない。カメラアプリと同じ API での「探す → 開く → 受け取る」は、こちらの試験ではすべて通った（`takomic-camera winrt-enum`、`winrt`）
3. **止まっているカメラアプリのスレッドを調べると、許可を確認する部品（CapabilityAccessManagerClient）が、Windows の許可管理サービス（camsvc）の返事を待ったままだった**
4. この PC では、サンドボックス型のアプリ（カメラアプリ、Claude アプリなど）のカメラ使用許可が「未確認（Prompt）」のままで、**許可を尋ねる確認画面が一度も出ていなかった**。表示できない確認要求が残ったまま、許可管理サービスが後続の要求を待たせていたと見ている【推測：サービス内部は見ていない】
5. 許可管理サービスを再起動すると、カメラアプリはすぐ「許可が必要です（カメラとマイクをこのアプリで使用できるように設定を変更します）」を出した
6. 設定（プライバシーとセキュリティ）で、カメラアプリの**カメラとマイク**の両方をオンにしたら、映った（ユーザーに切り替えてもらった）

製品にするときに残すこと：
- **サポートページの「映らないとき」に、Windows の設定で「カメラ」と「マイク」の両方を、使うアプリに許可する手順を書く。** カメラアプリはマイクの許可も要る
- デスクトップアプリ（Chrome、Zoom など）は「デスクトップ アプリがカメラにアクセスできるようにする」で一括して許可される。サンドボックス型のアプリ（カメラアプリ、新しい Teams など）はアプリごとの許可が要る【要確認：新しい Teams で確かめる】
- 仮想カメラが現れた直後、カメラを使うアプリの初期化が毎回約 5 秒待たされることが Frame Server の記録に出ている（その後は普通に動く）。Windows 側の待ち時間切れと見られる【要確認：Phase 1 で原因を調べる】
- 許可の値をレジストリに直接書いても効かなかった（Windows は許可を別の場所にも持っている）。製品から許可を勝手に変えることはしない

---

## 2. iPhone から PC まで、映像をどう運ぶか

```mermaid
flowchart LR
  A["iPhone のカメラ<br/>AVCaptureSession"] --> B["H.264 に圧縮<br/>VideoToolbox"]
  B -- "TLS 1.3 WebSocket<br/>/v1/video（音声とは別の接続）" --> C["Takomic for Windows<br/>（トレイのアプリ）"]
  C --> D["H.264 を戻す<br/>Media Foundation の<br/>デコーダー"]
  D -- "共有メモリ<br/>（最新の1コマ）" --> E["メディアソース DLL<br/>（Frame Server の中）"]
  E --> F["Zoom・Teams・ブラウザ<br/>・カメラアプリ"]
```

### 2.1 iPhone のカメラは「前に出ているあいだ」だけ

- iPhone では、アプリが裏に回る・画面が消えると、カメラの取り込み（`AVCaptureSession`）は止められる。マイクは裏でも動き続けられる（Takomic の音声はこれを使っている）が、カメラにはこの許可がない
- 例外として「複数のアプリが前に出ているときもカメラを使える」設定（`isMultitaskingCameraAccessSupported`）がある。iPad のステージマネージャなどが主な対象で、**iPhone で使えるかは機種・OS 版で報告が割れている**【要確認】。開発者フォーラムには「通話アプリ用の背景モード（VoIP）とピクチャ・イン・ピクチャを組み合わせると iPhone でも動いた」という報告があるが、Apple の公式な説明ではなく、通話アプリでないのに VoIP を名乗ると審査で問題になりうる（App Review Guidelines 2.5.4：背景モードは本来の目的にだけ使う）
- したがって設計は次のとおりにする
  - カメラをオンにすると、Takomic は画面を開いたまま、自動で画面が消えないようにする（`isIdleTimerDisabled`）
  - 裏に回ったら、PC には「iPhone の画面が閉じられました」という待機画面を流す（映像が固まったまま残らないように）。マイクはそのまま続ける
  - 長時間の利用は発熱と電池が課題。720p・30 fps を既定にし、温度が上がったら fps を下げる【推測：実機で測る】

### 2.2 圧縮：H.264（あとで HEVC）

- 生のコマ（720p の NV12 で 1 コマ約 1.4 MB、30 fps で毎秒約 330 Mbps）は Wi-Fi では送れないので圧縮する
- iPhone の圧縮回路を使う `VTCompressionSession`（VideoToolbox）で **H.264** にする。720p・30 fps なら毎秒 2〜4 Mbps 程度で十分きれいに見える【推測】
  - 遅れを小さくする設定：リアルタイム指定、B フレームなし、キーフレーム（単独で表示できるコマ）は 2 秒ごと＋PC から要求されたとき
- **HEVC（H.265）** は同じ画質でおよそ半分の量になるが、Windows で HEVC を戻すには「HEVC ビデオ拡張機能」（Microsoft Store、有料の場合あり）が要る PC がある。まず H.264 で作り、HEVC は後で選べるようにする

### 2.3 送り方：今の暗号化された接続の隣に、映像用の接続をもう1本

| 案 | 中身 | 長所 | 短所 |
|---|---|---|---|
| A. 今の `/v1/stream` に混ぜる | 音声と映像を同じ接続で交互に送る | 接続が1本で済む | 映像の大きなコマが詰まると、**音声まで遅れる**（TCP は順番を守るので、前が詰まると後ろも待つ） |
| **B. 映像用の `/v1/video` を別に張る（勧める案）** | 同じ TLS 1.3・同じ指紋照合・同じ端末の秘密で、映像専用の WebSocket を開く | 音声に影響しない。今の仕組み（ペアリング・認証・再接続）をそのまま使える | 接続が2本になる |
| C. UDP（RTP / WebRTC） | 遅れたコマは捨てる前提の送り方 | 電波が悪いときの遅れが小さい | 暗号化と認証を作り直す必要があり、仕事が数倍になる |

案 B の約束事（下書き。実装時に `docs/protocol.md` に足す）：
1. スマホ → ホスト：`{"type":"video_hello","v":1,"deviceId":"…","secret":"…","codec":"h264","width":1280,"height":720,"fps":30}`
2. ホスト：認証が通れば `{"type":"video_ready"}`
3. 以後、スマホは**バイナリ**で 1 コマずつ送る：先頭 1 バイトの印（キーフレームか）＋ 8 バイトの撮影時刻＋ H.264 のデータ（Annex B 形式）
4. ホスト → スマホ：`{"type":"keyframe"}`（キーフレームを要求。つないだ直後やコマが欠けたとき）
5. 遅れを溜めない：スマホは送り待ちが 2 コマを超えたら古いコマを捨て、次はキーフレームから送り直す

### 2.4 Windows 側：受け取る → 戻す → 仮想カメラに渡す

- Takomic for Windows（C#）が映像の接続を受け、Windows 標準の **H.264 デコーダー**（Media Foundation の `CLSID_MSH264DecoderMFT`、GPU が使えれば GPU）で NV12 のコマに戻す
- 戻したコマを仮想カメラへ渡すところが要注意：**メディアソース DLL は Takomic の中ではなく、Frame Server サービスの中で動く**（別のプロセス、別のアカウント）。そのためプロセスをまたぐ受け渡しが要る
  - 勧める方法：**共有メモリ**に「最新の 1 コマ」を書き、メディアソースは `RequestSample` のたびにそれを読む。新しいコマが来ていなければ前のコマを繰り返し、一定時間来なければ「iPhone を待っています」の画面を出す
  - 共有メモリはサービス側（メディアソース）が作り、操作しているユーザーにだけ書き込みを許す。サービスと普通のアプリのあいだで名前付きの共有メモリを使うには、名前の置き場所（`Global\`）と権限の設定が要る【要確認：Phase 1 で試す】
  - 720p の NV12 は 1 コマ約 1.4 MB なので、コピーの負担は小さい
- 遅れの見込み（撮影から画面まで）：圧縮 10 ms 前後＋ Wi-Fi 5〜30 ms ＋戻す 5〜10 ms ＋表示の待ち 33 ms 前後で、**合計 100 ms 前後**【推測：Phase 2 で時計を映して測る】

---

## 3. Windows 10 の選択肢

`MFCreateVirtualCamera` は **Windows 11（ビルド 22000）以降**にしかない（Microsoft の API 説明の要件欄）。Windows 10 で同じことをする方法と費用：

| 方法 | 見えるアプリ | 費用 |
|---|---|---|
| **DirectShow フィルター**（OBS の仮想カメラと同じ方式） | 古い仕組み（DirectShow）で探すアプリ：Zoom、Discord、OBS、多くのブラウザなど | 別の部品を C++ で一から作る。32 ビットと 64 ビットの 2 つが要る。登録はやはり管理者権限。**Windows 標準のカメラアプリなど、新しい仕組み（Media Foundation）だけで探すアプリには映らない**（OBS のフォーラムで繰り返し報告されている）。参考になる公開部品（softcam など）はある |
| カーネルドライバー（AVStream） | すべて | ドライバーの署名（EV 証明書と Microsoft の審査）が要り、費用と手間が大きい。勧めない |
| 何もしない（Windows 11 だけ） | — | Windows 10 の利用者にはカメラの切替を出さない |

勧め：**まず Windows 11 だけで出す。** Windows 10 は 2025 年 10 月に通常のサポートが終わっており、新しい機能の対象として小さくなっていく。要望が来たら DirectShow 版を別の段階として見積もる。Windows 11 でも DirectShow で探すアプリがあるが、Windows 11 の仮想カメラは DirectShow のアプリからも見えるよう Windows 側が橋渡しをする【要確認：Zoom と Discord で Phase 1 に確かめる】。

---

## 4. App Store とプライバシー

- **カメラの使い道の説明文**（`NSCameraUsageDescription`）：今は「QR コードを読み取るため」だけを書いている。カメラモードを入れるなら「PC のカメラとして映像を送るため」も書き足す（説明文はすべての使い道を説明する必要がある：App Review Guidelines 5.1.1）
- **映像は利用者自身の PC にだけ、家のネットワークの中で、暗号化して送る。** 開発者のサーバーは通らない。App Store の「データの収集」は、開発者や第三者が後から見られる形で端末の外に送ることを指すので、「データ収集なし」の表示は変えなくてよい見込み【要確認：申請時に Apple の定義を読み直す】
- iPhone の画面上部の緑の点（カメラ使用中の表示）は OS が自動で出す。アプリ内でも「PC に映像を送っています」をはっきり表示する。**カメラは既定でオフ**、利用者が自分で入れたときだけ動く
- 背景モード：カメラのために VoIP など本来と違う背景モードを名乗らない（2.5.4）
- 審査：Windows がないと試せないので、音声のときと同じく審査メモに動画を付ける
- Windows 側：仮想カメラは Windows の「設定 → プライバシーとセキュリティ → カメラ」の許可に従う（アプリがカメラを読むときの許可）。仮想カメラの DLL は Windows のサービスの中で動くので、**コード署名の大切さが音声より増す**（未署名の DLL をサービスに読み込ませることへの不安・ウイルス対策ソフトの誤検知）【推測】

---

## 5. 段階計画と完了条件

| 段階 | やること | 完了条件 |
|---|---|---|
| **0. 試作（この報告）** | Windows 11 の仮想カメラにテスト画面を流す | カメラアプリとブラウザで動くテスト画面が見える（1.2 の表）。**達成（2026-12-04）** |
| 1. PC 側の受け口 | メディアソースを「共有メモリの最新コマを出す」形にし、試験用のプログラム（動画ファイルを流す）から映す。待機画面、2 つのアプリで同時に使う、Takomic が止まったときの後片付け | 試験用プログラムの映像がカメラアプリ・ブラウザ・Zoom に映る。1 時間流してメモリが増えない。CPU 使用率を記録 |
| 2. iPhone からの試作 | iOS：取り込み → H.264 → `/v1/video`。Windows：受信 → デコード → 共有メモリ | 実機の映像が Zoom などに映る。時計を映して遅れを測り 150 ms 以内。30 分続けて止まらない。iPhone の温度と電池の減りを記録 |
| 3. 製品の形にする | アプリにカメラの切替（既定オフ）、前後カメラ・向き・左右反転・解像度、Windows の導入（管理者権限の確認を1回）と削除、通信仕様の追記、多言語の文言 | 新しい Windows 11 の PC で「入れる → つなぐ → Zoom で映る」が説明どおりにできる。削除で何も残らない |
| 4. 公開 | App Store の説明文・審査メモ、Windows 版のリリース、サポートページ | 審査を通る。Windows 版を GitHub Releases に出し、ダウンロードして動作確認 |
| （保留）Windows 10 | DirectShow 版 | 段階 2 のあとに要望を見て判断 |

各段階の始めにユーザーの承認を得る。特に段階 2（iPhone の実装）、段階 3（配布中の Windows 版への組み込み）、段階 4（公開）は、承認なしに始めない。

---

## 付録：試作の動かし方（Windows 11）

1. ビルド：`windows\Takomic.Camera\build.cmd`（Rust の GNU 版が要る。終わると自己テストも走る）
2. 登録：エクスプローラーで `install-camera.cmd` をダブルクリック（管理者権限の確認に「はい」）
3. オン：`run-camera.cmd` をダブルクリック。窓を開いているあいだ「Takomic Camera」が現れる
4. 確認：ブラウザのカメラ試験ページ（`tools/camera-test.html` を `python -m http.server` などで localhost から開く）で「Takomic Camera」を選ぶ。コマンドでも確かめられる
   - `takomic-camera list <フォルダ>`：Media Foundation から見えるカメラの一覧。フォルダを付けると、Frame Server 経由で 60 コマ読み、1 枚を BMP に保存
   - `takomic-camera winrt [exclusive] [gpu]`：カメラアプリと同じ API で開き、3 秒受信する
   - `takomic-camera winrt-enum`：カメラアプリが最初に行う「探す」処理（装置の一覧、センサーグループ、ビデオプロファイル）を再現する
   - Windows のカメラアプリで映らないときは、設定 → プライバシーとセキュリティ の「カメラ」と「マイク」で、カメラアプリがオンになっているかを見る（1.3）
5. 後片付け：`takomic-camera stop`（オフ）→ `uninstall-camera.cmd`（登録を消す）
6. うまくいかないとき：`C:\ProgramData\TakomicCamera\camera.log` に、DLL を読み込んだプロセスごとの記録が残る。Frame Server が「停止処理中」で固まったら `restart-camera-services.cmd`（管理者権限）

参考：
- Microsoft、`MFCreateVirtualCamera` の説明（要件：Windows ビルド 22000）https://learn.microsoft.com/en-us/windows/win32/api/mfvirtualcamera/nf-mfvirtualcamera-mfcreatevirtualcamera
- smourier/VCamSample（MIT ライセンス、手本にした C++ の公開サンプル）https://github.com/smourier/VCamSample
- Apple 開発者フォーラム：iPhone でのマルチタスク中のカメラ利用の報告 https://developer.apple.com/forums/thread/855269 、https://developer.apple.com/forums/thread/725930
- OBS フォーラム：OBS の仮想カメラが Windows のカメラアプリに出ない件 https://obsproject.com/forum/threads/obs-virtual-camera-doesnt-show-as-a-connected-camera-in-win11-settings.175246/

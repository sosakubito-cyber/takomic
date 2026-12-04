# Takomic for Mac（Mac 版ホスト）

## 要約

Mac 版は、Windows 版と同じ通信仕様（`docs/protocol.md` v1）で iPhone とつながるメニューバー常駐アプリと、
「Takomic Microphone」という仮想マイクの2つでできています。iPhone のアプリは変えていません。
iPhone の声は Mac のアプリが受け取り、仮想マイクに流します。録音するアプリ（QuickTime、Zoom など）で
「Takomic Microphone」を選ぶと、その声が入ります。逆向きに、Mac で鳴っている音を iPhone で聞くこともできます
（「PC の音を聞く」）。

Mac mini・Mac Studio・Mac Pro のようにマイクのない Mac が主な対象です。iPhone を Mac のマイクにすること自体は
Apple の連係機能（Continuity）でもできるので、Mac 版の強みは「PC の音を聞く」と、将来の Android 対応です。

コードは `mac/` にあります。

## 1. 仕組み

### 1.1 メニューバーのアプリ（`mac/App/`、Swift と SwiftUI）

| ファイル | 役割 | Windows 版で対応するもの |
|---|---|---|
| `StreamServer.swift` | 待ち受け（TLS 1.3 の WebSocket、ポート 53800）。`/v1/info`、`/v1/pair`、`/v1/stream`（`listen` を含む）、`/v1/invite` | `StreamServer.cs` |
| `WebSocket.swift` | HTTP の要求を読み、WebSocket（RFC 6455）に切り替える部分 | Kestrel |
| `PairingStore.swift` | 登録したスマホと使い捨ての合言葉。合言葉は5分・1回限りで、同時に8個まで持てる。スマホの秘密は SHA-256 だけを保存 | `PairingStore.cs` |
| `HostIdentity.swift` | 自己署名の証明書（ECDSA P-256、10年）。秘密鍵はログインキーチェーンに入れる。指紋（証明書の SHA-256）を QR コードに入れる | `HostIdentity.cs`（DPAPI） |
| `AudioFeed.swift` | スマホの声（48 kHz・16 ビット・モノラル）をためて、仮想マイクへ流す。250 ms より遅れたら詰める | `AudioSink.cs` |
| `SystemAudioTap.swift` | 「PC の音を聞く」。Mac で鳴っている音を取り込み、48 kHz・ステレオ・20 ms（3840 バイト）ずつ送る | `LoopbackSource.cs` |
| `Windows.swift` | QR コードの窓、つないだスマホの一覧（解除ボタンつき） | `PairForm.cs`、`DevicesForm.cs` |
| `TakomicApp.swift` | メニューバーの項目、ログイン時の起動 | `TrayApp.cs`、`Autostart.cs` |

- 発見：Bonjour でサービス `_takomic._tcp`（TXT は `id=<hostId>`、`v=1`）を公開する。名前は「Takomic ＜Mac の名前＞」
- 相手の確かめ方は Windows 版と同じで、スマホは QR コードで受け取った指紋とだけ照合する
- データの置き場：`~/Library/Application Support/Takomic/`（`state.json`＝登録したスマホ、`host.cer`＝証明書）。
  秘密鍵はログインキーチェーンの「Takomic host key」。ログは `~/Library/Logs/Takomic/host.log`
- 同じ利用者で2つ目の Takomic を開くと、先に動いている方に任せて終わる
- `/Applications` から初めて起動したときに、ログイン時の起動を自動で登録する（メニューで切り替えられる）

### 1.2 仮想マイク（`mac/Driver/TakomicAudio.c`）

Core Audio の AudioServerPlugIn（HAL プラグイン）です。Apple の NullAudio サンプルの構成（オブジェクトの番号、
プロパティの表、ホストの時計から作る時刻）にならって、公開されている API だけで一から書きました。
BlackHole（GPL）のコードは使っていません。

このプラグインは装置を2つ出します。

| 装置 | 見え方 | 向き | 使う人 |
|---|---|---|---|
| Takomic Microphone | 見える | 入力だけ | 録音するアプリ |
| Takomic Feed | 隠れている（`kAudioDevicePropertyIsHidden`） | 出力だけ | Takomic のアプリ |

2つの装置は同じ時計と同じリング・バッファ（約1.4秒）を共有します。Takomic のアプリが Feed に時刻 T の音を書くと、
録音するアプリは Microphone から時刻 T の音を読みます。読んだ所は消すので、iPhone からの音が止まると無音になり、
古い音が繰り返されることはありません。形式は 48 kHz・32 ビット浮動小数点・モノラルだけです。

Feed を隠したのは、利用者が出力先の一覧で選び間違えないようにするためです（Windows の VB-CABLE では
「CABLE Input」が出力の一覧に出るので、こだまの対策が要った）。

`/Library/Audio/Plug-Ins/HAL/TakomicAudio.driver` に入れ、Core Audio（coreaudiod）を再起動すると現れます。
ここに書き込むには管理者の許可が1回要ります。

### 1.3 「PC の音を聞く」

macOS 14.2 からある Core Audio の process tap（アプリが鳴らしている音を横から取り出す仕組み）を使います。
Mac 全体の音から Takomic 自身の音を除いて取り込み、既定の出力装置の時計に合わせた非公開の集約装置
（aggregate device）経由で受け取ります。初めて使うとき、macOS が「システムオーディオの録音」の許可を求めます。

- 無音のあいだは送りません（Windows 版も、無音のあいだは WASAPI がデータを出さないので送らない）
- 既定の出力装置が変わると取り込み直し、スマホに `listening` を送り直す
- macOS 13 では取り込めないので `listen_error`（`capture_failed`）を返す

Windows 版の `default_is_cable`（既定の出力が仮想ケーブルのときに断る）は、Mac 版では起きません。
Feed は隠れていて既定の出力にできないためです。

## 2. 入れ方と消し方

### 2.1 入れ方

1. `Takomic-<版>.pkg` を開き、案内に従う。途中で Mac のパスワード（または Touch ID）を1回求められる。
   仮想マイクを `/Library` に入れるためで、このとき Mac の音が1秒ほど止まる
2. 入れ終わると Takomic が起動し、メニューバーにマイクの印が出る
3. メニューの「スマホをつなぐ…」で QR コードを出し、iPhone の Takomic で読み取る
4. 録音するアプリで入力に「Takomic Microphone」を選ぶ
5. 初回だけ macOS が確認を出すことがある：ローカルネットワーク（iPhone からつなぐため）、
   受信の許可（ファイアウォールが有効なとき）、システムオーディオの録音（「PC の音を聞く」を使うとき）

### 2.2 消し方

ターミナルで次を実行します（パスワードを1回求められます）。

```
zsh mac/uninstall.sh          # アプリと仮想マイクを消す
zsh mac/uninstall.sh --all    # さらに、登録したスマホ・証明書と鍵・ログも消す
```

手で消す場合は、`/Applications/Takomic.app` と `/Library/Audio/Plug-Ins/HAL/TakomicAudio.driver` を消し、
`sudo killall coreaudiod` を実行します。

## 3. 作り方（開発者向け）

ビルドは Mac で行います。Xcode のプロジェクトは使わず、`swiftc` と `clang` を直接呼びます。

```
mac/build.sh --test                # 開発版（アドホック署名）。仮想マイクの単体試験も走る
mac/remote.sh setup                # Mac 版のビルド係（LaunchAgent）を入れる。1回だけ
mac/remote.sh dev                  # Apple Development で署名した開発版
mac/remote.sh release              # Developer ID で署名した配布版（hardened runtime、タイムスタンプ）
mac/remote.sh package              # 署名・公証・ステープルした .pkg
UNSIGNED=1 mac/package.sh          # 署名なしの試験用 .pkg（この Mac での試験だけに使う）
```

- ビルド係は iOS 用（`ios/remote.sh`）とは別のもの（`jp.shibehasu.takomic.macbuild`）で、
  `~/Projects/takomic-mac` からビルドする。ログイン中の画面側で動くので、SSH からでもパスワードなしで署名できる。
  受け付ける仕事は `dev`・`release`・`package` の3つだけ
- 開発版も Apple Development で署名する。アドホック署名だと、ビルドのたびに署名が変わり、
  キーチェーンの鍵を使うたびに macOS が許可を求めるため
- アイコンは iOS のアイコンから `mac/make_icon.sh` で作る（`mac/Resources/AppIcon.icns`）
- 公証には notarytool のキーチェーン・プロファイル `takomic-notary` を使う（`NOTARY_PROFILE` で変えられる）。
  このプロファイルは、チームの App Store Connect API キー（Bitwarden の `bundle/app-store-connect/fushigi-touch-ci`。
  2026-12-05 にユーザーが流用を承認）から `remote.sh notary-store` で作った。キーは secrets-toolkit の
  プロファイル `takomic`（`~/.config/secrets/takomic.map`、git 管理外）経由でだけ読み、値は表示しない
- Developer ID の証明書は API では作れない（Developer ID Application は「アカウント所有者のみ」で 403、
  Developer ID Installer は API の種類にない。2026-12-05 に `mac/devid_certs.py` で確認）。
  アカウント所有者が Xcode の「Settings → Accounts → Manage Certificates → ＋」で作る
- `.pkg` は、アプリを必ず `/Applications` に入れるように「再配置しない」設定にしてある
  （しないと、同じ Bundle ID のビルド用フォルダに上書きされることがある）
- デバッグ版だけ、試験用にペアリングの URL を `~/Library/Logs/Takomic/pair-uri.debug.txt` に書く

### 3.1 試験

```
mac/build/driver_test mac/build/TakomicAudio.driver      # 仮想マイクの単体試験（管理者権限不要）
python tests/fake_phone.py pair "$(cat ~/Library/Logs/Takomic/pair-uri.debug.txt)"
python tests/fake_phone.py stream | badfp | badsecret | invite | takeover | idle | flow | listen
```

`tests/fake_phone.py` は Python 3.10 以降が要る（Mac 標準の 3.9 では動かない）。

## 4. 確認したことと、まだ確認していないこと

### 確認済み（2026-12-04、MacBook Air・macOS 26.7.3）

- 仮想マイクの単体試験 40 項目：装置の名前・向き・隠し方、形式、2つの装置の時刻が一致すること、
  Feed に書いた音が Microphone からそのまま読めること、読んだ後と書かれていない所は無音になること
- `tests/fake_phone.py` を Mac の上で実行し、pair・stream・badfp・badsecret・invite・takeover・idle・flow・listen が
  すべて期待どおり（badfp は「PIN MISMATCH」で失敗するのが正しい）
- iPhone と同じ通信部品（URLSessionWebSocketTask と、指紋の照合）で、接続・`ready`・音声の送信・`pong` が通る
- 「PC の音を聞く」：Mac の効果音が 3840 バイトのフレームで届く（6秒で211フレーム、最大 RMS 0.0996）
- Bonjour に「Takomic ＜Mac の名前＞」で登録される
- 再起動しても証明書の指紋が変わらない（キーチェーンの鍵を読み直せる）

### 確認済み（2026-12-05、配布版 0.1.1〜0.1.4、ユーザーの MacBook Air）

- Developer ID で署名し、公証とステープルを済ませた `.pkg` を作れる（Apple の判定 Accepted、
  `spctl` は「Notarized Developer ID」）。Developer ID の証明書は、アカウント所有者が developer.apple.com で発行した
- その `.pkg` を管理者の許可1回で入れると、アプリが `/Applications` から起動し、
  「Takomic Microphone」が装置の一覧に出る（Feed は出ない）。仮想マイクは coreaudiod の補助プロセス
  「Core Audio Driver (TakomicAudio.driver)」の中で初期化される
- **実機の iPhone が Mac の QR コードを読み取ってつながった**（01:35、ログ「paired: iPhone」）
- **iPhone の声が録音するアプリに入った**：システム設定の入力レベルが動き、Claude デスクトップアプリに声が入った
  （ユーザーが確認）。仮想マイクの記録では、読み出した 96,256 フレーム／2秒がすべて iPhone の音だった
- ログイン中の窓・メニューは落ちない（0.1.1 と 0.1.2 の初版は状態の窓を開くと落ちた。下を参照）

### 起きたことと直したこと

- 0.1.0：coreaudiod がプラグインを読み込んだのに装置を出さなかった。Microphone の「出力側の遅延」と
  Feed の「入力側の遅延」を聞かれて「知らない」（'who?'）と返したため、coreaudiod が2つの装置を捨てていた。
  0.1.1 で NullAudio と同じく両方の向きに答えるようにした（`mac/Driver/driver_probe.c` で、動いている
  BlackHole の答え方と比べて確かめた）
- 0.1.0：メニューバーだけの常駐で「開かない」ように見えた。0.1.1 で、開く（開き直す）と窓が出るようにした
- 0.1.1・0.1.2 初版：状態の窓を開いて約9秒で AppKit の例外で落ちた（ウィンドウの制約の更新が止まらない）。
  NSHostingController をやめ、NSHostingView（`sizingOptions = [.intrinsicContentSize]`）で直した
- 声が「入らない」：アプリ側で「Takomic Microphone」を選んでいなかった（または Claude アプリが古い装置一覧の
  ままだった）。0.1.3 で、窓とメニューに「使うアプリでマイクを Takomic Microphone に」と書き、
  「Mac の入力にする」切り替えと、声が届いているのにどのアプリも使っていないときの注意
  （`kAudioDevicePropertyDeviceIsRunningSomewhere`、マイクの許可は不要）を足した
- メニューバーの印が見つからない：ユーザーの Mac はメニューバーのアイコンが約18個あり、ノッチの裏に4個隠れていた
  （ウィンドウの位置を `CGWindowListCopyWindowInfo` で測った。macOS 26 では他社アプリの印は Control Center が持つ）。
  0.1.3 で、窓に印の実物と「見つからないときはノッチの裏」と書き、「Dock にも表示」を足した。
  0.1.4 で、メニューバーの印を SwiftUI の MenuBarExtra から AppKit の NSStatusItem（autosaveName
  `TakomicStatusItem`）に替え、初回だけ `NSStatusItem Preferred Position TakomicStatusItem` = 275（画面の右端からの
  距離。macOS が自分の項目に保存するのと同じ種類の値）を書く。利用者が ⌘ でドラッグして動かすと、その位置が優先される。
  起動後に印の位置をノッチ（`NSScreen.auxiliaryTopLeftArea`／`auxiliaryTopRightArea` のあいだ）と画面の範囲と比べ、
  隠れていたら Dock にも表示して窓で一度だけ知らせる。ユーザーの Mac では x=1058〜1096（ノッチは 646〜825）に出た
- メニューバーの印はユーザーの指定で、たこ焼きだけ。受信中だけ湯気が立ちのぼって揺れる（8コマ、1秒に4コマ）
- 見た目はユーザーの希望で macOS 標準（メニューの項目と、システム設定と同じ Form）。表示言語は macOS に従う
  （この Mac は英語が第一なので英語。アプリごとの言語で日本語にもできる）

### 未確認【要確認】

- 実機の iPhone で Mac の音が聞こえること（「PC の音を聞く」。偽のスマホの試験では届いている）
- iPhone の声が大きいと最大振幅 1.0 に達する（クリップ）。iPhone 側の音量で、Windows 版も同じ
- macOS 13 と 14.0〜14.1 での動作（「PC の音を聞く」は 14.2 以降だけ）、Intel Mac での動作
- ファイアウォールを有効にした Mac での受信の許可

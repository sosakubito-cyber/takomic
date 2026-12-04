# Android 版の試験記録（2026-12-05、エミュレーター）

実機の Android スマホとマイクが無いため、Android エミュレーターと、同じ PC で別プロファイルで動かした試験用の PC 側（Windows 版の Debug ビルド）で確かめた。
本物の Takomic（ポート 53800）には触れていない。

- エミュレーター：AVD `takomic-api36`（Android 16 / API 36、Google APIs、x86_64、WHPX）。`-no-window -no-audio` で画面も音も出さずに起動
- アプリ：Debug ビルド `io.github.sosakubito_cyber.takomic.debug`（試験音あり）と、署名済み Release ビルド `io.github.sosakubito_cyber.takomic`
- 試験用 PC 側：`TAKOMIC_PROFILE=android-a`（ポート 53801）、`android-b`（53802）、`android-c`（58746。Release の確認用）。mDNS は出さない
- 音：Debug ビルドの「試験音」（440 Hz、約 −46 dBFS）をマイクの代わりに送った
- 公開リポジトリのため、記録と画面写真では **PC の名前を `MY-PC`、IP アドレスを `<PC-LAN-IP>` / `<PC-Tailscale-IP>` に置き換えた**。招待の QR はモザイクにした（PC の名前とアドレスが入っているため）。合言葉（token）は伏せた（どれも使用済み・期限切れ）

## 結果の一覧

| # | 確かめたこと | 結果 |
|---|---|---|
| 1 | リンク（`takomic://pair?...`）で PC A と組める | 合格 |
| 2 | 試験音が PC に届く。往復時間が出る | 合格（往復 1〜3 ms、PC 側の待ち 10〜30 ms） |
| 3 | 画面を消し、Doze を強制しても 2 分以上送り続ける | 合格（2 分 40 秒＋10 秒の計測） |
| 4 | PC 側を再起動すると自分でつなぎ直す | 合格（PC が待ち受けを再開してから約 1 秒） |
| 5 | 指紋（fp）を 1 文字変えた QR は拒否する | 合格 |
| 6 | PC を 2 台覚え、マイクをオンのまま切り替えられる | 合格（切り替えごとに約 0.5 秒で再開） |
| 7 | 招待の QR で別のスマホ（fake_phone）が組める。2 回目は拒否 | 合格 |
| 8 | 「PC の音を聞く」 | 合格（PC 側が「聞いている」と記録、画面は「再生中」） |
| 9 | 日本語・英語の画面 | 合格（崩れ 3 か所を直した。下記） |
| R | 署名済み Release（R8 で縮小）でも組めて送れる。たこ焼きの長押しでオン／オフ | 合格 |
| 26 | Android 8.0（API 26）で、Conscrypt による TLS 1.3 で組めて送れる | 合格 |

## 1. リンクで組む

ADB で `am start -a android.intent.action.VIEW -d 'takomic://pair?...'`。エミュレーターからは QR に入っている PC の LAN アドレスにそのまま届いた（`10.0.2.2` への置き換えは不要。両方つながることを `nc -z` で確認）。

```
logcat:
I Takomic : pairing with MY-PC (2 address(es), port 53801)
I Takomic : paired with MY-PC via <PC-LAN-IP>
I Takomic : connecting to MY-PC at <PC-LAN-IP>:53801
I Takomic : service created
I Takomic : foreground service type=microphone
I Takomic : mic start: source=7 effects=[]
I Takomic : ready: the PC accepted the stream
host.log (android-a):
01:44:13 INFO paired: sdk_gphone64_x86_64 (::ffff:<PC-LAN-IP>)
01:44:13 INFO streaming from sdk_gphone64_x86_64 (::ffff:<PC-LAN-IP>)
01:44:16 INFO audio from sdk_gphone64_x86_64 arriving
```

その前に、期限切れの合言葉で試した1回は PC が `01:43:10 WARN pairing rejected` と断った（正しい動き）。

## 2. 試験音が届く

`--es takomic_action tone_on` で試験音に切り替え。`logcat: test tone start (440 Hz, about -46 dBFS)`。PC 側は `audio from ... arriving` で、`no audio from ... (connection alive)` は一度も出ていない。画面の PC の欄に「往復 1〜3 ms」「PC 側の待ち 10〜30 ms」が出る（[paired-ja.png](images/android/paired-ja.png)）。

## 3. 画面オフ＋Doze で送り続ける

```
01:45:45 開始。input keyevent KEYCODE_SLEEP → mWakefulness=Asleep
dumpsys deviceidle force-idle → "Now forced in to deep idle mode" / get deep → IDLE
dumpsys activity services:
  isForeground=true foregroundId=1 types=0x00000080   (0x80 = FOREGROUND_SERVICE_TYPE_MICROPHONE)
01:48:25 まだ IDLE・Asleep。この間 logcat に "connection lost" なし、host.log に "no audio" も "stream ended" もなし
01:48:3x 続けて 10 秒間の送信量を測定：1033 KiB（約 103 KiB/s ＝ 48 kHz・16 bit・モノラルの音声とほぼ同じ）
```

Doze を強制したまま 2 分 40 秒以上、音声が流れ続けた。最後に `deviceidle unforce` で戻した。

## 4. PC 側の再起動からの復帰

PC 側（android-a）をその PID だけ止め、3 秒後に同じプロファイルで起動し直した。

```
PC 01:48:56.9 止める / 01:48:59.9 起動 / 01:49:00 listening on port 53801
logcat（エミュレーターの時計は PC より約 0.7 秒遅い）:
01:48:56.193 connection lost (ready=true): SocketException Connection reset
01:48:56.700 connecting to MY-PC at <PC-LAN-IP>:53801
01:48:58.712 connection lost (ready=false): ConnectException Failed to connect
01:48:58.712 connecting to MY-PC at <PC-Tailscale-IP>:53801
01:49:00.304 ready: the PC accepted the stream
host.log: 01:49:01 streaming from ... / 01:49:03 audio from ... arriving
```

止めてから約 4 秒（うち 3 秒は PC 側が止まっていた時間）、PC が待ち受けを再開してから約 1 秒でつながり直した。QR に入っていた 2 つ目のアドレス（Tailscale）で入っている。

## 5. 偽の指紋を拒否

新しい QR の `fp=` の 11 文字目を `4`→`A` に変えて渡した。

```
logcat:
/v1/pair at <PC-LAN-IP> failed: SSLHandshakeException certificate fingerprint does not match the paired PC
/v1/pair at <PC-Tailscale-IP> failed: SSLHandshakeException certificate fingerprint does not match the paired PC
pairing failed (pin mismatch: true)
```

PC 側には `paired` が出ていない（TLS の段階で切れるので合言葉も送っていない）。画面は「PC の鍵が QR コードと一致しませんでした…」（[pin-mismatch-ja.png](images/android/pin-mismatch-ja.png)。英語では "The PC's key didn't match"）。
気づいたこと：組む操作を始めるとマイクはいったんオフになり（`Streamer.pair()` の作り）、失敗してもオフのまま。今つながっている PC への送信も止まる。設計どおりの動きなので変えていない。

## 6. PC の切り替え

PC B（android-b）とも組み、`list` → `switch:<hostId>` で A へ、また B へ。

```
known PC f4a6422c-… MY-PC [...] active=false   (A)
known PC f8b19fe5-… MY-PC [...] active=true    (B)
01:50:15.978 switched to MY-PC → 01:50:16.493 ready   (A。host A 01:50:17 streaming from)
01:50:24.023 switched to MY-PC → 01:50:24.541 ready   (B。host B 01:50:25 streaming from、host A 01:50:24 stream ended)
dumpsys: isForeground=true types=0x00000080（マイクはオンのまま）
```

## 7. 招待の QR

`invite` で招待の画面（[invite-ja.png](images/android/invite-ja.png)、QR はモザイク）。logcat に `invite uri: takomic://pair?v=1&id=f8b19fe5-…&p=53802&fp=…&t=<token>`、PC B に `01:50:42 invite issued to sdk_gphone64_x86_64`。
その URI で偽のスマホ（`tests/fake_phone.py` の写し）が組めた：

```
1回目: pair reply: {'type': 'paired', 'hostId': 'f8b19fe5-…', 'hostName': 'MY-PC', 'secret': '<secret>'}
       host B: 01:50:49 paired: fake-phone
2回目: pair reply: {'type': 'error', 'code': 'bad_token'}
       host B: 01:50:49 pairing rejected
```

## 8. 「PC の音を聞く」

`listen_on` → PC B `speaker: capturing Realtek Digital Output … / speaker: sdk_gphone64_x86_64 is listening`。画面は「PC の音をこのスマホで再生中」（[listen-ja.png](images/android/listen-ja.png)）。`listen_off` → `speaker: … stopped listening`。エミュレーターは `-no-audio` なので音は鳴らしていない。
気づいたこと：オンにすると音声の流れを作り直すため、PC 側の待ち（バッファ）が 10〜30 ms から約 200 ms に増え、オフに戻しても約 210 ms のままだった。PC 側は 250 ms を超えたときだけ詰めるため。実機でも起きるかは未確認。PC 側（windows/）の改善候補として記録する（この作業では変えていない）。

## 9. 画面（日本語・英語）

| | 日本語 | 英語 |
|---|---|---|
| 最初の画面 | ![](images/android/welcome-ja.png) | ![](images/android/welcome-en.png) |
| つないだ後 | ![](images/android/paired-ja.png)（Debug、試験音の行あり） | ![](images/android/paired-en.png)（Release） |

見つけて直した崩れ：
1. 画面上端の時計・電池などのアイコンが、明るいテーマの端末で暗い色になり、藍の背景で読めなかった → 常に明るいアイコンにした
2. 英語で、PC の欄の "Encrypted, direct connection" が "PC buffer" と重なっていた → 長いときは「…」で切り、間を空けた
3. 設定の最後の行（Debug の試験音）が画面の下で切れていた → 題名を 1 行にし、文言を短くした
4. 画面の低い機種（Android 8 のエミュレーター、1080×1920、ナビゲーションボタンあり）で、つないだ後の画面の設定欄の最後の行（「PC の音を聞く」）が潰れていた → たこ焼きの大きさを固定の比率でなく「余った高さ」で決めるようにした（[paired-en-api26.png](images/android/paired-en-api26.png)）
（あわせて、日本語の手順 3 で「など」の「ど」だけが次の行に落ちていたのを直した）

上の「つないだ後」の 2 枚は、直し終えた最終ビルドで撮り直したもの。

## R. 署名済み Release ビルド

R8（縮小・難読化）で OkHttp・Conscrypt・JSON が壊れていないかを、新しい PC 側（android-c）で確かめた。

```
logcat:
paired with MY-PC via <PC-LAN-IP>
foreground service type=microphone
mic start: source=7 effects=[]
ready: the PC accepted the stream
host.log (android-c): paired / streaming from / audio from ... arriving
```

たこ焼きの長押し（`input swipe 540 650 540 650 1000`）で `service destroyed`（PC 側 `stream ended`）、もう一度で `ready`（PC 側 `streaming from`）。

## 26. Android 8.0（API 26）で TLS 1.3

Android 8／9 は TLS 1.3 を持っていないため、アプリは Conscrypt を同梱して使う（`TakomicApp`）。PC 側は TLS 1.3 しか受け付けないので、つながれば TLS 1.3 で話せている。
AVD `takomic-api26`（Android 8.0、Google APIs、x86_64、1080×1920）に署名済み Release を入れ、新しい PC 側（android-d）と組んだ。

```
logcat:
02:04:36.064 pairing with MY-PC (2 address(es), port 58726)
02:04:36.939 paired with MY-PC via <PC-LAN-IP>
02:04:36.960 foreground service type=microphone
02:04:36.972 mic start: source=7 effects=[]
02:04:44.007 ready: the PC accepted the stream
host.log (android-d):
02:04:43 INFO paired: Android SDK built for x86_64 (::ffff:<PC-LAN-IP>)
02:04:44 INFO streaming from Android SDK built for x86_64 (::ffff:<PC-LAN-IP>)
02:04:46 INFO audio from Android SDK built for x86_64 arriving
dumpsys: isForeground=true（Android 8 にはサービスの種類の表示が無い）
```

「Conscrypt unavailable」の警告は出ていない。往復 2〜52 ms、PC 側の待ち 30 ms（[paired-en-api26.png](images/android/paired-en-api26.png)）。この画面の低い機種で設定欄が潰れる崩れを見つけ、直した（上の 9 の 4）。直した後のビルドでも、起動してすぐ `ready` になった。

## 試験の道具について

- 試験用 PC 側は、この PC の非対話セッションで隠して動かしたため、「スマホをつなぐ」窓は画面に出ない。新しい QR が欲しいときは、窓（題名「Takomic — スマホをつなぐ」）を WM_CLOSE で閉じてから同じプロファイルの exe をもう一度起動した。いったんスマホと組んで窓が閉じた後は、もう一度起動しても新しい QR が出なかった（隠して動かしたことによる試験環境だけの癖とみられる。普通のデスクトップでは未確認）。そのため Release の確認は新しいプロファイル android-c で行った
- 起動時の「インストールしますか」の確認は非対話セッションでは出せず落ちるので、`--portable` を付けて起動した

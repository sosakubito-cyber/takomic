# iphone-mic

**要約**：iPhone の Safari でページを開いて話すと、その音が Windows の「マイク」として使えるようになる小さなツールです。
iPhone にはアプリを入れません。通信は Tailscale（自分の端末どうしだけをつなぐ VPN）の中で暗号化され、外部には公開しません。
Windows 側では VB-CABLE（無料の仮想オーディオケーブル）を経由させるので、`Win + H` の音声入力・Zoom・録音ソフトなど、
**どのアプリからも普通のマイクとして見えます**。iPhone 13 でも 17 でも、Safari が動けば同じように使えます。

```
iPhone Safari ──(Tailscale の HTTPS / WebSocket, 16bit PCM)──▶ server.py ──▶ VB-CABLE「CABLE Input」
                                                                   Windows のアプリは「CABLE Output」をマイクとして録音する
```

## 必要なもの

- Windows 側：Python 3.10 以上、Tailscale（HTTPS 証明書を有効にした tailnet）、VB-CABLE
- iPhone 側：Tailscale アプリ（同じアカウントでログイン済み）と Safari

## 初回の準備（1回だけ）

1. VB-CABLE を公式サイト <https://vb-audio.com/Cable/> から入れる
   （zip を展開し、`VBCABLE_Setup_x64.exe` を右クリック →「管理者として実行」→ Install Driver → 再起動）
2. Windows の「設定 → システム → サウンド → 入力」で **CABLE Output** を既定のマイクにする
3. 念のため「設定 → システム → サウンド → 出力」が **CABLE Input になっていない**ことを確認する
   （ここが CABLE Input になると PC の音がマイクに混ざり、スピーカーからも聞こえなくなります。
   VB-CABLE Pack46 は、インストール直後に既定の出力を CABLE Input に切り替えることがあります）

## 使い方

エクスプローラーで `start.cmd` をダブルクリックするか、PowerShell で次を実行します。

```powershell
& "$HOME\Projects\iphone-mic\start.cmd"
```

（`start.ps1` もありますが、PowerShell のスクリプト実行が無効になっている環境では動きません。`start.cmd` はその制限を受けません。）

1. 表示された `https://<この PC の名前>.<tailnet>.ts.net:14443/` を iPhone の Safari で開く
   （共有ボタン →「ホーム画面に追加」しておくと次から1タップで開けます）
2. 「開始」を押し、マイクの使用を許可する
3. Windows で `Win + H` を押して話す

止めるときは PowerShell で `Ctrl + C`、またはウィンドウを閉じます。Tailscale の公開設定（`tailscale serve`）は
このツールが動いている間だけ有効で、終了すると自動で消えます（強制終了でも消えるようにしてあります）。

## iPhone アプリ（裏でも動く版・おすすめ）

`ios/` に iPhone 用のアプリ「iPhone Mic」があります。Safari のページと違い、**ホームに戻っても画面を消しても**
音を送り続けます。ボイスメモや電話などで一時的にマイクを取られても、終わると自動で再開します
（再開できなかったときは通知が出るので、タップすれば戻ります）。音楽や動画の再生ではマイクは止まりません。

- 起動すると自動で開始します（設定で切り替え可）。接続先の URL はアプリの画面で変えられます
- 入れ方（Mac で。iPhone はあらかじめ Mac とペアリングしておく）：

  ```sh
  xcrun devicectl list devices            # iPhone の Identifier を確認
  ~/Projects/iphone-mic/ios/build_install.sh <Identifier>
  ```

  SSH 経由で実行すると、署名のために Mac のログインパスワードを1回聞かれます（保存されません）。
  開発者署名で入れているため、しばらくすると期限が切れます。その時はもう一度このコマンドで入れ直します【要確認：期限の長さ】

## Windows の起動時に自動で立ち上げる

`autostart.cmd` をダブルクリックすると、スタートアップに「iPhone Mic」が登録され、ウィンドウを出さずに裏で動きます
（管理者権限は不要）。以後は PC を起動するだけで、iPhone からページを開けばつながります。

- 起動直後に Tailscale や VB-CABLE の準備ができていなくても、5秒ごとに確認して、準備ができ次第つながります
- スリープ復帰などで音声出力や `tailscale serve` が止まった場合も、自動で開き直します
- 記録は `%LOCALAPPDATA%\iphone-mic\server.log` に残ります
- やめるときは `autostart.cmd remove`（登録を消し、裏で動いているサーバーも止めます）
- すでに1つ動いているときに2つ目を起動すると、2つ目は何もせずに終了します

## 安全のための仕組み

- サーバーはこの PC の内側（127.0.0.1）でだけ待ち受け、外からは Tailscale 経由でしか届きません
- Tailscale 経由の接続は、**この PC と同じ Tailscale アカウントでログインした端末だけ**を受け付けます
  （共有された他人の端末などからは 403 で拒否し、記録に残します）
- インターネットには公開しません（`tailscale funnel` は使いません）

## 知っておくこと

- **iPhone の画面を開いたままにする必要があります。** Safari のページは、画面を消したりアプリを切り替えたりすると
  マイクが止まる iOS の仕様です。ページは画面が自動で消えないようにしています。戻ると自動で再接続します
- 遅れは自宅 Wi-Fi で 0.1 秒前後の想定です（PC 側の待ち合わせは 60〜250 ms）。音声入力には十分ですが、
  通話で口の動きと合わせる用途には向きません
- 接続できるのは同時に1台だけです
- 外出先でも Tailscale がつながっていれば使えますが、中継経由になると遅れが増えます

## オプション

| オプション | 意味 |
|---|---|
| `--speaker` | VB-CABLE の代わりにスピーカーへ出す（動作確認用） |
| `--device "名前の一部"` | 出力先の機器を指定する（既定は `CABLE Input`） |
| `--https-port 14443` | Tailscale 側の HTTPS ポート |
| `--port 18765` | ローカルの HTTP ポート（127.0.0.1 のみで待ち受け） |
| `--list-devices` | オーディオ機器の一覧を表示する |
| `--no-tailscale` | `tailscale serve` を起動しない |

## 動作確認

```powershell
.\.venv\Scripts\python.exe -m pip install websockets
.\.venv\Scripts\python.exe legacy\fake_iphone.py wss://<この PC>.<tailnet>.ts.net:14443/ws 5
```

iPhone の代わりに 440 Hz の小さな音を送り、PC 側のバッファと音切れの回数（`underruns`）を表示します。

VB-CABLE まで通っているかは、サーバーを起動した状態で次を実行すると確かめられます（`CABLE Output` から録音し、440 Hz が聞こえれば PASS）。

```powershell
.\.venv\Scripts\python.exe tests\loopback_check.py wss://<この PC>.<tailnet>.ts.net:14443/ws
```

<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Takomic のアイコン：紺の波模様にたこ焼き">
</p>

<h1 align="center">Takomic（タコマイク）</h1>

<p align="center">
  <b>iPhone を、Windows PC のマイクに。</b><br>
  iPhone に向かって話すと、Windows のどのアプリからも普通のマイクとして使えます。
</p>

<p align="center">
  <a href="https://apps.apple.com/jp/app/id6837982623"><img alt="iPhone：App Store" src="https://img.shields.io/badge/iPhone-App%20Store-0D96F6?logo=apple&logoColor=white"></a>
  <a href="https://github.com/sosakubito-cyber/takomic/releases/latest/download/Takomic.exe"><img alt="Windows：ダウンロード" src="https://img.shields.io/badge/Windows%2010%2F11-%E3%83%80%E3%82%A6%E3%83%B3%E3%83%AD%E3%83%BC%E3%83%89-2F5DB3?logo=windows&logoColor=white"></a>
  <a href="LICENSE"><img alt="ライセンス：Apache 2.0" src="https://img.shields.io/badge/License-Apache%202.0-D9A441"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <b>日本語</b>
</p>

<p align="center">
  <img src="docs/images/ja_welcome.png" width="260" alt="最初の画面：QR コードを読んで PC とつなぐ">
  &nbsp;&nbsp;
  <img src="docs/images/ja_sending.png" width="260" alt="送信中：iPhone が PC のマイクになっている">
</p>

マイクの付いていないデスクトップ PC は少なくありません。Takomic を使うと、手元の iPhone がその代わりになります。Windows の音声入力（`Win + H`）、Zoom、Teams、Discord、録音ソフト、ゲームなど、どのアプリからも普通のマイクとして見えます。ケーブルもアカウントも要りません。

## できること

- **最初に QR コードを1回読むだけ。** 会員登録もクラウドも VPN も不要です。音声は家のネットワークの中だけを通ります
- **安全に。** TLS 1.3 で暗号化します。QR コードで受け取った PC の鍵の指紋を毎回照合し、登録したスマホ以外からの音は受け付けません
- **裏でも動き続ける。** 画面を消しても、ほかのアプリに切り替えても送り続けます。電話などでマイクが中断しても自動で戻り、PC 側も Windows にサインインすると自動で起動します
- **PC の音を iPhone で聞ける。** PC で鳴っている音を iPhone、または iPhone につないだ Bluetooth イヤホンで聞けます（オン／オフ可）
- **ノイズ抑制。** iOS の音声処理で周りの雑音を抑えます。PC の音がマイクに回り込むのも防ぎます
- **遊べるたこ焼き。** スイッチは 3D のたこ焼きです。指でなぞると好きな向きに転がり、弾くとくるくる回り、タップすると跳ねます。マイクのオン／オフは長押しなので、遊んでいても通話が切れません
- **オープンソース**（Apache License 2.0）

<p align="center">
  <img src="docs/images/takoyaki.gif" width="220" alt="転がる 3D のたこ焼き">
</p>

## 使い方

1. **Windows（10/11、x64）で：** [`Takomic.exe`](https://github.com/sosakubito-cyber/takomic/releases/latest/download/Takomic.exe) をダウンロードして実行します。自分のユーザーだけに入り（管理者権限は不要）、Windows の起動時に自動で立ち上がり、QR コードを表示します
   - 無料の仮想オーディオ機器 [VB-CABLE](https://vb-cable.com/) を使います。入っていなければ、同意のうえで Takomic が入れます（Windows の確認が出ます）
   - Windows ファイアウォールの確認が出たら、許可してください
2. **iPhone（iOS 17 以上）で：** [App Store の Takomic](https://apps.apple.com/jp/app/id6837982623) を入れ、「PC を追加」を押して QR コードを読みます
3. **話す。** たこ焼きを長押しすると始まります。Windows のアプリがマイクを拾わないときは、入力機器に「CABLE Output」を選びます

**あとから別の iPhone をつなぐとき**（機種変更や2台目）：すでに使っている iPhone の Takomic で、右上の「…」→「別の iPhone を追加（QR を表示）」を押し、その画面を新しい iPhone の Takomic で読み取ります（iPhone 版 1.0.4・Windows 版 0.2.5 以降）。PC からなら、Windows のタスクトレイにあるたこ焼きのアイコンを右クリック →「スマホをつなぐ（QR コードを表示）」を選び、新しい iPhone の Takomic で読み取ります。QR コードは 5 分間・1 回だけ使えます。使わなくなった iPhone は、同じメニューの「つないだスマホ…」から登録を解除できます。

**複数の PC を使い分けるとき**：iPhone は、足した PC をすべて覚えておきます（「…」→「PC を追加」）。メイン画面の PC の欄を押すと、一覧から切り替えられます（iPhone 版 1.0.4 以降）。

Windows からは「設定 → アプリ」、または Takomic のトレイメニューから削除できます。Windows 版の過去の版は [Releases](https://github.com/sosakubito-cyber/takomic/releases) にあります。

## しくみ

```mermaid
flowchart LR
  A["iPhone<br/>Takomic アプリ"] -- "TLS 1.3 の WebSocket<br/>48 kHz の音声・同じ Wi-Fi" --> B["Windows 版 Takomic<br/>（トレイに常駐）"]
  B --> C["VB-CABLE<br/>CABLE Input"]
  C --> D["Windows のアプリは<br/>CABLE Output から録音"]
```

Windows には、アプリが自分でマイクを追加するための公開された仕組みがありません。そこで Takomic は iPhone の音を VB-CABLE（仮想のケーブル）に流し込み、Windows のアプリはそのケーブルの反対側から録音します。iPhone は Bonjour（mDNS）で PC を見つけ、QR コードで受け取ったアドレスも覚えておきます。通信の仕様は [docs/protocol.md](docs/protocol.md) にあります。

## うまくいかないとき

| 症状 | 試すこと |
|---|---|
| iPhone が PC を見つけられない | 同じ Wi-Fi につないでください。Windows ファイアウォールで Takomic を許可してください |
| 「送信中」なのに Windows で音が入らない | Windows のアプリやサウンド設定で、入力機器に「CABLE Output」を選んでください。音が届いているかは Takomic のトレイの表示でわかります |
| 再起動後に Takomic が立ち上がらない | スタートメニューから Takomic を一度開いてください。自動起動の設定を直します |
| PC に自分の音が返ってくる | iPhone の「ノイズ抑制」をオンにするか、「PC の音を聞く」をイヤホンで使ってください |

サポート：[サポート](https://sosakubito-cyber.github.io/takomic/support/) ・ プライバシー：[プライバシーポリシー](https://sosakubito-cyber.github.io/takomic/privacy/)

## ソースからのビルド

| 部分 | フォルダ | ビルド |
|---|---|---|
| Windows 版（C#、.NET 10、WinForms） | `windows/Takomic.Host` | `dotnet publish windows/Takomic.Host -c Release -r win-x64 --self-contained -p:PublishSingleFile=true` |
| iOS 版（Swift、SwiftUI、SceneKit） | `ios` | `cd ios && xcodegen generate && open iPhoneMic.xcodeproj` |
| 端末なしでの検査 | リポジトリのルート | Windows で `dotnet run --project tests/WindowsChecks -c Release`（音声の到着、無音、再接続、切断）と `python tests/check_windows_strings.py`（日英の表示） |
| 通信の試験 | `tests/fake_phone.py` | 動いている Windows 版に対してスマホのふりをする（登録、送信、乗っ取り、鍵の不一致、音の到着など） |
| たこ焼きの立体とアイコン | `tools/` | Blender 4.5 で `tools/blender_takoyaki.py`、続けて `tools/export_takoyaki_model.py`。アイコンは `design/blender2` の画像から `tools/compose_takoyaki.py` → `tools/export_takoyaki_assets.py`。トレイ用は `tools/make_tray_icons.py` |
| ウェブページ | `pages/` | GitHub Pages。push すると `.github/workflows/pages.yml` が公開する |

`legacy/` は最初の試作（Safari＋Tailscale＋Python）で、今は保守していません。`windows/` に変更を push するたびに、GitHub Actions が Windows 版の exe を作ります。

## 状況

iPhone 版と Windows 版を公開しています。Android 版は予定です。計画は [docs/product_plan.md](docs/product_plan.md) にあります。

## ライセンス

Apache License 2.0 です。[LICENSE](LICENSE) と [NOTICE](NOTICE) を見てください。

VB-CABLE は VB-Audio Software の別製品で、このリポジトリには含まれません。寄付で支えられているソフトです。

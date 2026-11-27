# Koemic 製品化の下調べ（2026-11-22）

## まず要約（専門外の人向け）

Koemic は「スマホ（iPhone／Android）を、Windows のどのアプリからでも選べるマイクにする」オープンソースのアプリとして考えている。LocalSend（スマホと PC の間でファイルを送る有名な無料アプリ）と同じく、GitHub とアプリストアで配る想定である。調べた結果を一言でまとめると次のとおり。

- **いちばんの壁は Windows 側の「仮想マイク」**。仮想マイクとは、実物のマイクがなくても Windows に「マイクが1本あります」と見せるソフトのことで、作るには Windows の中核で動く部品（カーネルドライバ）が要る。カーネルドライバは Microsoft の署名がないと今の Windows では読み込まれない。個人がこの署名を得るには、EV 証明書（身元を厳しく確認した電子証明書。年 3〜5 万円以上）と Microsoft の開発者登録が必要で、手間と費用が大きい。
- **当面いちばん現実的なのは VB-CABLE（既存の無料寄付制の仮想マイク）を同梱すること**。VB-Audio 社は「そのままの形で、あなたのアプリと一緒に配ってよい」と明記している。ただし条件（VB-CABLE だと分かる表示、寄付の案内）を守る必要があり、Microsoft Store には出せない（Store は他社製ドライバへの依存を原則禁止）。
- **通信の安全性は「PC の画面に出る QR コードで最初に一度だけペアリングし、以後は相手の鍵を記憶して照合する」方式が、分かりやすさと安全性の両立に向く**。LocalSend は周辺機器の発見の仕組みを悪用されて「なりすまし」ができる脆弱性（CVE-2025-54792）を出しており、Koemic は「発見」と「信用」を分ける設計にすべきである。
- **ストア審査は越えられる見込み**。iPhone ではバックグラウンド録音のための設定（`audio` 背景モード）が公式に用意されており、同種の市販アプリ（WO Mic など）も App Store に並んでいる。Android 14 以降は「マイク用フォアグラウンドサービス」の宣言と、Play Console での動画つき申告が必要。
- **Windows アプリの署名**は、SignPath Foundation（オープンソース向けの無料署名サービス）がいちばん安い。ただし同梱物に非オープンソースの部品を含めてはいけない規約があり、VB-CABLE 同梱と両立するかが未確認。Microsoft の Artifact Signing（旧 Trusted Signing）は、**個人開発者は米国・カナダ在住者に限られ、日本の個人は使えない**。

以下、本文の書き方の約束：事実には出典 URL を付けた。出典で確認できなかった点は【要確認】、筆者の推測は【推測】と書いた。

---

## 1. LocalSend の作り（お手本として）

### 1.1 技術の土台・ライセンス・規模

| 項目 | 内容 | 出典 |
|---|---|---|
| 画面と本体 | Flutter（Google 製の、1つのコードで iOS・Android・Windows などに出せる開発キット）と Dart 言語。ビルドには Rust も必要 | https://github.com/localsend/localsend |
| ライセンス | Apache-2.0（改変・商用利用・再配布が自由な緩いライセンス） | https://github.com/localsend/localsend |
| 規模 | GitHub のスター約 10 万 | https://github.com/localsend/localsend |
| 最新版 | v1.18.2（2026-08-21 公開） | https://github.com/localsend/localsend/releases |

### 1.2 機器の見つけ方（ディスカバリ）

- **マルチキャスト**（同じ Wi-Fi 内の全員に一斉に呼びかける通信）で、アドレス `224.0.0.167`、ポート `53317`（UDP）に「私はここにいます」と告知する。わざわざ 224.0.0.0/24 の範囲を選んだ理由は「一部の Android 端末がそれ以外のマルチキャストを受け付けないため」と書かれている。https://github.com/localsend/protocol
- マルチキャストが届かないときは、**同じネットワークの全 IP アドレスに順番に HTTP で問い合わせる**「レガシーモード」に切り替える。https://github.com/localsend/protocol
- プロトコル文書には mDNS（Bonjour。Apple 由来の「名前で機器を探す」仕組み）は出てこない。https://github.com/localsend/protocol

### 1.3 安全性の仕組み

- 暗号化を有効にすると HTTPS で通信し、各端末の「指紋（fingerprint）」は**その端末の証明書の SHA-256 ハッシュ**になる。指紋は自分自身の発見を避けたり、端末を覚えたりするのに使う。https://github.com/localsend/protocol
- 証明書は自己署名（認証局を通さず自分で発行したもの）で、初回起動時に作られ、端末同士で指紋を手で見比べられる、と紹介記事は書いている（二次情報）。https://dev.to/jtorchia/localsend-i-installed-it-across-my-entire-stack-and-it-replaced-airdrop-but-theres-a-tradeoff-1dcf 【要確認：ソースコードで確認していない】
- 受信側が PIN を求める設定にでき、送信側は `?pin=123456` を付けて送る。間違うと 401 エラー。https://github.com/localsend/protocol
- **教訓になる脆弱性**：CVE-2025-54792（深刻度 Critical、CVSS v4 で 9.3）。マルチキャストの発見パケットの送信元 IP は偽装できるため、同じ Wi-Fi にいる攻撃者が他人になりすまして、ファイルを横取りできた。「お気に入り」登録も IP に結びついていたため防げなかった。勧告文が挙げた対策は「TCP の握手で相手の IP を確かめる」ことと「お気に入りを IP 以外の識別情報で追う」こと。https://github.com/localsend/localsend/security/advisories/GHSA-424h-5f6m-x63f
  - 修正版について、勧告ページは「影響：1.17.0 以下、修正版：なし」と書いているが、検索結果の要約では「1.17.0 で修正」とされていた。【要確認】（NVD のページ https://nvd.nist.gov/vuln/detail/CVE-2025-54792 は今回読み込めなかった）
  - **Koemic への示唆**：見つける仕組み（発見）で得た情報は「候補」にとどめ、相手を信用するかどうかは暗号鍵の照合だけで決める。

### 1.4 配り方

| 経路 | 状況 | 出典 |
|---|---|---|
| Windows：EXE インストーラ、ポータブル ZIP、winget、Scoop、Chocolatey | README に記載 | https://github.com/localsend/localsend |
| winget の ID | `LocalSend.LocalSend`（発行者 Tien Do Nam） | https://winstall.app/apps/LocalSend.LocalSend |
| Windows の署名 | 「Windows binaries are signed」。署名は SignPath.io の無料サービス、証明書は SignPath Foundation | https://github.com/localsend/localsend ・ https://localsend.org/te/code-signing |
| MSIX（Microsoft の新しいアプリ形式） | 公式経路ではない。非公式プレビューのみ。1.15 系で MSIX インストーラを取り下げ EXE への移行を案内 | https://github.com/localsend/localsend ・ https://github.com/localsend/localsend/releases |
| Microsoft Store | **取り下げ済み**。Chocolatey のインストールスクリプトに「Microsoft Store から削除されたため、開発者署名の別パッケージに移行した」との警告文 | https://community.chocolatey.org/packages/localsend.install |
| iOS | App Store（iOS 13 以上） | https://github.com/localsend/localsend |
| Android | Google Play、F-Droid、APK、Amazon | https://github.com/localsend/localsend |

【推測】LocalSend の iOS 版はマルチキャストを使うので、Apple の「マルチキャスト権限（entitlement）」の承認を受けているはずである（理由は §4.4）。

---

## 2. Windows の仮想マイクをどう用意するか

### 2.0 前提：なぜ難しいか

- Windows 10 version 1607 以降、**新しいカーネルモードドライバ（OS の中核で動く部品）は Microsoft の開発者ポータルで署名されたものしか読み込まれない**。その窓口に登録するには EV 証明書が要る。https://learn.microsoft.com/en-us/windows-hardware/drivers/install/kernel-mode-code-signing-policy--windows-vista-and-later-
- Microsoft の新しい音声ドライバの枠組み ACX は「KMDF（カーネル用）で作られ、UMDF（ユーザーモード用）ではない」。理由は音声のやり取りの遅延を避けるため。https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/acx-audio-class-extensions-overview
- 2026年4月の更新から、旧方式（クロス署名）のドライバの信用を外す新ポリシーが「評価モード」で配られ始めた（Windows 11 24H2 以降）。WHCP（後述の Microsoft 認定）を通ったドライバは既定で読み込まれる。https://techcommunity.microsoft.com/blog/windows-itpro-blog/advancing-windows-driver-security-removing-trust-for-the-cross-signed-driver-pro/4504818
  - 同じ記事は「アテステーション署名（後述）」のドライバへの影響に触れていない。【要確認】

### 2.1 選択肢 (a)：VB-CABLE を同梱する

| 項目 | 内容 | 出典 |
|---|---|---|
| 料金の形 | 寄付制（donationware）。個人は払う額を自分で決められる | https://vb-audio.com/Cable/ |
| **同梱の可否** | 「VB-CABLE パッケージを**そのままの形で**あなたのアプリ（無料・有料問わず）と一緒に配布することを許可する」。インストーラに組み込んで**サイレント導入**も可 | https://vb-audio.com/Services/licensing.htm |
| 同梱の条件 | 利用者が VB-Audio 製だと識別でき、寄付・購入できる状態を保つ。文書・インストーラ・サイト・アプリのどこかで出所（www.vb-cable.com）を示し、「VB-CABLE is a donationware, all participations are welcome.」と表示する | https://vb-audio.com/Services/licensing.htm |
| 業務用途 | 利用者が識別・寄付できない環境（企業配備など）では配布者がライセンスを買う。最低 100 本からを推奨。単価：100本 3.61 ユーロ、1,000本 2.92 ユーロ、10,000本 2.50 ユーロ | https://vb-audio.com/Services/licensing.htm |
| 同梱できないもの | 追加ケーブル（VB-CABLE A+B、C+D）は同梱不可 | https://vb-audio.com/Services/licensing.htm |
| 対応 OS | Driver Pack46（2026年11月）は XP〜Windows 11、32/64bit、Arm64。導入は管理者権限、導入・削除後に再起動 | https://vb-audio.com/Cable/ |
| 署名の状態 | 公式ページに記載なし。2016年ごろのフォーラムでは「2014年にクロス署名した」との説明 | https://forum.vb-audio.com/viewtopic.php?p=829 【要確認：最新版の署名者を実機で確認する】 |
| 先例 | 他のオープンソースの「スマホをマイクに」系アプリも VB-CABLE 前提（AndroidMic、AudioRelayPlus、Earshot、owlmic） | §3 参照 |

**リスク**
- Microsoft Store 方針 10.2.4：「Microsoft 以外が提供するドライバへの依存は原則不可。WHCP 認定ドライバなら個別に検討」。VB-CABLE 前提のアプリは Store に出しにくい。https://learn.microsoft.com/en-us/windows/apps/publish/store-policies
- 利用者がアプリ側で選ぶ名前が「CABLE Output」になり、Koemic という名前で出ない。また、すでに VB-CABLE を別用途で使っている人とは取り合いになる。【推測】
- 寄付制の第三者製品なので、配布条件が将来変わる可能性。【推測】

### 2.2 選択肢 (b)：GitHub 上のオープンソース仮想音声ドライバ

| プロジェクト | ライセンス | 署名 | 成熟度・特徴 | 出典 |
|---|---|---|---|---|
| VirtualDrivers/Virtual-Audio-Driver | 独自部分 MIT、Microsoft サンプル由来部分 MS-PL | **テスト署名モードが必要**（＝一般の PC ではそのまま動かない）。リリースは未公開 | ベータ。仮想スピーカーと仮想マイクの両方。導入は「デバイスマネージャー→レガシーハードウェアの追加」と手作業。**外部アプリから音を流し込む機能（名前付きパイプ・共有メモリ）は有償の特注版のみ** | https://github.com/VirtualDrivers/Virtual-Audio-Driver ・ https://github.com/VirtualDrivers/Virtual-Audio-Driver/releases |
| （参考）VirtualDrivers/Virtual-Display-Driver | MIT | SignPath Foundation で署名 | スター約 1 万。**表示**ドライバで、IddCx という UMDF（ユーザーモード）方式なので SignPath の署名で配れている | https://github.com/VirtualDrivers/Virtual-Display-Driver ・ https://learn.microsoft.com/en-us/windows-hardware/drivers/display/indirect-display-driver-model-overview |
| Microsoft SYSVAD（公式サンプル） | MS-PL（Windows-driver-samples 全体） | 署名なし（サンプル） | 実機の代わりに「仮想音声デバイス」を使うカーネルドライバのサンプル | https://github.com/microsoft/Windows-driver-samples/blob/main/LICENSE ・ https://learn.microsoft.com/zh-cn/samples/microsoft/windows-driver-samples/sysvad-virtual-audio-device-driver-sample/ |
| Microsoft ACX サンプル | MS-PL | 署名なし | 新方式 ACX の簡単なサンプル | https://github.com/microsoft/Windows-driver-samples/tree/main/audio |
| duncanthrax/scream | MS-PL | 「Windows 10 向け署名済みビルド」。ただし Secure Boot を切る、または旧 PC からのアップグレード機でないと動かない場合あり（旧方式の署名と思われる） | **出力（スピーカー）専用**でマイクではない。Windows 11 では Secure Boot を切る手順 | https://github.com/duncanthrax/scream |

結論：**「Microsoft 署名済みで、そのまま一般 PC に入れられるオープンソースの仮想マイク」は見つからなかった。**【要確認：網羅的な調査ではない】

なお Virtual-Display-Driver が SignPath だけで配れているのは、表示ドライバがユーザーモード方式だからである。音声は ACX がカーネル方式なので、同じやり方は使えない。【推測：上の2つの Microsoft 文書からの推論】

### 2.3 選択肢 (c)：自前のドライバを Microsoft に署名してもらう

**署名の種類**（https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/driver-signing-offerings）

| 種類 | 中身 | 長所 | 短所 |
|---|---|---|---|
| HLK 試験＋ダッシュボード署名（WHCP 認定） | Microsoft の試験キット HLK で試験し、その記録を提出 | 推奨方式。全 Windows 版で有効。Windows Update で配れる。Store の 10.2.4 で個別検討の対象になる | HLK の試験環境の準備が重い【推測】 |
| アテステーション署名 | 試験なしで Microsoft が署名 | Windows 10 以降のデスクトップで読み込める（表の「Windows 10：Yes」） | Microsoft 文書の見出しが「**テスト目的のための**アテステーション署名」になっている。小売向けに Windows Update では配れない。「Windows 認定」ではない |

- アテステーション署名には **EV 証明書**が必須。Partner Center（Microsoft の開発者窓口）のハードウェア開発者プログラムへの登録も必要。https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/code-signing-attestation
- 登録には、Microsoft Entra ID（組織用のアカウント基盤。無料で作れる）の全体管理者アカウント、会社情報（D-U-N-S 番号があれば検索、なければ手入力）、契約に署名できる法務担当者、EV 証明書のアップロード、事業に関する質問票が必要。https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/hardware-program-register
- EV 証明書を売る認証局として Certum、DigiCert、GlobalSign、IdenTrust、Sectigo、SSL.com が挙がっている。https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/code-signing-reqs
- 個人で買える EV の例：SSL.com の「Sole Proprietor EV（個人事業主向け EV）」は **1年 359 ドル**（5年契約なら年 201 ドル）、「事業体の登記は不要」とうたう。カーネルドライバ署名に使えるのは同社の主張で、Microsoft の確認ではない。日本で取れるかはページに記載なし。https://www.ssl.com/products/software-integrity/code-signing/ev-sole-proprietor/ 【要確認：日本の個人で取得できるか、Partner Center が受け付けるか】
- 別作者の Earshot（§3）は「自前のドライバを出さないのは、Microsoft 署名に登記した会社と年数百ユーロが要るから」と README に書いている。https://github.com/MrMazlum/Earshot

**判断**：アテステーション署名は今のところ一般 PC でも読み込まれるが、Microsoft が「テスト目的」と位置づけており、将来締め付けられるおそれがある。長く配るなら WHCP（HLK 試験）まで見込む必要がある。【推測】

### 2.4 ドライバなし（ユーザーモード）でできるか

- **できない見込み**。Windows 11 には、ドライバなしで仮想**カメラ**を作る公式 API（`MFCreateVirtualCamera`、Windows 11 build 22000 以降）があるが、音声（マイク）の同等品は見つからなかった。https://learn.microsoft.com/en-us/windows/win32/api/mfvirtualcamera/nf-mfvirtualcamera-mfcreatevirtualcamera 【要確認：音声版がないことの公式な裏付けはない】
- APO（Audio Processing Object。既存の音声経路に効果をかける部品）は、既存のマイクやスピーカーの音を**加工する**仕組みで、新しいマイクを**作る**ものではない。https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/windows-11-apis-for-audio-processing-objects 【推測：文書に「作れない」とは明記されていない】
- 開発者フォーラム OSR でも「普通のアプリから見えるマイクを、ユーザーモードだけで作るのは無理」という回答がある（個人の意見）。https://community.osr.com/t/seeking-assistance-how-to-create-virtual-input-and-output-devices-in-windows-11/59143
- 市販 SDK（Thesycon の TVirtAudio）もカーネルドライバを含む。https://thesycon.de/eng/virtual_audiodriver.shtml
- Windows Studio Effects は NPU（AI 処理用チップ）でカメラ・マイクに効果をかける機能であり、仮想デバイスの API ではない。【推測：今回、一次資料を読んでいない】

### 2.5 おすすめの順番

1. **初版は VB-CABLE をそのまま同梱**し、Koemic のインストーラで「VB-CABLE（VB-Audio 社の寄付制ソフト）も入れます」と明示して同意を取る。出所表示と寄付の案内を画面と README に置く。Microsoft Store は狙わず、GitHub Releases と winget で配る（LocalSend も Store を離れている）。
2. 利用者が増えたら、**自前の ACX 仮想マイク**を開発し、EV 証明書＋アテステーション署名で出す。長期的には WHCP 認定を検討する。費用と事務の見積もりは §6。
3. どちらでも「マイクに Koemic の音が来ているか」を PC 側アプリで目に見せる（レベルメーター）と、初心者のつまずきが減る。【推測】

---

## 3. 既存のオープンソース「スマホをマイクに」系

| プロジェクト | スマホ側 | 通信 | 発見 | Windows の仮想マイク | 暗号化 | ライセンス | スター | 出典 |
|---|---|---|---|---|---|---|---|---|
| teamclouday/AndroidMic | Android のみ | Wi-Fi（TCP/UDP）、USB シリアル、USB ADB。Bluetooth は廃止 | なし（IP とポートを手入力） | VAC か VB-CABLE を別途導入 | 記載なし | GPL-3.0 | 約 1.8k | https://github.com/teamclouday/AndroidMic |
| diveshpatil9104/owlmic | Android | USB（adb reverse の TCP）、Wi-Fi（TCP＋UDP、Opus 48kbps）、Bluetooth RFCOMM | UDP ビーコン、1〜2 秒で発見 | VB-CABLE を同梱（SHA-256 で検証） | Wi-Fi は AES-GCM。初回信頼（TOFU）＋4桁確認コード＋P-256 ECDH | MIT | 59 | https://github.com/diveshpatil9104/owlmic |
| Clypus/AudioRelayPlus | Android | Wi-Fi は UDP＋Opus（20ms）、USB は adb reverse の TCP | UDP 48222 で探索 | VB-CABLE | **なし**（「信頼できる LAN が前提」） | MIT | 8 | https://github.com/Clypus/AudioRelayPlus |
| MrMazlum/Earshot | Android（APK のみ） | Opus over UDP（47811） | サブネット全体に問い合わせ | VB-CABLE | **なし**、ペアリングもなし | GPL-3.0 | 7 | https://github.com/MrMazlum/Earshot |
| Flagodna-Developer/fastimic | Android（Play）、iOS は「準備中」 | Wi-Fi か USB（adb reverse、TCP 5555） | 手入力 | 記載なし | 記載なし | GPL-3.0 | 2 | https://github.com/Flagodna-Developer/fastimic |
| Genymobile/scrcpy（参考） | Android 11 以上 | USB／ADB | — | 仮想マイクは作らない（PC で再生・録音） | — | — | — | https://github.com/Genymobile/scrcpy/blob/master/doc/audio.md |

- 依頼文にあった **Phomic、VoxBridge、MicLink はオープンソースの実体を確認できなかった**。MicLink は QR でペアリングする有料の iPhone アプリ（3.99 ドル）、PhoneMic も非公開ソースと見られる（いずれも検索結果の要約から）。【要確認】
- 市販の WO Mic（非公開ソース）は iPhone 版が App Store にあり、PC 側に専用クライアントと仮想音声デバイスを入れる方式。プライバシー表示は「データの収集なし」。https://apps.apple.com/jp/app/wo-mic/id1260978417?l=en-US
- GitHub のトピック「virtual-microphone」には 167 件のリポジトリがあり、上の他は Linux 向けが多い。https://github.com/topics/virtual-microphone
- **iOS 対応のオープンソース実装は見つからなかった**。Koemic が iOS と Android の両方を、暗号化つきで、ドライバ導入まで面倒を見る形で出せれば、空いている場所に入れる。【推測】

---

## 4. ペアリングと通信の安全性

### 4.1 守りたいこと

1. 同じ Wi-Fi にいる他人が、**音声を盗み聞きできない**こと（暗号化）。
2. 他人が**自分の PC になりすましたり**、他人のスマホが勝手に**自分の PC のマイクに音を流し込んだり**できないこと（相互の本人確認）。
3. 遅れが少ないこと（会話で違和感がない程度。目安 100ms 以下【推測】）。

### 4.2 ペアリング（最初の一回の「この相手を信用する」手続き）

**おすすめ：QR コードに「PC の鍵の指紋＋使い捨ての合言葉」を入れる**

- PC アプリが画面に QR を出す。中身は、PC の IP アドレスとポート、PC の証明書（または公開鍵）の SHA-256 指紋、1回しか使えない十分に長いランダムな合言葉（トークン）、有効期限。
- スマホがそれを読んで接続し、**PC が出した証明書の指紋が QR の値と一致するか**を確かめる。合言葉を PC に見せ、PC はそのスマホの指紋を記憶する。2回目以降は、お互いの指紋だけで照合する（相手を「ピン留め」する）。
- 指紋で相手を識別する方式は Syncthing（有名なファイル同期ソフト）の実績ある方式と同じ。Syncthing は自己署名証明書の DER 形式の SHA-256 をデバイス ID とし、TLS 接続時に相手の ID が設定にあるかで受け入れを決める。「自己署名証明書は公開鍵の入れ物にすぎない」。https://docs.syncthing.net/dev/device-ids.html
- QR が使えない人のために、**6桁程度の数字コード**を入力する方式も用意する。この場合、短い数字を総当たりされないよう PAKE（短い合言葉から安全に鍵を作る方式。例：SPAKE2、RFC 9382 https://www.rfc-editor.org/rfc/rfc9382.html 【要確認：本文は未読、番号のみ】）を使うのが定石。【推測：方式の選定は未検討】
- 注意：QR を読むには iPhone・Android でカメラの許可が要る（iOS は `NSCameraUsageDescription`）。https://developer.apple.com/documentation/bundleresources/information-property-list/nscamerausagedescription 【要確認：ページ本文は未読】

### 4.3 音声の通り道（トランスポート）の比較

| 方式 | 仕組み | 長所 | 短所 |
|---|---|---|---|
| ① TLS 1.3 over TCP（WebSocket など）＋証明書ピン留め | 普通の HTTPS と同じ暗号の上で音声を流す | 実装が一番簡単。ライブラリが成熟 | TCP は失われたパケットを再送して待つので、Wi-Fi が不安定だと音声が遅れる（ヘッドオブラインブロッキング）【推測】 |
| ② QUIC＋DATAGRAM 拡張 | TLS 1.3 で鍵交換し、音声は「届かなければ捨てる」データグラムで送る | 暗号は TLS 1.3 と同じ強さ。DATAGRAM フレームは STREAM と同じ鍵で保護される（RFC 9221）。遅延に強い | ライブラリの選択肢が限られる（Rust の quinn など）【推測】。iOS の Network.framework でのデータグラム対応は【要確認】 |
| ③ WebRTC（DTLS-SRTP） | ビデオ会議で使われる方式。鍵交換は DTLS、音声は SRTP で暗号化 | 揺らぎ吸収、エコー除去、Opus まで一式そろう | 重く複雑。接続の段取り（シグナリング）を別に作る必要 |
| ④ Noise プロトコル over UDP | 自分で選んだ鍵交換の型（XX、IK、KK など）で暗号路を作る | 軽く、ペアリング後は KK（双方が相手の鍵を知っている型）で済む | UDP では順序入れ替わりや再送攻撃への対処をアプリ側で書く必要がある、と仕様自身が注意している。暗号を自前で組む部分が増える |

- QUIC DATAGRAM：https://www.rfc-editor.org/rfc/rfc9221.html
- Noise（リビジョン 34）：https://noiseprotocol.org/noise.html
- TLS 1.3（RFC 8446）：https://www.rfc-editor.org/rfc/rfc8446.html 【要確認：本文は未読、番号のみ】
- DTLS-SRTP（RFC 5764）：https://www.rfc-editor.org/rfc/rfc5764.html 【要確認：同上】

**おすすめ**：**制御（ペアリング・接続管理）は TLS 1.3（相互ピン留め）、音声は QUIC DATAGRAM**。QUIC が使えない環境向けに ① の TCP に落とす。暗号の部品を自分で組み立てない（④ は避ける）。【推測】

### 4.4 iPhone：ローカルネットワークの許可

Apple の技術ノート TN3179（https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy.md）の要点：

- 同じ Wi-Fi の機器と通信すると、初回に「ローカルネットワーク上のデバイスの検出と接続」の許可ダイアログが出る。理由を書く `NSLocalNetworkUsageDescription` を Info.plist に入れる。
- 何が許可の対象か：**こちらから TCP 接続する・UDP を送る＝必要**。**着信 TCP を待ち受けて受ける・単発の UDP を受け取る＝不要**。
- Bonjour（mDNS）で特定のサービス名を探す・公開するときは、そのサービス名を `NSBonjourServices` に列挙する。
- **マルチキャスト／ブロードキャストを送受信するには、Apple に申請して得る `com.apple.developer.networking.multicast` 権限が必要**。Bonjour でも「任意のサービス種別を扱う」「全種別を探す」場合は必要。
  - →**特定のサービス名（例 `_koemic._udp`）を Bonjour で探すだけなら、マルチキャスト権限は不要**。LocalSend 型の独自マルチキャストより申請の手間が少ない。
- アプリが裏に回っているときに初めてローカル通信をすると、ダイアログなしで拒否される（記録もされない）。**初回は必ず画面を出している状態で接続させる**。
- 拒否されたことは、Network.framework の `NWConnection` なら `localNetworkDenied` で分かる。設定で許可し直すと自動で再接続される。

### 4.5 Android 14 以降：マイク用フォアグラウンドサービス

https://developer.android.com/develop/background-work/services/fgs/service-types

- 画面を消しても録音し続けるには、フォアグラウンドサービス（通知を出しながら動き続ける処理）の種類 `microphone` を宣言し、`FOREGROUND_SERVICE_MICROPHONE` 権限をマニフェストに書き、実行時に `RECORD_AUDIO` の許可を得る。
- `RECORD_AUDIO` は「使用中のみ」制限の対象なので、**アプリが裏に回った状態からはマイク用サービスを開始できない**。起動時（BOOT_COMPLETED）からの開始も原則不可。→ 利用者がアプリ画面で「開始」を押したときにサービスを始める設計にする。
- Android 14 以上を対象にすると、Play Console の「アプリのコンテンツ」で、使うサービス種別ごとに申告が必要（§5.2）。

---

## 5. ストア審査のリスク

### 5.1 Apple App Store

| 論点 | 根拠 | 見立て |
|---|---|---|
| バックグラウンド録音 | ガイドライン 2.5.4「マルチタスク用のバックグラウンド機能は本来の目的（VoIP、音声再生、位置、…）にのみ使う」。https://developer.apple.com/app-store/review/guidelines/ 。`AVAudioSession` の `record` カテゴリの説明に「画面ロックなどで裏に回っても録音を続けるには `UIBackgroundModes` に `audio` を加える」と明記。https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/record.md | 録音のための公式の使い方なので通る見込み。審査メモに「PC へのマイク中継が主機能」と書く【推測】 |
| 録音中の表示と同意 | 2.5.14「マイクなどで記録するときは明示的な同意と、はっきりした視覚・聴覚上の表示が必要」。https://developer.apple.com/app-store/review/guidelines/ | 送信中の大きな表示と停止ボタンを常に見せる |
| 許可の理由文 | 5.1.1(ii)「理由文（purpose string）はデータの使い方を明確かつ完全に説明する」。https://developer.apple.com/app-store/review/guidelines/ 。マイクの理由文キーは `NSMicrophoneUsageDescription`。https://developer.apple.com/documentation/bundleresources/information-property-list/nsmicrophoneusagedescription 【要確認：ページ本文は未読】 | 「声を、同じ Wi-Fi にあるあなたの PC にだけ送ります」のように書く |
| 外部のコードを落として実行しない | 2.5.2 | 問題なし |
| プライバシー表示（栄養成分ラベル） | 「収集」は「あなた（開発者）や提携先が、リアルタイム処理に必要な時間を超えてアクセスできる形でデータを端末外に送ること」。「音声データ」は項目として存在。https://developer.apple.com/app-store/app-privacy-details/ | 音声は利用者自身の PC にだけ送り、開発者は受け取らないので「収集なし」と申告できる見込み【推測】。WO Mic も「収集なし」 |
| プライバシーマニフェスト | `PrivacyInfo.xcprivacy` に、収集データの種類と「理由が必要な API」の使用を記録する。https://developer.apple.com/documentation/bundleresources/privacy-manifest-files.md | Flutter などの部品が該当 API を使うので必須になる見込み【推測】 |
| 先例 | WO Mic が App Store に掲載 | 同種アプリは通っている |
| 費用 | Apple Developer Program は年 99 ドル | https://www.windowscentral.com/microsoft/windows-11/microsoft-store-drops-fees-for-individual-developers-apple-still-charges-usd99-per-year |

### 5.2 Google Play

| 論点 | 根拠 |
|---|---|
| フォアグラウンドサービスの申告 | 種別ごとに「機能の説明」「中断されたときの利用者への影響」「機能を起動する手順を見せる動画のリンク」「用途の選択」を提出。マイク型の用途は「Background Audio Access」。動画では「利用者がマイクの録音を能動的に開始する様子」を見せる。https://support.google.com/googleplay/android-developer/answer/13392821 |
| データセーフティ欄 | 「収集」＝アプリから端末外にデータを送ること。**送信者と受信者以外は誰も読めない端末間暗号化なら、収集として開示しなくてよい**。「音声または録音」は項目として存在。https://support.google.com/googleplay/android-developer/answer/10787469 → 暗号化を必須にすれば「収集なし」にしやすい |
| 個人アカウントのテスト義務 | 2023-11-13 以降に作った個人アカウントは、**12人以上が14日間連続で参加するクローズドテスト**を終えないと本番公開を申請できない。https://support.google.com/googleplay/android-developer/answer/14151465 |
| 登録料 | 一回だけ 25 ドル。https://support.google.com/googleplay/android-developer/answer/6112435 |
| Play 以外での配布（APK・F-Droid） | Google は「開発者の本人確認」を、Play 以外で配るアプリにも段階的に義務化中。最初の強制は 2026年9月にブラジル・インドネシア・シンガポール・タイ、2027年以降に世界へ広げる予定。https://support.google.com/android-developer-console/answer/16561738 。F-Droid は反対の公開書簡を出している。https://f-droid.org/en/2026/02/24/open-letter-opposing-developer-verification.html 【要確認：日本の時期】 |

### 5.3 Microsoft Store と winget

| 論点 | 根拠 | 見立て |
|---|---|---|
| ドライバ依存 | 方針 10.2.4「Microsoft 以外のドライバへの依存は原則不可、WHCP 認定ドライバは個別検討」。10.1.5 でも「アドオンとして Microsoft 以外のドライバを取得させる」ことは除外。https://learn.microsoft.com/en-us/windows/apps/publish/store-policies | **VB-CABLE 前提や自前のアテステーション署名ドライバでは Store は難しい** |
| 他社ソフトの同梱 | 10.2.3「自分が開発しておらず、製品の機能を高めない二次的ソフトの導入を勧めてはならない」 | VB-CABLE は機能に必須なので「高めない」には当たらない見込みだが、10.2.4 の方が壁【推測】 |
| EXE/MSI のまま Store に出す場合 | 10.2.9：インストーラは .msi か .exe、全 PE ファイルが Microsoft 信頼ルートにつながる証明書で署名済み、**サイレント導入必須**（UAC は可）、ダウンローダ型は不可 | — |
| Store の個人登録 | 2025年9月から個人開発者の登録料は無料（2026年5月に会社アカウントも無料化と報道） | https://blogs.windows.com/windowsdeveloper/2025/09/10/free-developer-registration-for-individual-developers-on-microsoft-store/ ・ https://www.windowscentral.com/microsoft/windows-11/microsoft-store-drops-fees-for-individual-developers-apple-still-charges-usd99-per-year |
| winget | 全パッケージがサイレント導入に対応する必要がある。審査のラベルに「DriverInstall」「Hardware」があり、「Hardware」が付くと自動で「Blocking-Issue」になる。DriverInstall の具体的な条件は文書になかった。https://github.com/microsoft/winget-pkgs/blob/master/doc/Moderation.md ・ https://learn.microsoft.com/windows/package-manager/package/repository | ドライバを入れるインストーラは人手審査で止まるおそれ【要確認】。Koemic 本体と VB-CABLE 導入を分ける（本体は普通の winget パッケージ、VB-CABLE は初回起動時に同意を得て導入）と通りやすい【推測】 |

---

## 6. Windows アプリの署名の費用

署名とは「この配布物は確かにこの発行者のもので、改ざんされていない」と示す電子的な判子。無署名だと Windows の SmartScreen（怪しいファイルの警告）が強く出る。

| 方法 | 費用 | 条件・注意 | 出典 |
|---|---|---|---|
| **SignPath Foundation（オープンソース向け無料）** | 無料 | OSI 承認ライセンス、**非オープンソースの部品を含めない**（システムライブラリは可）、継続的に保守、すでにリリース済み、自動ビルドから作られたもの、リリースごとに手動承認。発行者名は「SignPath Foundation」。署名方針のページを公開する義務。設定を変えるなら適切な警告、アンインストール手段の提供 | https://signpath.org/terms ・ https://signpath.org/ |
| Microsoft Artifact Signing（旧 Trusted Signing） | Basic は月 5,000 署名、Premium は月 10 万署名。**料金は公式ページで表示されず**（「月 9.99 ドル」という情報は未確認） | 公開信頼の証明書は、**組織なら日本も対象**だが、**個人開発者は米国・カナダ在住に限る**。無料・試用の Azure サブスクリプションは不可。EV 証明書は出さない。カーネルドライバは対象外（Partner Center で署名） | https://learn.microsoft.com/en-us/azure/artifact-signing/quickstart ・ https://learn.microsoft.com/en-us/azure/artifact-signing/faq ・ https://azure.microsoft.com/en-us/pricing/details/artifact-signing/ 【要確認：料金】 |
| Certum Open Source Code Signing | 約 69 ユーロ〜／年（セット版で別価格の表示もあり） | 個人名に「Open Source Developer」が付く。有効期間は 2026-02-27 から最長 459 日 | https://shop.certum.eu/open-source-code-signing.html 【要確認：価格】 |
| OV 証明書（一般） | 数万円／年【推測】 | — | — |
| EV 証明書 | SSL.com 個人事業主向けで年 359 ドル〜（長期契約で年 201 ドル） | **カーネルドライバ署名（§2.3）には必須**。アプリ署名だけなら不要 | https://www.ssl.com/products/software-integrity/code-signing/ev-sole-proprietor/ |
| Microsoft Store 経由 | 無料（Store が署名） | ドライバ依存の壁（§5.3） | https://blogs.windows.com/windowsdeveloper/2025/09/10/free-developer-registration-for-individual-developers-on-microsoft-store/ |

- **EV でも SmartScreen の警告は即座には消えない**。Microsoft の文書は「以前は EV で署名すれば最初から良い評判を得られたが、その挙動はもうない」とし、評判はファイルごとのダウンロード実績で育つ。https://learn.microsoft.com/windows/apps/package-and-deploy/smartscreen-reputation
- **SignPath と VB-CABLE 同梱の衝突**：規約は「非オープンソースの部品を含めない」としつつ、「署名されていない上流のバイナリは、署名済みパッケージに含めてよい」とも書く。VB-CABLE（寄付制の非公開ソース）を Koemic のインストーラに入れてよいかは、規約の読み方が割れる。【要確認：SignPath に問い合わせる】
  - 回避案：Koemic のインストーラには VB-CABLE を入れず、初回起動時に VB-Audio 公式の配布物を取得して導入する（ハッシュで検証）。【推測】

---

## 7. おすすめの構成（1段落）

スマホ側は LocalSend と同じく Flutter で画面を作り、録音・圧縮（Opus）・暗号通信の芯は Rust の共通部品にして iOS・Android・Windows で使い回す【推測】。PC 側の Windows アプリは、画面に QR コード（PC の IP、PC 証明書の SHA-256 指紋、使い捨ての合言葉、有効期限）を出し、スマホはそれを読んで TLS 1.3 で接続し指紋を照合する。以後はお互いの指紋をピン留めし、Bonjour で `_koemic._udp` を探して見つかった相手でも指紋が一致しなければつながない（LocalSend の CVE-2025-54792 の教訓）。音声は QUIC の DATAGRAM で送り、使えない環境では TCP の TLS に落とす。iPhone は `audio` 背景モードと `NSLocalNetworkUsageDescription`・`NSBonjourServices` を使い、マルチキャスト権限は申請しない。Android は利用者の操作を起点に `microphone` 型フォアグラウンドサービスを始める。Windows の仮想マイクは初版では VB-CABLE をそのまま使い（出所表示・寄付案内・同意画面つき）、GitHub Releases と winget で配る。アプリの署名は SignPath Foundation（VB-CABLE を同梱しない形で）か Certum の Open Source 証明書。利用が広がった段階で、EV 証明書と Partner Center 登録を経た自前の ACX 仮想マイク（「Koemic Microphone」という名前で見える）へ移る。

---

## 8. 大きな未解決の問い（5つ）

1. **自前の仮想マイクを、日本の個人として Microsoft に署名してもらえるか**。EV 証明書（個人事業主向け）を日本で取れるか、Partner Center のハードウェアプログラムが個人事業主を受け付けるか、アテステーション署名が「テスト目的」扱いのまま一般 PC で今後も読み込まれ続けるか。【要確認】
2. **VB-CABLE 同梱と SignPath の規約・winget の審査が両立するか**。同梱がだめなら、初回起動時の取得・導入で利用者体験がどれだけ落ちるか。最新の VB-CABLE が Microsoft 署名済みで、2026年のクロス署名ドライバの信用取り消しの影響を受けないか。【要確認】
3. **遅延と安定性の実測**。QUIC DATAGRAM と TCP の TLS で、家庭用 Wi-Fi（混雑・省電力）での実際の遅れと途切れがどう違うか。iOS 側で QUIC データグラムを使えるか（Network.framework か Rust の quinn か）。【要確認】
4. **iPhone の裏側での動作**。画面ロック中や他アプリ使用中に録音と送信が止まらないか、電話の着信などの割り込み後に自動で復帰できるか、審査でバックグラウンド利用の説明が通るか。【要確認】
5. **「誰でも簡単」の詰め**。QR 読み取り（カメラ許可）と数字コード（PAKE）のどちらを既定にするか、ルーターの「AP 分離」（同じ Wi-Fi の機器同士の通信を禁止する設定。AudioRelayPlus の README が注意している https://github.com/Clypus/AudioRelayPlus ）で発見も接続もできないときに、どう案内するか（USB 接続の代替を用意するか）。【要確認】

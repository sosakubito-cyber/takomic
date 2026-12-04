# App Store 掲載情報（Takomic 1.0.1）

App Store Connect に入れた文面の原本。変えるときはここを直してから貼る。

- アプリ名：Takomic
- 主カテゴリ：仕事効率化 (Productivity)／副カテゴリ：ユーティリティ (Utilities)
- サポート URL：https://sosakubito-cyber.github.io/takomic/support/
- マーケティング URL：https://sosakubito-cyber.github.io/takomic/
- プライバシーポリシー URL：https://sosakubito-cyber.github.io/takomic/privacy/
- 著作権：2026 Shibehasu Inc.
- App のプライバシー：データの収集なし
- 価格：無料

## 日本語

**サブタイトル**：iPhoneをWindowsのマイクに

**プロモーションテキスト**：
マイクのない PC でも、iPhone に話せばすぐ音声入力。PC で鳴っている音を iPhone で聞くこともできます。

**キーワード**：
マイク,PC,パソコン,Windows,音声入力,ワイヤレス,Zoom,Teams,会議,テレワーク,スピーカー,仮想マイク,ディクテーション

**説明**：
Takomic（タコマイク）は、iPhone を Windows PC の「マイク」にするアプリです。マイクのない PC でも、iPhone に話しかければ、Windows の音声入力（Win + H）、Zoom、Teams、録音ソフトなど、どのアプリからも普通のマイクとして使えます。

■ できること
・QR コードを読むだけで PC とつながります（同じ Wi-Fi の中で直接、TLS 1.3 で暗号化）
・画面を消しても、ほかのアプリを使っても、送り続けます
・「PC の音を聞く」をオンにすると、PC で鳴っている音を iPhone で再生できます
・ノイズ抑制で周りの雑音を抑えます
・アカウント登録は不要。音声はどこにも保存せず、運営者のサーバーにも送りません

■ 使い方
1. PC に Takomic for Windows（無料）を入れます。ダウンロード：https://sosakubito-cyber.github.io/takomic/support/
2. PC に表示された QR コードを、このアプリで読み取ります
3. たこ焼きをタップすると、iPhone が PC のマイクになります

■ 必要なもの
・Windows 10 / 11 の PC（iPhone と同じ Wi-Fi）
・PC 側の仮想マイク「VB-CABLE」（無料。Windows 版の案内から入れられます）

VB-CABLE は VB-Audio Software の製品です（www.vb-cable.com）。

## English (U.S.)

**Subtitle**: Use your iPhone as a PC mic

**Promotional text**:
No mic on your PC? Talk into your iPhone and start voice typing. You can also hear the PC's sound on your iPhone.

**Keywords**:
microphone,mic,windows,pc,wireless,voice typing,dictation,zoom,teams,meeting,speaker,virtual mic

**Description**:
Takomic turns your iPhone into a microphone for your Windows PC. No mic on your PC? Talk into your iPhone and every Windows app — voice typing (Win + H), Zoom, Teams, recorders — hears it as a normal microphone.

WHAT IT DOES
• Pair once by scanning a QR code. Audio goes directly to your PC on the same Wi-Fi, encrypted with TLS 1.3
• Keeps sending with the screen off or while you use other apps
• Turn on "Hear the PC" to play the PC's sound on your iPhone
• Noise suppression reduces background noise
• No account. Your voice is never stored and never sent to our servers

HOW TO USE
1. Install Takomic for Windows (free) on your PC: https://sosakubito-cyber.github.io/takomic/support/
2. Scan the QR code shown on the PC with this app
3. Tap the takoyaki — your iPhone is now the PC's microphone

REQUIREMENTS
• A Windows 10 / 11 PC on the same Wi-Fi as the iPhone
• VB-CABLE, a free virtual audio device, on the PC (the Windows app offers to install it)

VB-CABLE is a product of VB-Audio Software (www.vb-cable.com).

## 審査メモ（App Review Notes, English）

Takomic is the iPhone half of a pair: the free Windows app "Takomic for Windows" receives the iPhone's microphone audio over the local network and presents it to Windows as a microphone through VB-CABLE (a free virtual audio driver by VB-Audio Software). There is no account, no sign-in and no server; nothing leaves the user's own devices.

How to test (needs a Windows 10/11 PC on the same Wi-Fi as the iPhone):
1. On the PC, download https://github.com/sosakubito-cyber/takomic/releases/latest/download/Takomic.exe and open it (no administrator rights needed). If SmartScreen appears, choose More info → Run anyway. Accept the offer to install VB-CABLE (Windows asks for confirmation).
2. The PC shows a QR code. In the iPhone app, tap "Add a PC (scan QR code)" and scan it. Allow Local Network access when asked.
3. Tap the takoyaki to start. On the PC, open Notepad, press Win+H and speak to the iPhone: the text appears. Any app can use "CABLE Output (VB-Audio Virtual Cable)" as its microphone.
4. Turn on "Hear the PC" to play the PC's sound on the iPhone.

Permissions:
- Microphone: the core function; audio is streamed live to the paired PC and never stored.
- Background audio (UIBackgroundModes audio): the PC uses the iPhone as its microphone, often during a call, so streaming must continue with the screen off.
- Local Network / Bonjour (_takomic._tcp): to connect to the paired PC and find it again if its IP changes.
- Camera: only to scan the pairing QR code.

"""Generate the iOS String Catalogs (Japanese source, English translation).

  python tools/make_ios_strings.py
writes ios/iPhoneMic/Localizable.xcstrings and ios/iPhoneMic/InfoPlist.xcstrings.
Keys are the Japanese strings exactly as they appear in the Swift code ("%@" for
interpolated names). Edit the tables below, then re-run.
"""

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "ios" / "iPhoneMic"

EN = {
    # ContentView
    "この PC との登録を解除しますか？": "Unpair this PC?",
    "解除する": "Unpair",
    "もう一度使うには、PC で QR コードを出して読み取ります。": "To use it again, show the QR code on the PC and scan it.",
    "別の PC につなぐ": "Connect to another PC",
    "この PC との登録を解除": "Unpair this PC",
    "その他の操作": "More actions",
    "マイクを停止": "Stop the microphone",
    "マイクを開始": "Start the microphone",
    "マイク オフ": "Mic off",
    "確認が必要": "Needs attention",
    "送信中": "Sending",
    "接続中": "Connecting",
    "たこ焼きを長押しして開始": "Press and hold the takoyaki to start",
    "PC のマイクになっています": "You're the PC's microphone",
    "PC につないでいます…": "Connecting to the PC…",
    "画面を消しても、ほかのアプリを使っても送り続けます。止めるときはもう一度長押し。":
        "Keeps sending with the screen off or in other apps. Press and hold again to stop.",
    "長押しすると、この iPhone が PC のマイクになります。指でなぞると回ります。": "Press and hold to make this iPhone your PC's microphone. Swipe to spin it.",
    "暗号化・直接接続": "Encrypted, direct connection",
    "往復": "Round trip",
    "PC 側の待ち": "PC buffer",
    "ノイズ抑制": "Noise suppression",
    "周りの雑音を抑えます（停止中に変更）": "Reduces background noise (change while stopped)",
    "開いたら自動で開始": "Start when opened",
    "アプリを開くと、すぐ PC のマイクに": "Becomes the PC's mic as soon as you open the app",
    "PC の音を聞く": "Hear the PC",
    "PC の音をこの iPhone で再生中": "Playing the PC's sound on this iPhone",
    "PC で鳴っている音をこの iPhone で再生": "Play what the PC is playing on this iPhone",
    "iPhone を、PC のマイクに": "Your iPhone, your PC's mic",
    "Windows の音声入力や Zoom など、どのアプリでもこの iPhone で話せます。":
        "Talk through this iPhone in any Windows app — voice typing, Zoom and more.",
    "PC を追加（QR コードを読む）": "Add a PC (scan QR code)",
    "はじめかた": "GETTING STARTED",
    "一": "1",
    "二": "2",
    "三": "3",
    "PC に Takomic を入れる": "Install Takomic on your PC",
    "Windows 版を開くと QR コードが出ます": "The Windows app shows a QR code",
    "QR コードを読む": "Scan the QR code",
    "下のボタンか、iPhone のカメラで": "With the button below or the Camera app",
    "話す": "Talk",
    "たこ焼きを長押しして、PC で音声入力（Win + H）など": "Press and hold the takoyaki, then use voice typing (Win + H) on the PC",
    "PC（または登録済みの iPhone）に出ている QR コードを枠に入れてください":
        "Point at the QR code shown on the PC (or on an iPhone that is already paired)",
    # PC switching
    "つなぐ PC": "PC TO USE",
    "使用中": "In use",
    "つなぐ PC を切り替えます": "Switches to another PC",
    "「%@」の登録を解除": "Remove “%@”",
    "「%@」の登録を解除しますか？": "Remove “%@”?",
    "「%@」に切り替えました": "Switched to “%@”",
    "「%@」の登録を解除しました": "Removed “%@”",
    # InviteSheet
    "別の iPhone を追加（QR を表示）": "Add another iPhone (show QR code)",
    "別の iPhone を追加": "Add Another iPhone",
    "PC から QR コードを受け取っています…": "Getting a QR code from the PC…",
    "新しい iPhone に App Store から Takomic を入れて、「PC を追加」でこの QR コードを読み取ってください。":
        "Install Takomic from the App Store on the new iPhone, tap Add a PC, and scan this QR code.",
    "ペアリング用の QR コード": "Pairing QR code",
    "あと %lld:%@ 有効です（1台だけ追加できます）": "Valid for %lld:%@ (adds one iPhone)",
    "期限が切れました": "This code has expired",
    "新しい iPhone も、PC と同じ Wi-Fi につないでおきます。": "The new iPhone also needs to be on the same Wi-Fi as the PC.",
    "新しい QR コードにする": "New QR code",
    "もう一度": "Try again",
    "この iPhone は PC から登録を解除されています。PC で QR コードを出して、つなぎ直してください。":
        "This iPhone was removed on the PC. Show the QR code on the PC and pair again.",
    "PC の Takomic が古いため、この機能が使えません。PC の Takomic を新しくしてください（0.2.5 以降）。PC のトレイのメニュー「スマホをつなぐ」でも追加できます。":
        "Takomic on the PC is too old for this. Update Takomic on the PC (0.2.5 or later). You can also add a phone from Connect a phone in the PC's tray menu.",
    "PC に届きませんでした。PC の Takomic が動いていて、同じ Wi-Fi につながっているか確かめてください。":
        "Couldn't reach the PC. Check that Takomic is running on the PC and that both are on the same Wi-Fi.",
    "この iPhone ではアプリ内の読み取りが使えません。\n標準のカメラアプリで QR コードを読み取ってください。":
        "In-app scanning isn't available on this iPhone.\nScan the QR code with the Camera app.",
    "QR コードを読み取る": "Scan QR Code",
    "閉じる": "Close",
    # MicStreamer
    "待機中": "Idle",
    "Takomic の QR コードではないようです": "This doesn't look like a Takomic QR code",
    "「%@」とつないでいます…\n「ローカルネットワーク」の許可を求められたら「許可」を押してください":
        "Connecting to “%@”…\nIf asked for Local Network access, tap Allow",
    "PC の鍵が QR コードと一致しませんでした。別の機器に接続した可能性があります。PC で新しい QR コードを出してやり直してください":
        "The PC's key didn't match the QR code — this may be a different device. Show a new QR code on the PC and try again",
    "PC に届きませんでした。同じ Wi-Fi につながっているか、PC の Takomic が動いているか、iPhone の「設定 → プライバシーとセキュリティ → ローカルネットワーク」で Takomic がオンかを確かめてください":
        "Couldn't reach the PC. Check that both are on the same Wi-Fi, that Takomic is running on the PC, and that Takomic is on in Settings → Privacy & Security → Local Network",
    "「%@」とつながりました": "Connected to “%@”",
    "QR コードの期限が切れているか、すでに使われています。PC で新しい QR コードを出してください":
        "This QR code has expired or was already used. Show a new one on the PC",
    "PC との登録を解除しました": "Unpaired from the PC",
    "マイクの使用が許可されていません（設定 → Takomic）": "Microphone access is off (Settings → Takomic)",
    "停止中": "Stopped",
    "マイクが使えません": "The microphone isn't available",
    "マイクを再開できません（他のアプリが使用中かもしれません）": "Can't restart the microphone (another app may be using it)",
    "音を再生できません。しばらくして自動で再試行します": "Can't play sound. Retrying shortly",
    "「%@」に接続中…": "Connecting to “%@”…",
    "PC の音の出力先が CABLE Input です。Windows でスピーカーに戻してください":
        "The PC's output is set to CABLE Input. Switch it back to your speakers in Windows",
    "PC の音を取り込めませんでした": "Couldn't capture the PC's sound",
    "「%@」での登録が解除されています。PC で QR コードを出して、もう一度つないでください":
        "This iPhone was removed on “%@”. Show the QR code on the PC and pair again",
    "別のスマホが送信中です（そちらが止まると自動で切り替わります）":
        "Another phone is sending (switches over automatically when it stops)",
    "PC に再接続しています…": "Reconnecting to the PC…",
    "「%@」を探しています…": "Looking for “%@”…",
    "PC の音を再生中": "Playing the PC's sound",
    "PC に接続中…": "Connecting to the PC…",
    "Takomic のマイクが止まっています": "Takomic's microphone has stopped",
    "タップするとマイクを再開します": "Tap to restart the microphone",
    "他のアプリがマイクを使用中（終わったら自動で再開します）":
        "Another app is using the microphone (resumes automatically when it's done)",
    "他のアプリが音声を使用中（終わったら自動で再開します）":
        "Another app is using audio (resumes automatically when it's done)",
}

INFO_EN = {
    "NSMicrophoneUsageDescription": (
        "話した声を Windows PC のマイクとして送るために使います。",
        "Takomic sends your voice to your Windows PC as its microphone."),
    "NSCameraUsageDescription": (
        "PC に表示された QR コードを読み取って、PC とつなぐために使います。",
        "Takomic scans the QR code shown on your PC to pair with it."),
    "NSLocalNetworkUsageDescription": (
        "同じ Wi-Fi にある PC を見つけて、声を送るために使います。",
        "Takomic finds your PC on the same Wi-Fi and sends your voice to it."),
    "CFBundleDisplayName": ("Takomic", "Takomic"),
}


def unit(v):
    return {"stringUnit": {"state": "translated", "value": v}}


def catalog(strings):
    return {"sourceLanguage": "ja", "strings": strings, "version": "1.0"}


def main():
    loc = {k: {"localizations": {"en": unit(v)}} for k, v in sorted(EN.items())}
    (ROOT / "Localizable.xcstrings").write_text(json.dumps(catalog(loc), ensure_ascii=False, indent=2) + "\n",
                                                encoding="utf-8", newline="\n")
    info = {k: {"extractionState": "manual", "localizations": {"ja": unit(ja), "en": unit(en)}}
            for k, (ja, en) in sorted(INFO_EN.items())}
    (ROOT / "InfoPlist.xcstrings").write_text(json.dumps(catalog(info), ensure_ascii=False, indent=2) + "\n",
                                              encoding="utf-8", newline="\n")
    print(f"Localizable: {len(loc)} strings, InfoPlist: {len(info)} keys")


if __name__ == "__main__":
    main()

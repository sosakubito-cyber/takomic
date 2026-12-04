using System.Globalization;

namespace Takomic.Host;

/// <summary>
/// UI text: Japanese in the code, English on non-Japanese Windows. Keys are the Japanese
/// strings exactly as written in the code; formats use {0}, {1}.
/// </summary>
internal static class L
{
    /// <summary>Windows display language, or TAKOMIC_LANG=ja|en to test the other one.</summary>
    public static bool Japanese { get; } =
        (Environment.GetEnvironmentVariable("TAKOMIC_LANG") is { Length: > 0 } lang
            ? lang
            : CultureInfo.CurrentUICulture.TwoLetterISOLanguageName) == "ja";

    public static string T(string ja) => Japanese || !En.TryGetValue(ja, out var en) ? ja : en;

    public static string F(string jaFormat, params object?[] args) =>
        string.Format(CultureInfo.CurrentCulture, T(jaFormat), args);

    private static readonly Dictionary<string, string> En = new()
    {
        // tray
        ["Windows の起動時に開始"] = "Start with Windows",
        ["スマホをつなぐ（QR コードを表示）"] = "Connect a phone (show QR code)",
        ["つないだスマホ…"] = "Paired phones…",
        ["記録（ログ）を開く"] = "Open log",
        ["VB-CABLE を入れる…"] = "Install VB-CABLE…",
        ["既定のスピーカーを元に戻す"] = "Restore the default speaker",
        ["既定のスピーカー：{0}"] = "Default speaker: {0}",
        ["戻せるスピーカーが見つかりませんでした。"] = "No speaker to restore was found.",
        ["VB-CABLE について（www.vb-cable.com・寄付）"] = "About VB-CABLE (www.vb-cable.com, donations)",
        ["Takomic をアンインストール…"] = "Uninstall Takomic…",
        ["終了"] = "Exit",
        ["「{0}」とつながりました"] = "Connected to “{0}”",
        ["受信を開始できませんでした。記録（ログ）を確認してください。"] = "Couldn't start receiving. Please check the log.",
        ["Windows の既定のスピーカーが「CABLE Input」になっています。このままだと PC の音が聞こえず、マイクに混ざります。"] =
            "Windows' default speaker is \"CABLE Input\". You won't hear the PC, and its sound will mix into the microphone.",
        ["「設定 → システム → サウンド → 出力」でいつものスピーカーを選んでください。"] =
            "Choose your usual speaker in Settings → System → Sound → Output.",
        ["VB-CABLE はすでに入っています。"] = "VB-CABLE is already installed.",
        ["VB-CABLE を入れました。スマホの声が Windows のマイクとして使えます。"] =
            "VB-CABLE is installed. Your phone's voice can now be used as a Windows microphone.",
        ["VB-CABLE が見つかりません"] = "VB-CABLE not found",
        ["音声の出力を準備中…"] = "Preparing audio output…",
        ["受信中：{0}"] = "Receiving: {0}",
        ["接続中（マイクの音は届いていません）：{0}"] = "Connected, no mic audio: {0}",
        ["接続中（無音が届いています）：{0}"] = "Connected, receiving silence: {0}",
        ["待機中（スマホからの接続を待っています）"] = "Waiting for a phone to connect",
        // main window (0.2.6)
        ["Takomic を開く"] = "Open Takomic",
        ["接続中：{0}"] = "Connected: {0}",
        ["スマホを Windows のマイクにする"] = "Use your phone as a Windows microphone",
        ["スマホの Takomic アプリでたこ焼きをタップすると、声が届きはじめます。"] =
            "Tap the takoyaki in the Takomic app on your phone to start sending your voice.",
        ["まずスマホをつなぎます。下の QR コードをスマホで読み取ってください。"] =
            "First, connect your phone: scan the QR code below with it.",
        ["スマホの声を「CABLE Output」へ流しています。"] = "Your phone's voice is going to \"CABLE Output\".",
        ["スマホをつなぐ"] = "Connect a phone",
        ["もう一台つなぐ"] = "Connect another phone",
        ["QR コードを閉じる"] = "Close the QR code",
        ["つないだスマホ"] = "Paired phones",
        ["、"] = ", ",
        ["　ほか {0} 台"] = " and {0} more",
        ["もう一台つなぐ（QR コードを表示）"] = "Connect another phone (show QR code)",
        ["使い方"] = "How to use",
        ["VB-CABLE が入っていません。"] = "VB-CABLE is not installed.",
        ["スマホの声を Windows のマイクとして使うには、無料の仮想オーディオ機器「VB-CABLE」が必要です。"] =
            "To use your phone's voice as a Windows microphone, Takomic needs VB-CABLE, a free virtual audio device.",
        ["Zoom、Teams、Discord など話すアプリのマイク設定で、次を選んでください："] =
            "In the app you talk in (Zoom, Teams, Discord…), choose this as the microphone:",
        ["どのアプリでも使う既定のマイクにするには、Windows のサウンド設定の「入力」で選びます。"] =
            "To make it the default microphone for every app, choose it under \"Input\" in Windows' Sound settings.",
        ["Windows のサウンド設定を開く"] = "Open Windows Sound settings",
        ["たこ焼きをタスク バーに出しておく"] = "Keep the takoyaki on the taskbar",
        ["Windows 11 では、新しいアイコンはタスク バー右下の「^」の中に隠れます。「^」を開き、たこ焼きのアイコンをタスク バーへドラッグすると、いつでも見えるようになります。"] =
            "Windows 11 hides new icons under the \"^\" at the right end of the taskbar. Open \"^\" and drag the takoyaki icon onto the taskbar to keep it in view.",
        ["または「設定 → 個人用設定 → タスク バー → その他のシステム トレイ アイコン」で Takomic をオンにします。"] =
            "Or turn Takomic on in Settings → Personalization → Taskbar → Other system tray icons.",
        ["音を受け取っている間は、たこ焼きから湯気が出ます。左クリックでこの画面、右クリックでメニューが開きます。"] =
            "Steam rises from the takoyaki while your phone's sound is arriving. Left-click it for this window, right-click for the menu.",
        ["タスク バーの設定を開く"] = "Open taskbar settings",
        ["わかりました"] = "Got it",
        // pairing window
        ["Takomic — スマホをつなぐ"] = "Takomic — Connect a phone",
        ["スマホの Takomic アプリで「PC を追加」を押し、\nこの QR コードを読み取ってください。\nスマホと PC は同じ Wi-Fi につないでおきます。"] =
            "In the Takomic app on your phone, tap \"Add a PC\"\nand scan this QR code.\nKeep the phone and the PC on the same Wi-Fi.",
        ["新しい QR コードにする"] = "New QR code",
        ["この QR コードはあと {0}:{1:00} 有効です（1回だけ使えます）"] = "This QR code is valid for {0}:{1:00} more (single use)",
        ["期限が切れました。「新しい QR コードにする」を押してください"] = "Expired. Click \"New QR code\".",
        ["スマホ"] = "Phone",
        // paired phones window
        ["Takomic — つないだスマホ"] = "Takomic — Paired phones",
        ["名前"] = "Name",
        ["つないだ日"] = "Paired",
        ["最後に使った日時"] = "Last used",
        ["選んだスマホの登録を解除"] = "Remove the selected phone",
        ["「{0}」の登録を解除しますか？\nこのスマホからは、もう一度 QR コードを読むまで接続できなくなります。"] =
            "Remove “{0}”?\nThis phone won't be able to connect until it scans a QR code again.",
        // installer
        ["Takomic を新しい版に更新します。よろしいですか？\n（つないだスマホの登録はそのまま残ります）"] =
            "Update Takomic to the new version?\n(Your paired phones are kept.)",
        ["Takomic をこの PC に入れます。\n\n・管理者の権限は不要です\n・スタートメニューに追加し、Windows の起動時に自動で開始します\n・いつでも「設定 → アプリ」から削除できます"] =
            "Install Takomic on this PC.\n\n• No administrator rights needed\n• Adds a Start menu entry and starts with Windows\n• Remove it any time from Settings → Apps",
        ["Takomic のインストール"] = "Install Takomic",
        ["インストールできませんでした：{0}"] = "Couldn't install: {0}",
        ["Takomic をこの PC から削除しますか？\n\nVB-CABLE は他のアプリでも使われていることがあるため、残します。"] =
            "Remove Takomic from this PC?\n\nVB-CABLE is kept, because other apps may use it.",
        ["不要なら「設定 → アプリ」から別に削除できます。"] = " If you don't need it, remove it separately from Settings → Apps.",
        ["Takomic のアンインストール"] = "Uninstall Takomic",
        ["つないだスマホの登録や記録も消しますか？\n（「いいえ」なら、入れ直したときにそのまま使えます）"] =
            "Also delete paired phones and logs?\n(Choose No to keep them for a reinstall.)",
        ["Takomic — スマホを Windows のマイクにする"] = "Takomic — use your phone as a Windows microphone",
        // VB-CABLE setup
        ["ダウンロードしたファイルが想定と違ったため、安全のため中止しました。"] =
            "The downloaded file was not the expected one, so the installation was stopped for safety.",
        ["VB-CABLE を入れられませんでした。"] = "Couldn't install VB-CABLE.",
        ["VB-CABLE は入りましたが、まだ認識されていません。PC を再起動してから Takomic を開いてください。"] =
            "VB-CABLE is installed but not detected yet. Restart the PC, then open Takomic.",
        ["\nVB-CABLE の公式サイトを開いて、手動で入れますか？"] = "\nOpen the official VB-CABLE site to install it manually?",
        ["Windows の既定のマイクを「CABLE Output」（スマホの声）にする"] =
            "Make \"CABLE Output\" (your phone's voice) the default Windows microphone",
        ["Takomic — VB-CABLE を入れる"] = "Takomic — Install VB-CABLE",
        ["スマホの声を Windows の「マイク」として使うには、無料の仮想オーディオ機器「VB-CABLE」が必要です。\n\n"] =
            "To use your phone's voice as a Windows microphone, Takomic needs VB-CABLE, a free virtual audio device.\n\n",
        ["VB-CABLE は VB-Audio Software が作っているソフトで、Takomic とは別の製品です。"] =
            "VB-CABLE is made by VB-Audio Software and is a separate product from Takomic. ",
        ["公式の配布物をそのまま入れます（Windows の確認画面が2回ほど出ます）。\n\n"] =
            "The official package is installed as is (Windows will ask for confirmation about twice).\n\n",
        ["気に入ったら、開発元への寄付をご検討ください。"] = "If you like it, please consider donating to its developer.",
        ["www.vb-cable.com（開発元・寄付）"] = "www.vb-cable.com (developer, donations)",
        ["VB-CABLE を入れる"] = "Install VB-CABLE",
        ["あとで"] = "Later",
    };
}

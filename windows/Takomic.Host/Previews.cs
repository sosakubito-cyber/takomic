#if DEBUG
using System.Drawing.Imaging;

namespace Takomic.Host;

/// <summary>
/// Debug builds only: `Takomic.exe --render-previews &lt;dir&gt;` saves PNGs of the main window in each
/// state, for the owner to look at before anything ships. Needs TAKOMIC_PROFILE (never the real
/// data). The window stays off screen; DrawToBitmap captures its client area. The QR code in the pictures is a
/// dummy (no real address, port, fingerprint or token). TAKOMIC_LANG=ja|en picks the language.
/// </summary>
internal static class Previews
{
    public const string DummyPairUri = "takomic://pair?v=1&n=PREVIEW&t=preview-only-not-a-real-code";

    public static void Render(string dir)
    {
        if (Paths.Profile == null)
        {
            Log.Error("previews: set TAKOMIC_PROFILE so the real data is never touched");
            return;
        }
        Directory.CreateDirectory(dir);
        PairPanel.PreviewUri = DummyPairUri;
        var lang = L.Japanese ? "ja" : "en";
        var store = new PairingStore();
        var identity = HostIdentity.LoadOrCreate();
        const string phone = "iPhone 15 Pro";
        var states = new (string Name, string[] Devices, StatusKind Kind, string Text, bool Tip, bool Qr, bool CableMissing)[]
        {
            ("1_no_phone_qr", Array.Empty<string>(), StatusKind.Waiting, L.T("待機中（スマホからの接続を待っています）"), true, false, false),
            ("2_paired_waiting", new[] { phone }, StatusKind.Waiting, L.T("待機中（スマホからの接続を待っています）"), false, false, false),
            ("3_receiving", new[] { phone }, StatusKind.Receiving, L.F("受信中：{0}", phone), false, false, false),
            ("4_another_phone_qr", new[] { phone }, StatusKind.Waiting, L.T("待機中（スマホからの接続を待っています）"), false, true, false),
            ("5_vbcable_missing", Array.Empty<string>(), StatusKind.Problem, L.T("VB-CABLE が見つかりません"), false, false, true),
        };
        foreach (var s in states)
        {
            using var form = new MainForm(store, identity, () => 53800, () => { }, () => { }, () => { })
            {
                PreviewDevices = s.Devices,
                PreviewTip = s.Tip,
                StartPosition = FormStartPosition.Manual,
                Location = new Point(-20000, -20000),
                ShowInTaskbar = false,
            };
            form.SetStatus(s.Kind, s.Text, s.Kind == StatusKind.Receiving ? phone : null);
            form.SetAudioSetup(s.CableMissing, false);
            form.Show();
            if (s.Qr) form.RequestQr();
            for (var i = 0; i < 8; i++)
            {
                Application.DoEvents();
                Thread.Sleep(60);
            }
            var file = Path.Combine(dir, $"main_{s.Name}_{lang}.png");
            using (var shot = Capture(form))
            {
                shot.Save(file, ImageFormat.Png);
            }
            Log.Info($"previews: wrote {file}");
            form.Hide();
        }
    }

    /// <summary>
    /// The window's client area as the user sees it. (PrintWindow returns black for a window that
    /// is off screen, so the standard title bar is not in the picture.)
    /// </summary>
    private static Bitmap Capture(Form form)
    {
        using var whole = new Bitmap(form.Width, form.Height, PixelFormat.Format24bppRgb);
        form.DrawToBitmap(whole, new Rectangle(Point.Empty, form.Size));
        var client = form.PointToScreen(Point.Empty);
        var origin = new Point(client.X - form.Left, client.Y - form.Top);
        return whole.Clone(new Rectangle(origin, form.ClientSize), PixelFormat.Format24bppRgb);
    }
}
#endif

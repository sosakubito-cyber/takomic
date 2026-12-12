#if DEBUG
using System.Drawing.Imaging;

namespace Takomic.Host;

/// <summary>
/// Debug builds only: `Takomic.exe --render-previews &lt;dir&gt;` saves PNGs of the main window in each
/// state, for the owner to look at before anything ships. Uses only in-memory
/// demo devices. The window stays off screen; DrawToBitmap captures its client area. The QR code in the pictures is a
/// dummy (no real address, port, fingerprint or token). TAKOMIC_LANG=ja|en picks the language.
/// </summary>
internal static class Previews
{
    private const string DummyPairUri = "takomic://pair?v=1&n=PREVIEW&t=preview-only-not-a-real-code";

    public static void Render(string dir)
    {
        Directory.CreateDirectory(dir);
        PairPanel.PreviewUri = DummyPairUri;
        var lang = L.Japanese ? "ja" : "en";
        const string phone = "iPhone 15 Pro";
        RenderState("1_no_phone_qr", tip: true);
        RenderState("2_paired_waiting", paired: true);
        RenderState("3_receiving", paired: true, receiving: true);
        RenderState("4_another_phone_qr", paired: true, qr: true);
        RenderState("5_vbcable_missing", cableMissing: true);

        void RenderState(string name, bool paired = false, bool receiving = false, bool tip = false,
            bool qr = false, bool cableMissing = false)
        {
            var store = new PairingStore(new HostState
            {
                Devices = paired ? [new PairedDevice { Name = phone }] : [],
            });
            using var form = new MainForm(store, "", 53800, () => { }, () => { }, () => { })
            {
                PreviewTip = tip,
                StartPosition = FormStartPosition.Manual,
                Location = new Point(-20000, -20000),
                ShowInTaskbar = false,
            };
            var (kind, text) = TrayApp.Status(cableMissing, !cableMissing, receiving ? phone : null, AudioFlow.Audio);
            form.SetStatus(kind, text);
            form.SetAudioSetup(cableMissing, false);
            form.Show();
            if (qr) form.RequestQr();
            Application.DoEvents();
            var file = Path.Combine(dir, $"main_{name}_{lang}.png");
            using (var shot = Capture(form))
            {
                shot.Save(file, ImageFormat.Png);
            }
            form.Hide();
        }
    }

    /// <summary>
    /// The window's client area as the user sees it. (PrintWindow returns black for a window that
    /// is off screen, so the standard title bar is not in the picture.)
    /// </summary>
    public static Bitmap Capture(Form form)
    {
        using var whole = new Bitmap(form.Width, form.Height, PixelFormat.Format24bppRgb);
        form.DrawToBitmap(whole, new Rectangle(Point.Empty, form.Size));
        var client = form.PointToScreen(Point.Empty);
        var origin = new Point(client.X - form.Left, client.Y - form.Top);
        return whole.Clone(new Rectangle(origin, form.ClientSize), PixelFormat.Format24bppRgb);
    }
}
#endif

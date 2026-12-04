using QRCoder;

namespace Takomic.Host;

/// <summary>Shows the pairing QR code (address, port, certificate fingerprint, one-time token).</summary>
internal sealed class PairForm : Form
{
    private readonly PairingStore _store;
    private readonly HostIdentity _identity;
    private readonly int _port;
    private readonly PictureBox _qr = new() { SizeMode = PictureBoxSizeMode.Zoom, Dock = DockStyle.Fill };
    private readonly Label _status = new() { Dock = DockStyle.Bottom, Height = 56, TextAlign = ContentAlignment.MiddleCenter };
    private readonly System.Windows.Forms.Timer _timer = new() { Interval = 1000 };
    private DateTime _expires;
    private string? _token;

    public PairForm(PairingStore store, HostIdentity identity, int port)
    {
        _store = store;
        _identity = identity;
        _port = port;
        Text = L.T("Takomic — スマホをつなぐ");
        Icon = TrayApp.AppIcon;
        ClientSize = new Size(460, 600);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        BackColor = Color.White;
        Font = new Font("Yu Gothic UI", 10.5f);

        var help = new Label
        {
            Dock = DockStyle.Top,
            Height = 92,
            Padding = new Padding(16, 14, 16, 0),
            Text = L.T("スマホの Takomic アプリで「PC を追加」を押し、\nこの QR コードを読み取ってください。\nスマホと PC は同じ Wi-Fi につないでおきます。"),
        };
        var regen = new Button { Text = L.T("新しい QR コードにする"), Dock = DockStyle.Bottom, Height = 40 };
        regen.Click += (_, _) => Regenerate();
        Controls.Add(_qr);
        Controls.Add(help);
        Controls.Add(_status);
        Controls.Add(regen);
        _timer.Tick += (_, _) => UpdateCountdown();
        _store.Changed += OnStoreChanged;
        FormClosed += (_, _) =>
        {
            _timer.Stop();
            _store.Changed -= OnStoreChanged;
            _store.CancelToken(_token);
        };
        Regenerate();
        _timer.Start();
    }

    private void Regenerate()
    {
        _store.CancelToken(_token);
        _token = _store.NewToken(out _expires);
        var uri = PairUri(_store, _identity, _port, _token);
#if DEBUG
        // Debug builds only: lets tests/fake_phone.py pair without a camera.
        File.WriteAllText(Path.Combine(Paths.LogDir, "pair-uri.debug.txt"), uri);
#endif
        using var gen = new QRCodeGenerator();
        using var data = gen.CreateQrCode(uri, QRCodeGenerator.ECCLevel.M);
        using var png = new PngByteQRCode(data);
        using var ms = new MemoryStream(png.GetGraphic(12));
        _qr.Image?.Dispose();
        _qr.Image = Image.FromStream(ms);
        UpdateCountdown();
    }

    /// <summary>The `takomic://pair` URL in a pairing QR code (docs/protocol.md §3).</summary>
    public static string PairUri(PairingStore store, HostIdentity identity, int port, string token)
    {
        var hosts = string.Join(",", StreamServer.LocalAddresses());
        return "takomic://pair?v=1" +
               $"&id={Uri.EscapeDataString(store.HostId)}" +
               $"&n={Uri.EscapeDataString(Environment.MachineName)}" +
               $"&h={Uri.EscapeDataString(hosts)}" +
               $"&p={port}" +
               $"&fp={identity.Fingerprint}" +
               $"&t={token}";
    }

    private void UpdateCountdown()
    {
        var left = _expires - DateTime.UtcNow;
        _status.Text = left > TimeSpan.Zero
            ? L.F("この QR コードはあと {0}:{1:00} 有効です（1回だけ使えます）", left.Minutes, left.Seconds)
            : L.T("期限が切れました。「新しい QR コードにする」を押してください");
    }

    private void OnStoreChanged()
    {
        // A device just paired with this form's token: close.
        if (IsHandleCreated)
        {
            BeginInvoke(Close);
        }
    }
}

using QRCoder;

namespace Takomic.Host;

/// <summary>
/// The pairing QR code (address, port, certificate fingerprint, one-time token) with its countdown.
/// A token exists only while the panel is shown: <see cref="Start"/> makes one, <see cref="Stop"/>
/// cancels it. Tokens are single use and expire after 5 minutes (PairingStore).
/// </summary>
internal sealed class PairPanel : FlowLayoutPanel
{
    private readonly PairingStore _store;
    private readonly string _fingerprint;
    private readonly int _port;
    private readonly PictureBox _qr = new()
    {
        SizeMode = PictureBoxSizeMode.Zoom,
        BackColor = Color.White,
        Margin = new Padding(0, 8, 0, 6),
    };
    private readonly Label _countdown = Theme.Text("", 9.5f, Theme.KinariDim);
    private readonly System.Windows.Forms.Timer _timer = new() { Interval = 1000 };
    private DateTime _expires;
    private string? _token;

#if DEBUG
    /// <summary>Debug builds only (previews): a dummy URI shown instead of the real one.</summary>
    public static string? PreviewUri { get; set; }
#endif

    public PairPanel(PairingStore store, string fingerprint, int port, int qrSide)
    {
        _store = store;
        _fingerprint = fingerprint;
        _port = port;
        FlowDirection = FlowDirection.TopDown;
        WrapContents = false;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Margin = Padding.Empty;
        BackColor = Color.Transparent;
        _qr.Size = new Size(qrSide, qrSide);
        _qr.Padding = new Padding(qrSide / 24);
        var regen = Theme.Link(L.T("新しい QR コードにする"));
        regen.LinkClicked += (_, _) => Regenerate();
        Controls.Add(_qr);
        Controls.Add(_countdown);
        Controls.Add(regen);
        _timer.Tick += (_, _) => UpdateCountdown();
        Disposed += (_, _) =>
        {
            Stop();
            _timer.Dispose();
            _qr.Image?.Dispose();
        };
    }

    public bool Running => _timer.Enabled;

    public void Start()
    {
        Regenerate();
        _timer.Start();
    }

    public void Stop()
    {
        _timer.Stop();
        _store.CancelToken(_token);
        _token = null;
    }

    private void Regenerate()
    {
        _store.CancelToken(_token);
#if DEBUG
        if (PreviewUri is { } preview)
        {
            _expires = DateTime.UtcNow.AddMinutes(5);
            ShowQr(preview);
            return;
        }
#endif
        _token = _store.NewToken(out _expires);
        var uri = PairUri(_store, _fingerprint, _port, _token);
#if DEBUG
        // Debug builds only: lets tests/fake_phone.py pair without a camera.
        File.WriteAllText(Path.Combine(Paths.LogDir, "pair-uri.debug.txt"), uri);
#endif
        ShowQr(uri);
    }

    private void ShowQr(string uri)
    {
        using var gen = new QRCodeGenerator();
        using var data = gen.CreateQrCode(uri, QRCodeGenerator.ECCLevel.M);
        using var png = new PngByteQRCode(data);
        using var ms = new MemoryStream(png.GetGraphic(12));
        using var image = Image.FromStream(ms);
        _qr.Image?.Dispose();
        _qr.Image = new Bitmap(image);
        UpdateCountdown();
    }

    /// <summary>The `takomic://pair` URL in a pairing QR code (docs/protocol.md §3).</summary>
    public static string PairUri(PairingStore store, string fingerprint, int port, string token)
    {
        var hosts = string.Join(",", StreamServer.LocalAddresses());
        return "takomic://pair?v=1" +
               $"&id={Uri.EscapeDataString(store.HostId)}" +
               $"&n={Uri.EscapeDataString(Environment.MachineName)}" +
               $"&h={Uri.EscapeDataString(hosts)}" +
               $"&p={port}" +
               $"&fp={fingerprint}" +
               $"&t={token}";
    }

    private void UpdateCountdown()
    {
        var left = _expires - DateTime.UtcNow;
        _countdown.Text = left > TimeSpan.Zero
            ? L.F("この QR コードはあと {0}:{1:00} 有効です（1回だけ使えます）", left.Minutes, left.Seconds)
            : L.T("期限が切れました。「新しい QR コードにする」を押してください");
    }
}

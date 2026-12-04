using System.Diagnostics;
using Microsoft.Win32;

namespace Takomic.Host;

internal enum StatusKind { Waiting, Connected, Receiving, Problem }

/// <summary>
/// The Takomic window: status, pairing (QR right here when no phone is paired), how to pick the
/// microphone in other apps, and a one-time tip about the hidden tray icon. Closing it only hides
/// it; Takomic keeps running in the tray.
/// </summary>
internal sealed class MainForm : Form
{
    private readonly PairingStore _store;
    private readonly Func<int> _port;
    private readonly Action _installCable;
    private readonly Action _showDevices;
    private readonly Action _restoreSpeaker;

    private readonly PictureBox _logo = new() { SizeMode = PictureBoxSizeMode.Zoom, Margin = new Padding(0, 0, 12, 0) };
    private readonly Image _logoIdle;
    private readonly Image[] _logoSteam;
    private readonly System.Windows.Forms.Timer _steam = new() { Interval = 250 };
    private int _frame;

    private readonly StatusDot _dot = new();
    private readonly Label _statusText = Theme.Text("", 11.5f, null, FontStyle.Bold);
    private readonly Label _statusDetail = Theme.Text("", 9.5f, Theme.KinariDim);

    private readonly CardPanel _pairCard = new();
    private readonly PairPanel _pairPanel;
    private readonly CardPanel _setupCard = new();
    private readonly CardPanel _tipCard = new() { Edge = Theme.Gold };

    private readonly int _cardWidth;
    private readonly int _fullWidth;
    private readonly int _textWidth;
    private bool _qrRequested;
    private int _lastDeviceCount = -1;
    private StatusKind _kind = StatusKind.Waiting;
    private bool _cableMissing;
    private bool _cableIsDefaultOutput;

#if DEBUG
    /// <summary>Debug builds only (previews): phone names to show instead of the paired ones.</summary>
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public string[]? PreviewDevices { get; set; }
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public bool? PreviewTip { get; set; }
#endif

    public MainForm(PairingStore store, HostIdentity identity, Func<int> port,
        Action installCable, Action showDevices, Action restoreSpeaker)
    {
        _store = store;
        _port = port;
        _installCable = installCable;
        _showDevices = showDevices;
        _restoreSpeaker = restoreSpeaker;

        SuspendLayout();
        Text = "Takomic";
        Icon = TrayApp.AppIcon;
        BackColor = Theme.Indigo;
        ForeColor = Theme.Kinari;
        Font = Theme.Body(10.5f);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.None;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        KeyPreview = true;
        DoubleBuffered = true;

        // Two columns keep the window short enough for a laptop screen at 150 % scaling.
        _cardWidth = S(360);
        _fullWidth = _cardWidth * 2 + S(12);
        _textWidth = _cardWidth - S(36) - 4;

        _logoIdle = TrayApp.LoadImage("header_idle.png");
        _logoSteam = Enumerable.Range(0, 4).Select(i => TrayApp.LoadImage($"header_steam{i}.png")).ToArray();
        _logo.Image = _logoIdle;
        _logo.Size = new Size(S(60), S(60));
        _steam.Tick += (_, _) => _logo.Image = _logoSteam[_frame++ % _logoSteam.Length];

        _pairPanel = new PairPanel(store, identity, port, S(232));

        var root = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            AutoSize = true,
            AutoSizeMode = AutoSizeMode.GrowAndShrink,
            Padding = new Padding(S(20), S(16), S(20), S(8)),
            Margin = Padding.Empty,
            BackColor = Theme.Indigo,
        };
        root.Controls.Add(Header());
        root.Controls.Add(StatusCard());
        var columns = Column(FlowDirection.LeftToRight);
        var left = Column(FlowDirection.TopDown);
        var right = Column(FlowDirection.TopDown);
        _pairCard.Margin = new Padding(0, 0, S(12), S(12));
        left.Controls.Add(_pairCard);
        right.Controls.Add(_setupCard);
        right.Controls.Add(_tipCard);
        columns.Controls.Add(left);
        columns.Controls.Add(right);
        root.Controls.Add(columns);
        var version = Theme.Text("Takomic " + Application.ProductVersion.Split('+')[0], 8.5f, Theme.Idle);
        version.Margin = new Padding(2, 0, 0, S(6));
        root.Controls.Add(version);
        foreach (var card in new[] { _pairCard, _setupCard, _tipCard })
        {
            card.MinimumSize = new Size(_cardWidth, 0);
            card.MaximumSize = new Size(_cardWidth, 0);
        }
        Controls.Add(root);

        _store.Changed += OnStoreChanged;
        FormClosing += (_, e) =>
        {
            if (e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true; // keep running in the tray
                Hide();
            }
        };
        FormClosed += (_, _) => _store.Changed -= OnStoreChanged;
        KeyDown += (_, e) => { if (e.KeyCode == Keys.Escape) Hide(); };
        VisibleChanged += (_, _) =>
        {
            if (Visible)
            {
                RebuildPair();
                RebuildTip();
            }
            else
            {
                _qrRequested = false;
                _pairPanel.Stop(); // no live pairing token while nobody can see the QR code
            }
        };
        BuildSetup();
        ResumeLayout(true);
#if DEBUG
        if (Environment.GetEnvironmentVariable("TAKOMIC_WINDOW_OFFSCREEN") == "1")
        {
            // Tests on a shared desktop: keep the window off the visible screen (PrintWindow still works).
            StartPosition = FormStartPosition.Manual;
            Location = new Point(-20000, -20000);
            ShowInTaskbar = false;
        }
#endif
    }

    private int S(int px) => (int)Math.Round(px * DeviceDpi / 96.0);

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        Theme.TitleBar(Handle);
    }

    // ---------- public API (called on the UI thread by TrayApp) ----------

    /// <summary>Shows the QR code for another phone (tray menu "connect a phone").</summary>
    public void RequestQr()
    {
        _qrRequested = true;
        RebuildPair();
    }

    /// <summary>The server is listening now: a QR code can be made.</summary>
    public void PortReady()
    {
        if (Visible) RebuildPair();
    }

    public void SetStatus(StatusKind kind, string text, string? device)
    {
        _kind = kind;
        _dot.Color = kind switch
        {
            StatusKind.Receiving => Theme.Vermilion,
            StatusKind.Connected => Theme.Gold,
            StatusKind.Problem => Theme.Vermilion,
            _ => Theme.Idle,
        };
        _dot.Hollow = kind == StatusKind.Problem;
        _statusText.Text = text;
        _statusDetail.Text = kind switch
        {
            StatusKind.Waiting when DeviceNames().Count > 0 =>
                L.T("スマホの Takomic アプリでたこ焼きをタップすると、声が届きはじめます。"),
            StatusKind.Waiting => L.T("まずスマホをつなぎます。下の QR コードをスマホで読み取ってください。"),
            StatusKind.Receiving => L.T("スマホの声を「CABLE Output」へ流しています。"),
            _ => "",
        };
        _statusDetail.Visible = _statusDetail.Text.Length > 0;
        if (kind == StatusKind.Receiving)
        {
            if (!_steam.Enabled)
            {
                _frame = 0;
                _logo.Image = _logoSteam[_frame++];
                _steam.Start();
            }
        }
        else
        {
            _steam.Stop();
            _logo.Image = _logoIdle;
        }
    }

    public void SetAudioSetup(bool cableMissing, bool cableIsDefaultOutput)
    {
        if (cableMissing == _cableMissing && cableIsDefaultOutput == _cableIsDefaultOutput) return;
        _cableMissing = cableMissing;
        _cableIsDefaultOutput = cableIsDefaultOutput;
        BuildSetup();
    }

    // ---------- building blocks ----------

    private Control Header()
    {
        var row = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.LeftToRight,
            WrapContents = false,
            AutoSize = true,
            Margin = new Padding(0, 0, 0, S(12)),
            BackColor = Theme.Indigo,
        };
        var titles = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            AutoSize = true,
            Margin = new Padding(0, S(4), 0, 0),
            BackColor = Theme.Indigo,
        };
        var title = new Label
        {
            Text = "Takomic",
            AutoSize = true,
            Font = Theme.Heading(20f),
            ForeColor = Theme.Kinari,
            Margin = Padding.Empty,
        };
        titles.Controls.Add(title);
        titles.Controls.Add(Theme.Text(L.T("スマホを Windows のマイクにする"), 10f, Theme.Gold));
        row.Controls.Add(_logo);
        row.Controls.Add(titles);
        return row;
    }

    private static FlowLayoutPanel Column(FlowDirection direction) => new()
    {
        FlowDirection = direction,
        WrapContents = false,
        AutoSize = true,
        AutoSizeMode = AutoSizeMode.GrowAndShrink,
        Margin = Padding.Empty,
        BackColor = Theme.Indigo,
    };

    private Control StatusCard()
    {
        var card = new CardPanel { MinimumSize = new Size(_fullWidth, 0), MaximumSize = new Size(_fullWidth, 0) };
        var row = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.LeftToRight,
            WrapContents = false,
            AutoSize = true,
            Margin = Padding.Empty,
            BackColor = Theme.Card,
        };
        _dot.Size = new Size(S(14), S(14));
        _dot.Margin = new Padding(0, S(6), S(10), 0);
        var col = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false,
            AutoSize = true,
            Margin = Padding.Empty,
            BackColor = Theme.Card,
        };
        _statusText.MaximumSize = new Size(_fullWidth - S(36) - S(28), 0);
        _statusDetail.MaximumSize = new Size(_fullWidth - S(36) - S(28), 0);
        col.Controls.Add(_statusText);
        col.Controls.Add(_statusDetail);
        row.Controls.Add(_dot);
        row.Controls.Add(col);
        card.Controls.Add(row);
        return card;
    }

    private Label CardHeading(string text) => new()
    {
        Text = text,
        AutoSize = true,
        Font = Theme.Heading(13f),
        ForeColor = Theme.Kinari,
        Margin = new Padding(0, 0, 0, S(6)),
        UseMnemonic = false,
    };

    private Label Wrapped(string text, float size = 10.5f, Color? color = null)
    {
        var l = Theme.Text(text, size, color);
        l.MaximumSize = new Size(_textWidth, 0);
        return l;
    }

    private static FlowLayoutPanel ButtonRow() => new()
    {
        FlowDirection = FlowDirection.LeftToRight,
        WrapContents = true,
        AutoSize = true,
        Margin = new Padding(0, 4, 0, 0),
        BackColor = Theme.Card,
    };

    private IReadOnlyList<string> DeviceNames()
    {
#if DEBUG
        if (PreviewDevices != null) return PreviewDevices;
#endif
        return _store.Devices.OrderByDescending(d => d.PairedAt).Select(d => d.Name).ToList();
    }

    private void OnStoreChanged()
    {
        if (!IsHandleCreated) return;
        BeginInvoke(() =>
        {
            if (_store.Devices.Count > _lastDeviceCount)
            {
                _qrRequested = false; // a phone just paired with the QR code: done
            }
            RebuildPair();
            SetStatus(_kind, _statusText.Text, null);
        });
    }

    /// <summary>Removes a card's contents and frees them; the QR panel is kept for reuse.</summary>
    private void ClearCard(Control card)
    {
        var old = card.Controls.Cast<Control>().Where(c => c != _pairPanel).ToList();
        card.Controls.Clear();
        old.ForEach(c => c.Dispose());
    }

    private void RebuildPair()
    {
        var names = DeviceNames();
        _lastDeviceCount = _store.Devices.Count;
        var showQr = names.Count == 0 || _qrRequested;
        SuspendLayout();
        _pairCard.SuspendLayout();
        ClearCard(_pairCard);
        if (showQr)
        {
            _pairCard.Controls.Add(CardHeading(names.Count == 0 ? L.T("スマホをつなぐ") : L.T("もう一台つなぐ")));
            _pairCard.Controls.Add(Wrapped(
                L.T("スマホの Takomic アプリで「PC を追加」を押し、\nこの QR コードを読み取ってください。\nスマホと PC は同じ Wi-Fi につないでおきます。")));
            _pairCard.Controls.Add(_pairPanel);
            if (names.Count > 0)
            {
                var back = Theme.Link(L.T("QR コードを閉じる"));
                back.LinkClicked += (_, _) =>
                {
                    _qrRequested = false;
                    _pairPanel.Stop();
                    RebuildPair();
                };
                _pairCard.Controls.Add(back);
            }
            if (Visible && !_pairPanel.Running) _pairPanel.Start();
        }
        else
        {
            _pairPanel.Stop();
            _pairCard.Controls.Add(CardHeading(L.T("つないだスマホ")));
            var shown = string.Join(L.T("、"), names.Take(3));
            if (names.Count > 3) shown += L.F("　ほか {0} 台", names.Count - 3);
            _pairCard.Controls.Add(Wrapped(shown, 10.5f, Theme.Gold));
            var buttons = ButtonRow();
            var more = Theme.Button(L.T("もう一台つなぐ（QR コードを表示）"), primary: true);
            more.Click += (_, _) => RequestQr();
            var list = Theme.Button(L.T("つないだスマホ…"), primary: false);
            list.Click += (_, _) => _showDevices();
            buttons.Controls.Add(more);
            buttons.Controls.Add(list);
            _pairCard.Controls.Add(buttons);
        }
        _pairCard.ResumeLayout(true);
        ResumeLayout(true);
    }

    private void BuildSetup()
    {
        _setupCard.SuspendLayout();
        ClearCard(_setupCard);
        _setupCard.Controls.Add(CardHeading(L.T("使い方")));
        var buttons = ButtonRow();
        if (_cableMissing)
        {
            _setupCard.Edge = Theme.Vermilion;
            _setupCard.Controls.Add(Wrapped(L.T("VB-CABLE が入っていません。"), 10.5f, Theme.Vermilion));
            _setupCard.Controls.Add(Wrapped(L.T("スマホの声を Windows のマイクとして使うには、無料の仮想オーディオ機器「VB-CABLE」が必要です。")));
            var install = Theme.Button(L.T("VB-CABLE を入れる…"), primary: true);
            install.Click += (_, _) => _installCable();
            buttons.Controls.Add(install);
        }
        else
        {
            _setupCard.Edge = Theme.CardEdge;
            _setupCard.Controls.Add(Wrapped(L.T("Zoom、Teams、Discord など話すアプリのマイク設定で、次を選んでください：")));
            var device = Wrapped("CABLE Output (VB-Audio Virtual Cable)", 11f, Theme.Gold);
            device.Font = Theme.Body(11f, FontStyle.Bold);
            device.Margin = new Padding(S(8), S(4), 0, S(4));
            _setupCard.Controls.Add(device);
            _setupCard.Controls.Add(Wrapped(L.T("どのアプリでも使う既定のマイクにするには、Windows のサウンド設定の「入力」で選びます。"), 9.5f, Theme.KinariDim));
            var sound = Theme.Button(L.T("Windows のサウンド設定を開く"), primary: false);
            sound.Click += (_, _) => Open("ms-settings:sound");
            buttons.Controls.Add(sound);
            if (_cableIsDefaultOutput)
            {
                _setupCard.Controls.Add(Wrapped(
                    L.T("Windows の既定のスピーカーが「CABLE Input」になっています。このままだと PC の音が聞こえず、マイクに混ざります。"),
                    10f, Theme.Vermilion));
                var restore = Theme.Button(L.T("既定のスピーカーを元に戻す"), primary: true);
                restore.Click += (_, _) => _restoreSpeaker();
                buttons.Controls.Add(restore);
            }
        }
        _setupCard.Controls.Add(buttons);
        _setupCard.ResumeLayout(true);
        _setupCard.Invalidate();
    }

    // ---------- one-time tip: the tray icon hides under ^ on Windows 11 ----------

    private static string TipDismissedFile => Path.Combine(Paths.DataDir, "tray-tip-dismissed");

    private void RebuildTip()
    {
        var show = !File.Exists(TipDismissedFile) && !TrayIconPromoted();
#if DEBUG
        if (PreviewTip is { } forced) show = forced;
#endif
        _tipCard.Visible = show;
        if (!show || _tipCard.Controls.Count > 0) return;
        _tipCard.SuspendLayout();
        _tipCard.Controls.Add(CardHeading(L.T("たこ焼きをタスク バーに出しておく")));
        _tipCard.Controls.Add(Wrapped(L.T("Windows 11 では、新しいアイコンはタスク バー右下の「^」の中に隠れます。「^」を開き、たこ焼きのアイコンをタスク バーへドラッグすると、いつでも見えるようになります。")));
        _tipCard.Controls.Add(Wrapped(L.T("または「設定 → 個人用設定 → タスク バー → その他のシステム トレイ アイコン」で Takomic をオンにします。"), 9.5f, Theme.KinariDim));
        _tipCard.Controls.Add(Wrapped(L.T("音を受け取っている間は、たこ焼きから湯気が出ます。左クリックでこの画面、右クリックでメニューが開きます。"), 9.5f, Theme.KinariDim));
        var buttons = ButtonRow();
        var settings = Theme.Button(L.T("タスク バーの設定を開く"), primary: false);
        settings.Click += (_, _) => Open("ms-settings:taskbar");
        var ok = Theme.Button(L.T("わかりました"), primary: true);
        ok.Click += (_, _) =>
        {
            try { File.WriteAllText(TipDismissedFile, DateTime.Now.ToString("O")); } catch { }
            _tipCard.Visible = false;
        };
        buttons.Controls.Add(ok);
        buttons.Controls.Add(settings);
        _tipCard.Controls.Add(buttons);
        _tipCard.ResumeLayout(true);
    }

    /// <summary>
    /// Reads (never writes) Windows 11's per-icon tray settings: true when the user has already
    /// put this exe's icon on the taskbar.
    /// </summary>
    private static bool TrayIconPromoted()
    {
        try
        {
            using var root = Registry.CurrentUser.OpenSubKey(@"Control Panel\NotifyIconSettings");
            if (root == null) return false;
            var exe = Environment.ProcessPath ?? "";
            var tail = Path.Combine(Path.GetFileName(Path.GetDirectoryName(exe)) ?? "", Path.GetFileName(exe));
            foreach (var name in root.GetSubKeyNames())
            {
                using var k = root.OpenSubKey(name);
                if (k?.GetValue("ExecutablePath") is not string path) continue;
                var same = string.Equals(path, exe, StringComparison.OrdinalIgnoreCase) ||
                           path.EndsWith("\\" + tail, StringComparison.OrdinalIgnoreCase);
                if (same && k.GetValue("IsPromoted") is int promoted && promoted == 1) return true;
            }
        }
        catch
        {
            // not Windows 11, or the key is not readable: show the tip
        }
        return false;
    }

    private static void Open(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); } catch { }
    }

    /// <summary>A small round status light.</summary>
    private sealed class StatusDot : Control
    {
        private Color _color = Theme.Idle;
        private bool _hollow;

        public StatusDot()
        {
            SetStyle(ControlStyles.SupportsTransparentBackColor | ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint, true);
            BackColor = Theme.Card;
        }

        [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public Color Color { get => _color; set { _color = value; Invalidate(); } }
        [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public bool Hollow { get => _hollow; set { _hollow = value; Invalidate(); } }

        protected override void OnPaint(PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            var r = new RectangleF(1, 1, Width - 3, Height - 3);
            if (_hollow)
            {
                using var pen = new Pen(_color, Math.Max(2f, Width / 6f));
                e.Graphics.DrawEllipse(pen, RectangleF.Inflate(r, -1, -1));
            }
            else
            {
                using var b = new SolidBrush(_color);
                e.Graphics.FillEllipse(b, r);
            }
        }
    }
}

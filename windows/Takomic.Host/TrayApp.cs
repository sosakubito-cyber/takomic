using System.Diagnostics;

namespace Takomic.Host;

/// <summary>Tray icon, menus and the watchdog that keeps audio output and mDNS alive.</summary>
internal sealed class TrayApp : ApplicationContext
{
    public static readonly Icon AppIcon = LoadIcon();

    private readonly NotifyIcon _tray;
    private readonly HostIdentity _identity;
    private readonly PairingStore _store;
    private readonly AudioSink _audio = new();
    private readonly StreamServer _server;
    private readonly Mdns _mdns = new();
    private readonly System.Windows.Forms.Timer _watchdog = new() { Interval = 5000 };
    private readonly ToolStripMenuItem _statusItem = new() { Enabled = false };
    private readonly ToolStripMenuItem _autostartItem = new(L.T("Windows の起動時に開始")) { CheckOnClick = true };
    private readonly SynchronizationContext _ui;
    private readonly bool _atSignIn;
    private readonly Icon _trayIdle;
    private readonly Icon[] _traySteam;
    private readonly System.Windows.Forms.Timer _steam = new() { Interval = 250 }; // 4 fps
    private int _steamFrame;
    private MainForm? _main;
    private bool? _pendingShowQr;
    private DevicesForm? _devicesForm;

    public TrayApp(bool atSignIn)
    {
        _ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
        _atSignIn = atSignIn;
        _trayIdle = LoadTrayIcon("tray_idle.ico");
        _traySteam = Enumerable.Range(0, 4).Select(i => LoadTrayIcon($"tray_steam{i}.ico")).ToArray();
        _steam.Tick += (_, _) =>
        {
            _steamFrame = (_steamFrame + 1) % _traySteam.Length;
            _tray!.Icon = _traySteam[_steamFrame];
            if (_main is { Visible: true }) _main.SetSteamFrame(_steamFrame);
        };
        _identity = HostIdentity.LoadOrCreate();
        _store = new PairingStore();
        _server = new StreamServer(_audio);

        var menu = new ContextMenuStrip();
        menu.Items.Add(_statusItem);
        menu.Items.Add(new ToolStripSeparator());
        var open = new ToolStripMenuItem(L.T("Takomic を開く"), null, (_, _) => ShowMain());
        open.Font = new Font(open.Font, FontStyle.Bold);
        menu.Items.Add(open);
        menu.Items.Add(L.T("スマホをつなぐ（QR コードを表示）"), null, (_, _) => ShowMain(qr: true));
        menu.Items.Add(L.T("つないだスマホ…"), null, (_, _) => ShowDevices());
        menu.Items.Add(new ToolStripSeparator());
        _autostartItem.Checked = Autostart.IsEnabled();
        _autostartItem.CheckedChanged += (_, _) => Autostart.Set(_autostartItem.Checked, Environment.ProcessPath!);
        menu.Items.Add(_autostartItem);
        menu.Items.Add(L.T("記録（ログ）を開く"), null, (_, _) => OpenUrl(Paths.LogFile));
        menu.Items.Add(L.T("VB-CABLE を入れる…"), null, async (_, _) => await InstallCableAsync());
        menu.Items.Add(L.T("既定のスピーカーを元に戻す"), null, (_, _) => RestoreSpeaker());
        menu.Items.Add(L.T("VB-CABLE について（www.vb-cable.com・寄付）"), null, (_, _) => OpenUrl("https://vb-cable.com/"));
        menu.Items.Add(L.T("Takomic をアンインストール…"), null, (_, _) => Installer.Uninstall(this));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(L.T("終了"), null, (_, _) => ExitThread());

        _tray = new NotifyIcon { Icon = _trayIdle, Text = "Takomic", ContextMenuStrip = menu, Visible = true };
        _tray.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left) ShowMain(); // right click keeps the menu
        };

        _audio.StateChanged += () => Post(UpdateStatus);
        _server.StateChanged += () => Post(UpdateStatus);
        _server.Paired += name => Post(() =>
            _tray.ShowBalloonTip(3000, "Takomic", L.F("「{0}」とつながりました", name), ToolTipIcon.Info));

        _watchdog.Tick += (_, _) => _audio.Ensure();
        _ = StartAsync();
    }

    private async Task StartAsync()
    {
        _audio.Ensure();
        try
        {
            await _server.StartAsync(_identity, _store);
            if (Paths.Profile == null)
            {
                _mdns.Register(_store.HostId, _server.Port);
            }
        }
        catch (Exception e)
        {
            Log.Error($"server failed to start: {e}");
            _tray.ShowBalloonTip(5000, "Takomic", L.T("受信を開始できませんでした。記録（ログ）を確認してください。"), ToolTipIcon.Error);
        }
        _watchdog.Start();
        UpdateStatus();
        if (_pendingShowQr is bool qr)
        {
            ShowMain(qr);
        }
        if (!VbCableSetup.IsInstalled())
        {
            await InstallCableAsync();
        }
        else if (AudioDefaults.IsCableInputDefaultOutput())
        {
            _tray.ShowBalloonTip(6000, "Takomic",
                L.T("Windows の既定のスピーカーが「CABLE Input」になっています。このままだと PC の音が聞こえず、マイクに混ざります。") +
                L.T("「設定 → システム → サウンド → 出力」でいつものスピーカーを選んでください。"), ToolTipIcon.Warning);
        }
        if (!_atSignIn || _store.DeviceCount == 0)
        {
            // Started from the Start menu or desktop: open the window. At sign-in stay in the tray,
            // except on first run (no phone yet), which goes straight to pairing.
            ShowMain();
        }
    }

    private async Task InstallCableAsync()
    {
        if (VbCableSetup.IsInstalled())
        {
            MessageBox.Show(L.T("VB-CABLE はすでに入っています。"), "Takomic", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        if (await VbCableSetup.RunAsync(null))
        {
            _audio.Ensure();
            _tray.ShowBalloonTip(4000, "Takomic", L.T("VB-CABLE を入れました。スマホの声が Windows のマイクとして使えます。"), ToolTipIcon.Info);
        }
        UpdateStatus();
    }

    /// <summary>Called when the user starts Takomic again while it is already running.</summary>
    public void BringToFront() => Post(() => ShowMain());

    internal static (StatusKind Kind, string Text) Status(bool missing, bool ready, string? phone, AudioFlow flow)
    {
        if (missing) return (StatusKind.Problem, L.T("VB-CABLE が見つかりません"));
        if (!ready) return (StatusKind.Problem, L.T("音声の出力を準備中…"));
        if (phone == null) return (StatusKind.Waiting, L.T("待機中（スマホからの接続を待っています）"));
        return flow switch
        {
            AudioFlow.PingsOnly => (StatusKind.Connected, L.F("接続中（マイクの音は届いていません）：{0}", phone)),
            AudioFlow.Zeros => (StatusKind.Connected, L.F("接続中（無音が届いています）：{0}", phone)),
            // Show steam from the first frame, even before the first ping.
            AudioFlow.Unknown or AudioFlow.Audio => (StatusKind.Receiving, L.F("受信中：{0}", phone)),
            _ => throw new ArgumentOutOfRangeException(nameof(flow)),
        };
    }

    private void UpdateStatus()
    {
        var (phone, flow) = _server.Active;
        var (kind, text) = Status(_audio.CableMissing, _audio.IsReady, phone, flow);
        _statusItem.Text = text;
        var tip = "Takomic — " + text;
        _tray.Text = tip[..Math.Min(63, tip.Length)];
        var receiving = kind == StatusKind.Receiving;
        if (_steam.Enabled != receiving)
        {
            _steamFrame = 0;
            _tray.Icon = receiving ? _traySteam[0] : _trayIdle;
            _steam.Enabled = receiving;
#if DEBUG
            Log.Info(receiving ? "tray: steam on" : "tray: steam off");
#endif
        }
        if (_main is { IsDisposed: false })
        {
            _main.SetStatus(kind, text, _steamFrame);
            _main.SetAudioSetup(_audio.CableMissing, _main.Visible && AudioDefaults.IsCableInputDefaultOutput());
#if DEBUG
            // Tests: TAKOMIC_SNAPSHOT_DIR saves the live window after each status change.
            if (Environment.GetEnvironmentVariable("TAKOMIC_SNAPSHOT_DIR") is { Length: > 0 } dir && _main.Visible)
            {
                var file = Path.Combine(dir, $"live_{DateTime.Now:HHmmss}_{kind}_{(L.Japanese ? "ja" : "en")}.png");
                _main.BeginInvoke(() =>
                {
                    using var shot = Previews.Capture(_main);
                    shot.Save(file, System.Drawing.Imaging.ImageFormat.Png);
                });
            }
#endif
        }
    }

    /// <summary>Opens (or brings forward) the main window; <paramref name="qr"/> also shows a pairing QR code.</summary>
    private void ShowMain(bool qr = false)
    {
        if (_server.Port == 0)
        {
            _pendingShowQr = qr || _pendingShowQr == true; // still starting: open once the server listens
            return;
        }
        _pendingShowQr = null;
        if (_main is not { IsDisposed: false })
        {
            _main = new MainForm(_store, _identity.Fingerprint, _server.Port,
                () => _ = InstallCableAsync(), ShowDevices, RestoreSpeaker);
            _main.Activated += (_, _) => UpdateStatus();
        }
        UpdateStatus();
        if (!_main.Visible)
        {
            _main.Show();
            Log.Info("window shown");
        }
        if (_main.WindowState == FormWindowState.Minimized) _main.WindowState = FormWindowState.Normal;
        if (qr) _main.RequestQr();
        _main.Activate();
    }

    private void RestoreSpeaker()
    {
        var msg = AudioDefaults.RestoreRealSpeaker()
            ? L.F("既定のスピーカー：{0}", AudioDefaults.DefaultName(NAudio.CoreAudioApi.DataFlow.Render))
            : L.T("戻せるスピーカーが見つかりませんでした。");
        _tray.ShowBalloonTip(3000, "Takomic", msg, ToolTipIcon.Info);
        UpdateStatus();
    }

    private void ShowDevices()
    {
        if (_devicesForm is { IsDisposed: false })
        {
            _devicesForm.Activate();
            return;
        }
        _devicesForm = new DevicesForm(_store);
        _devicesForm.Show();
    }

    internal static void OpenUrl(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); } catch { }
    }

    private void Post(Action a) => _ui.Post(_ => a(), null);

    protected override void ExitThreadCore()
    {
        _watchdog.Stop();
        _steam.Stop();
        _tray.Visible = false;
        _mdns.Dispose();
        _server.DisposeAsync().AsTask().Wait(3000);
        _audio.Dispose();
        _tray.Dispose();
        Log.Info("exited");
        base.ExitThreadCore();
    }

    /// <summary>A tray frame from tray/*.ico at the taskbar's small-icon size (16, 20, 24 or 32 px).</summary>
    private static Icon LoadTrayIcon(string name)
    {
        using var s = typeof(TrayApp).Assembly.GetManifestResourceStream("Takomic.Host.tray." + name);
        return s != null ? new Icon(s, SystemInformation.SmallIconSize) : AppIcon;
    }

    /// <summary>A picture from tray/*.png (the main window's takoyaki).</summary>
    public static Image LoadImage(string name)
    {
        using var s = typeof(TrayApp).Assembly.GetManifestResourceStream("Takomic.Host.tray." + name);
        if (s == null) return AppIcon.ToBitmap();
        using var img = Image.FromStream(s);
        return new Bitmap(img); // detach from the stream
    }

    private static Icon LoadIcon()
    {
        using var s = typeof(TrayApp).Assembly.GetManifestResourceStream("Takomic.Host.takomic.ico");
        return s != null ? new Icon(s) : SystemIcons.Application;
    }
}

using System.Diagnostics;
using Microsoft.Win32;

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
    private PairForm? _pairForm;
    private DevicesForm? _devicesForm;

    public TrayApp()
    {
        _ui = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
        _identity = HostIdentity.LoadOrCreate();
        _store = new PairingStore();
        _server = new StreamServer(_identity, _store, _audio);

        var menu = new ContextMenuStrip();
        menu.Items.Add(_statusItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(L.T("スマホをつなぐ（QR コードを表示）"), null, (_, _) => ShowPair());
        menu.Items.Add(L.T("つないだスマホ…"), null, (_, _) => ShowDevices());
        menu.Items.Add(new ToolStripSeparator());
        _autostartItem.Checked = IsAutostart();
        _autostartItem.CheckedChanged += (_, _) => SetAutostart(_autostartItem.Checked);
        menu.Items.Add(_autostartItem);
        menu.Items.Add(L.T("記録（ログ）を開く"), null, (_, _) => OpenLog());
        menu.Items.Add(L.T("VB-CABLE を入れる…"), null, async (_, _) => await InstallCableAsync());
        menu.Items.Add(L.T("既定のスピーカーを元に戻す"), null, (_, _) =>
        {
            var msg = AudioDefaults.RestoreRealSpeaker()
                ? L.F("既定のスピーカー：{0}", AudioDefaults.DefaultName(NAudio.CoreAudioApi.DataFlow.Render))
                : L.T("戻せるスピーカーが見つかりませんでした。");
            _tray.ShowBalloonTip(3000, "Takomic", msg, ToolTipIcon.Info);
        });
        menu.Items.Add(L.T("VB-CABLE について（www.vb-cable.com・寄付）"), null, (_, _) => OpenUrl("https://vb-cable.com/"));
        menu.Items.Add(L.T("Takomic をアンインストール…"), null, (_, _) => Installer.Uninstall(this));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(L.T("終了"), null, (_, _) => ExitThread());

        _tray = new NotifyIcon { Icon = AppIcon, Text = "Takomic", ContextMenuStrip = menu, Visible = true };
        _tray.DoubleClick += (_, _) => ShowPair();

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
            await _server.StartAsync();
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
        if (_store.Devices.Count == 0)
        {
            ShowPair(); // first run: go straight to pairing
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
    public void BringToFront() => Post(ShowPair);

    private void UpdateStatus()
    {
        string text;
        if (_audio.CableMissing)
        {
            text = L.T("VB-CABLE が見つかりません");
        }
        else if (!_audio.IsReady)
        {
            text = L.T("音声の出力を準備中…");
        }
        else if (_server.ActiveDevice is { } dev)
        {
            text = _server.ActiveFlow switch
            {
                AudioFlow.PingsOnly => L.F("接続中（マイクの音は届いていません）：{0}", dev),
                AudioFlow.Zeros => L.F("接続中（無音が届いています）：{0}", dev),
                _ => L.F("受信中：{0}", dev),
            };
        }
        else
        {
            text = L.T("待機中（スマホからの接続を待っています）");
        }
        _statusItem.Text = text;
        _tray.Text = ("Takomic — " + text)[..Math.Min(63, ("Takomic — " + text).Length)];
    }

    private void ShowPair()
    {
        if (_server.Port == 0) return;
        if (_pairForm is { IsDisposed: false })
        {
            _pairForm.Activate();
            return;
        }
        _pairForm = new PairForm(_store, _identity, _server.Port);
        _pairForm.Show();
        _pairForm.Activate();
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

    private static bool IsAutostart() => Autostart.IsEnabled();

    private static void SetAutostart(bool on) => Autostart.Set(on, Environment.ProcessPath!);

    private static void OpenLog() => OpenUrl(Paths.LogFile);

    private static void OpenUrl(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); } catch { }
    }

    private void Post(Action a) => _ui.Post(_ => a(), null);

    protected override void ExitThreadCore()
    {
        _watchdog.Stop();
        _tray.Visible = false;
        _mdns.Dispose();
        _server.DisposeAsync().AsTask().Wait(3000);
        _audio.Dispose();
        _tray.Dispose();
        Log.Info("exited");
        base.ExitThreadCore();
    }

    private static Icon LoadIcon()
    {
        using var s = typeof(TrayApp).Assembly.GetManifestResourceStream("Takomic.Host.takomic.ico");
        return s != null ? new Icon(s) : SystemIcons.Application;
    }
}

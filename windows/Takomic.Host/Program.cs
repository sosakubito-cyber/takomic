namespace Takomic.Host;

internal static class Program
{
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(int processId);

    private static readonly string ShowEventName = @"Local\Takomic.Host.Show" + Paths.Profile;

    [STAThread]
    private static void Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
        Application.ThreadException += (_, e) => Log.Error($"UI exception: {e.Exception}");
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Error($"fatal: {e.ExceptionObject}");

        if (args.Contains("--selftest-audio"))
        {
            // Re-applies the current default speaker through IPolicyConfig (no visible change)
            // to prove the default-device code works on this PC. Result goes to host.log.
            var snap = AudioDefaults.Take();
            Log.Info($"selftest: render={AudioDefaults.DefaultName(NAudio.CoreAudioApi.DataFlow.Render)}, " +
                     $"capture={AudioDefaults.DefaultName(NAudio.CoreAudioApi.DataFlow.Capture)}, " +
                     $"cable installed={VbCableSetup.IsInstalled()}, cable is default output={AudioDefaults.IsCableInputDefaultOutput()}");
            var ok = snap.Render != null && AudioDefaults.SetDefault(snap.Render);
            Log.Info($"selftest: SetDefault(current render) -> {ok}");
            return;
        }

        if (args.Contains("--selftest-cable-download"))
        {
            // Downloads and verifies the VB-CABLE package exactly like a real install,
            // but does not run its installer. Result goes to host.log.
            var ok = VbCableSetup.VerifyDownloadAsync().GetAwaiter().GetResult();
            Log.Info($"selftest: VB-CABLE download+hash+signature -> {ok}");
            return;
        }

        if (args.Contains("--fix-speaker"))
        {
            AudioDefaults.RestoreRealSpeaker();
            return;
        }

#if DEBUG
        if (args.Length >= 2 && args[0] == "--render-previews")
        {
            // Debug builds only: saves PNGs of the main window in its states (owner previews).
            Previews.Render(args[1]);
            return;
        }
        if (args.Length >= 2 && args[0] == "--selftest-shortcut")
        {
            // Debug builds only: makes the installer's shortcut in a given folder (not the Desktop).
            var lnk = Path.Combine(args[1], "Takomic.lnk");
            Installer.CreateShortcut(lnk, Environment.ProcessPath!);
            Log.Info($"selftest: shortcut {lnk} -> ours={Installer.IsOurShortcut(lnk, Environment.ProcessPath)}");
            return;
        }
#endif

        if (args.Contains("--uninstall"))
        {
            // Stop the running installed instance first so its files can be removed.
            Installer.StopInstalledInstances();
            Installer.Uninstall(null);
            return;
        }

        if (Installer.OfferInstall())
        {
            return; // installed copy was launched (or the user cancelled)
        }

        using var single = new Mutex(true, @"Local\Takomic.Host" + Paths.Profile, out var first);
        if (!first)
        {
            if (args.Contains(Autostart.Arg))
            {
                return; // the other sign-in path (task or Run entry) already started Takomic
            }
            // Already running: ask it to open its window instead of starting twice. This process was
            // started by the user, so it may hand the foreground to the running one.
            AllowSetForegroundWindow(-1); // ASFW_ANY
            try
            {
                using var ev = EventWaitHandle.OpenExisting(ShowEventName);
                ev.Set();
            }
            catch
            {
                // older instance without the event
            }
            return;
        }

        Log.Info($"starting Takomic {Application.ProductVersion}{(args.Contains(Autostart.Arg) ? " (at sign-in)" : "")}");
        if (Installer.IsRunningInstalled)
        {
            Autostart.Repair(Installer.InstalledExe);
        }
        using var show = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName);
        var app = new TrayApp(atSignIn: args.Contains(Autostart.Arg));
        var listener = new Thread(() =>
        {
            while (show.WaitOne())
            {
                app.BringToFront();
            }
        }) { IsBackground = true };
        listener.Start();
        Application.Run(app);
    }
}

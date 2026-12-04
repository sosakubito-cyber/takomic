using System.Diagnostics;
using Microsoft.Win32;

namespace Takomic.Host;

/// <summary>
/// Per-user install without administrator rights: the single Takomic.exe copies itself to
/// %LOCALAPPDATA%\Programs\Takomic, adds a Start menu shortcut, an "Apps" uninstall entry
/// and the logon autostart. Uninstall reverses all of it.
/// </summary>
internal static class Installer
{
    /// <summary>"Takomic", or "Takomic-&lt;profile&gt;" for isolated test installs (TAKOMIC_PROFILE).</summary>
    public static string AppName { get; } = Paths.Profile == null ? "Takomic" : $"Takomic-{Paths.Profile}";
    private static string UninstallKey => @"Software\Microsoft\Windows\CurrentVersion\Uninstall\" + AppName;
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public static string InstallDir { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", AppName);
    public static string InstalledExe => Path.Combine(InstallDir, "Takomic.exe");
    private static string StartMenuLink => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.Programs), AppName + ".lnk");
    private static string DesktopLink => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), AppName + ".lnk");
    /// <summary>Set in the "Apps" entry once a desktop shortcut was made, so updates don't bring back one the user deleted.</summary>
    private const string DesktopLinkMadeValue = "TakomicDesktopShortcut";

    public static bool IsRunningInstalled =>
        string.Equals(Path.GetFullPath(Environment.ProcessPath ?? ""), Path.GetFullPath(InstalledExe),
            StringComparison.OrdinalIgnoreCase);

    /// <summary>Stops other running copies of the installed exe (never other installs).</summary>
    public static void StopInstalledInstances()
    {
        foreach (var p in Process.GetProcessesByName("Takomic").Where(p => p.Id != Environment.ProcessId))
        {
            try
            {
                if (string.Equals(p.MainModule?.FileName, InstalledExe, StringComparison.OrdinalIgnoreCase))
                {
                    p.Kill();
                    p.WaitForExit(3000);
                }
            }
            catch
            {
                // access denied / already exited
            }
        }
    }

    /// <summary>
    /// If started from somewhere else (e.g. Downloads), offer to install and relaunch the
    /// installed copy. Returns true when the current process should exit.
    /// </summary>
    public static bool OfferInstall()
    {
        if (IsRunningInstalled || Debugger.IsAttached ||
            Environment.GetCommandLineArgs().Contains("--portable"))
        {
            return false;
        }
        var src = Environment.ProcessPath!;
        if (Path.GetDirectoryName(src)!.Contains(Path.Combine("bin", "Debug"), StringComparison.OrdinalIgnoreCase))
        {
            return false; // developer build
        }
        var upgrading = File.Exists(InstalledExe);
        var silent = Environment.GetCommandLineArgs().Contains("--install"); // e.g. winget / updates
        var r = silent ? DialogResult.OK : MessageBox.Show(
            upgrading
                ? "Takomic を新しい版に更新します。よろしいですか？\n（つないだスマホの登録はそのまま残ります）"
                : "Takomic をこの PC に入れます。\n\n・管理者の権限は不要です\n・スタートメニューに追加し、Windows の起動時に自動で開始します\n・いつでも「設定 → アプリ」から削除できます",
            "Takomic のインストール", MessageBoxButtons.OKCancel, MessageBoxIcon.Information);
        if (r != DialogResult.OK)
        {
            return true;
        }
        try
        {
            StopInstalledInstances();
            RemoveLegacyKoemic();
            Directory.CreateDirectory(InstallDir);
            // Remove files left by older multi-file builds; keep nothing but the single exe.
            foreach (var f in Directory.GetFiles(InstallDir))
            {
                try { File.Delete(f); } catch { }
            }
            foreach (var d in Directory.GetDirectories(InstallDir))
            {
                try { Directory.Delete(d, true); } catch { }
            }
            File.Copy(src, InstalledExe, overwrite: true);
            CreateShortcut(StartMenuLink, InstalledExe);
            Autostart.Set(true, InstalledExe);
            using (var k = Registry.CurrentUser.CreateSubKey(UninstallKey))
            {
                // Desktop shortcut: on a new install, and once for installs from before 0.2.6.
                if (k.GetValue(DesktopLinkMadeValue) == null)
                {
                    try
                    {
                        CreateShortcut(DesktopLink, InstalledExe);
                        k.SetValue(DesktopLinkMadeValue, 1, RegistryValueKind.DWord);
                    }
                    catch (Exception ex)
                    {
                        Log.Warn($"desktop shortcut not made: {ex.Message}");
                    }
                }
                var v = Application.ProductVersion.Split('+')[0];
                k.SetValue("DisplayName", AppName);
                k.SetValue("DisplayVersion", v);
                k.SetValue("Publisher", "Takomic contributors");
                k.SetValue("DisplayIcon", InstalledExe);
                k.SetValue("InstallLocation", InstallDir);
                k.SetValue("UninstallString", $"\"{InstalledExe}\" --uninstall");
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                k.SetValue("EstimatedSize", (int)(new FileInfo(InstalledExe).Length / 1024), RegistryValueKind.DWord);
            }
            Log.Info($"installed to {InstallDir}");
            Process.Start(new ProcessStartInfo(InstalledExe) { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            Log.Error($"install failed: {ex}");
            MessageBox.Show(L.F("インストールできませんでした：{0}", ex.Message), "Takomic", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        return true;
    }

    public static void Uninstall(TrayApp? running)
    {
        // --quiet: no questions, remove everything (winget / scripted tests).
        var quiet = Environment.GetCommandLineArgs().Contains("--quiet");
        var r = quiet ? DialogResult.OK : MessageBox.Show(
            L.T("Takomic をこの PC から削除しますか？\n\nVB-CABLE は他のアプリでも使われていることがあるため、残します。") +
            L.T("不要なら「設定 → アプリ」から別に削除できます。"),
            L.T("Takomic のアンインストール"), MessageBoxButtons.OKCancel, MessageBoxIcon.Question);
        if (r != DialogResult.OK)
        {
            return;
        }
        var removeData = quiet || MessageBox.Show(
            L.T("つないだスマホの登録や記録も消しますか？\n（「いいえ」なら、入れ直したときにそのまま使えます）"),
            L.T("Takomic のアンインストール"), MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes;
        try
        {
            Autostart.Remove();
            Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false);
            if (File.Exists(StartMenuLink)) File.Delete(StartMenuLink);
            if (IsOurShortcut(DesktopLink)) File.Delete(DesktopLink);
            if (removeData)
            {
                TryDeleteDir(Paths.DataDir);
            }
            Log.Info("uninstalled");
            // The running exe cannot delete itself: remove the folder shortly after we exit.
            var cmd = $"/c timeout /t 3 /nobreak >nul & rmdir /s /q \"{InstallDir}\"" +
                      (removeData ? $" & rmdir /s /q \"{Paths.LogDir}\"" : "");
            Process.Start(new ProcessStartInfo("cmd.exe", cmd) { CreateNoWindow = true, UseShellExecute = false });
        }
        catch (Exception ex)
        {
            Log.Error($"uninstall failed: {ex.Message}");
        }
        if (running != null)
        {
            running.ExitThread();
        }
        else
        {
            Environment.Exit(0);
        }
    }

    /// <summary>
    /// The app was called Koemic until 2026-11-23. Installing Takomic replaces that install:
    /// stop it, and remove its autostart, Start menu entry, "Apps" entry and program folder.
    /// Its data folder is kept (Paths copies it over on first start).
    /// </summary>
    private static void RemoveLegacyKoemic()
    {
        var oldName = Paths.Profile == null ? "Koemic" : $"Koemic-{Paths.Profile}";
        var oldDir = Path.Combine(Path.GetDirectoryName(InstallDir)!, oldName);
        var oldExe = Path.Combine(oldDir, "Koemic.exe");
        foreach (var p in Process.GetProcessesByName("Koemic"))
        {
            try
            {
                if (string.Equals(p.MainModule?.FileName, oldExe, StringComparison.OrdinalIgnoreCase))
                {
                    p.Kill();
                    p.WaitForExit(3000);
                }
            }
            catch
            {
                // access denied / already exited
            }
        }
        try
        {
            using (var run = Registry.CurrentUser.OpenSubKey(RunKey, true))
            {
                run?.DeleteValue(oldName, false);
            }
            Registry.CurrentUser.DeleteSubKeyTree(@"Software\Microsoft\Windows\CurrentVersion\Uninstall\" + oldName, false);
            var oldLink = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), oldName + ".lnk");
            if (File.Exists(oldLink)) File.Delete(oldLink);
            TryDeleteDir(oldDir);
            Log.Info("removed the old Koemic install");
        }
        catch (Exception ex)
        {
            Log.Warn($"could not fully remove the old Koemic install: {ex.Message}");
        }
    }

    private static void TryDeleteDir(string dir)
    {
        try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch { }
    }

    /// <summary>A .lnk to <paramref name="target"/> with its takoyaki icon (the exe's first icon).</summary>
    internal static void CreateShortcut(string lnk, string target)
    {
        var shellType = Type.GetTypeFromProgID("WScript.Shell")!;
        dynamic shell = Activator.CreateInstance(shellType)!;
        dynamic sc = shell.CreateShortcut(lnk);
        sc.TargetPath = target;
        sc.WorkingDirectory = Path.GetDirectoryName(target);
        sc.IconLocation = target + ",0";
        sc.Description = "Takomic — スマホを Windows のマイクにする";
        sc.Save();
    }

    /// <summary>True when <paramref name="lnk"/> exists and points at our installed exe (never delete another app's shortcut).</summary>
    internal static bool IsOurShortcut(string lnk, string? target = null)
    {
        if (!File.Exists(lnk)) return false;
        try
        {
            var shellType = Type.GetTypeFromProgID("WScript.Shell")!;
            dynamic shell = Activator.CreateInstance(shellType)!;
            dynamic sc = shell.CreateShortcut(lnk);
            return string.Equals((string)sc.TargetPath, target ?? InstalledExe, StringComparison.OrdinalIgnoreCase);
        }
        catch
        {
            return false;
        }
    }
}

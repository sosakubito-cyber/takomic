using System.Diagnostics;
using System.Security;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32;

namespace Takomic.Host;

/// <summary>
/// Starts Takomic when the user signs in to Windows.
///
/// The main path is a per-user Task Scheduler task with a logon trigger: it needs no
/// administrator rights, Windows retries it if the start fails, and it is registered by the
/// Task Scheduler service itself, so it is real even when the installer ran inside an app
/// whose registry writes are redirected (MSIX-packaged hosts such as some terminals and
/// launchers write HKCU Run into a private hive that Explorer never reads; this is how
/// Takomic failed to start after a reboot on 2026-11-25). The HKCU Run entry is kept as a
/// second path. Both pass --autostart, and the second copy to start exits quietly
/// (Program.Main).
/// </summary>
internal static class Autostart
{
    public const string Arg = "--autostart";
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private static string TaskName => Installer.AppName;

    public static bool IsEnabled() => RunValue() != null || TaskExists();

    /// <summary>Turns autostart on for <paramref name="exe"/> (both paths) or off.</summary>
    public static void Set(bool on, string exe)
    {
        if (on)
        {
            using (var k = Registry.CurrentUser.CreateSubKey(RunKey))
            {
                k.SetValue(Installer.AppName, Command(exe));
            }
            RegisterTask(exe);
        }
        else
        {
            using (var k = Registry.CurrentUser.OpenSubKey(RunKey, true))
            {
                k?.DeleteValue(Installer.AppName, false);
            }
            DeleteTask();
        }
        Log.Info($"autostart {(on ? "enabled" : "disabled")}");
    }

    /// <summary>
    /// Installs before 0.2.2 only had the Run entry. If autostart is on, make sure both paths
    /// exist and point at this exe, so an update or a moved install keeps starting at sign-in.
    /// </summary>
    public static void Repair(string exe)
    {
        try
        {
            var run = RunValue();
            var task = TaskExists();
            if (run == null && !task)
            {
                return; // the user turned it off
            }
            if (run != Command(exe) || !task || !TaskPointsAt(exe))
            {
                Set(true, exe);
            }
        }
        catch (Exception e)
        {
            Log.Warn($"autostart repair failed: {e.Message}");
        }
    }

    private static string Command(string exe) => $"\"{exe}\" {Arg}";

    private static string? RunValue()
    {
        using var k = Registry.CurrentUser.OpenSubKey(RunKey);
        return k?.GetValue(Installer.AppName) as string;
    }

    private static bool TaskExists() => Schtasks($"/Query /TN \"{TaskName}\"", out _) == 0;

    private static bool TaskPointsAt(string exe)
    {
        return Schtasks($"/Query /TN \"{TaskName}\" /XML", out var xml) == 0 &&
               xml.Contains(SecurityElement.Escape(exe), StringComparison.OrdinalIgnoreCase) &&
               xml.Contains(Arg, StringComparison.Ordinal);
    }

    private static void RegisterTask(string exe)
    {
        var user = SecurityElement.Escape(WindowsIdentity.GetCurrent().Name);
        var xml = $"""
            <?xml version="1.0" encoding="UTF-16"?>
            <Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
              <RegistrationInfo>
                <Description>Takomic: use the phone as this PC's microphone. Starts at sign-in so paired phones reconnect.</Description>
              </RegistrationInfo>
              <Triggers>
                <LogonTrigger>
                  <Enabled>true</Enabled>
                  <UserId>{user}</UserId>
                  <Delay>PT3S</Delay>
                </LogonTrigger>
              </Triggers>
              <Principals>
                <Principal id="Author">
                  <UserId>{user}</UserId>
                  <LogonType>InteractiveToken</LogonType>
                  <RunLevel>LeastPrivilege</RunLevel>
                </Principal>
              </Principals>
              <Settings>
                <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
                <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
                <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
                <AllowHardTerminate>true</AllowHardTerminate>
                <StartWhenAvailable>true</StartWhenAvailable>
                <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
                <IdleSettings>
                  <StopOnIdleEnd>false</StopOnIdleEnd>
                  <RestartOnIdle>false</RestartOnIdle>
                </IdleSettings>
                <AllowStartOnDemand>true</AllowStartOnDemand>
                <Enabled>true</Enabled>
                <Hidden>false</Hidden>
                <RunOnlyIfIdle>false</RunOnlyIfIdle>
                <WakeToRun>false</WakeToRun>
                <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
                <Priority>4</Priority>
                <RestartOnFailure>
                  <Interval>PT1M</Interval>
                  <Count>3</Count>
                </RestartOnFailure>
              </Settings>
              <Actions Context="Author">
                <Exec>
                  <Command>{SecurityElement.Escape(exe)}</Command>
                  <Arguments>{Arg}</Arguments>
                  <WorkingDirectory>{SecurityElement.Escape(Path.GetDirectoryName(exe)!)}</WorkingDirectory>
                </Exec>
              </Actions>
            </Task>
            """;
        var file = Path.Combine(Path.GetTempPath(), $"takomic-task-{Environment.ProcessId}.xml");
        try
        {
            File.WriteAllText(file, xml, Encoding.Unicode);
            var rc = Schtasks($"/Create /TN \"{TaskName}\" /XML \"{file}\" /F", out var output);
            if (rc != 0)
            {
                Log.Warn($"autostart task not created (schtasks {rc}): {output.Trim()}");
            }
        }
        finally
        {
            try { File.Delete(file); } catch { }
        }
    }

    private static void DeleteTask()
    {
        if (TaskExists())
        {
            Schtasks($"/Delete /TN \"{TaskName}\" /F", out _);
        }
    }

    public static void Remove()
    {
        try
        {
            using (var k = Registry.CurrentUser.OpenSubKey(RunKey, true))
            {
                k?.DeleteValue(Installer.AppName, false);
            }
            DeleteTask();
        }
        catch (Exception e)
        {
            Log.Warn($"could not remove autostart: {e.Message}");
        }
    }

    private static int Schtasks(string args, out string output)
    {
        var psi = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "schtasks.exe"), args)
        {
            CreateNoWindow = true,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        using var p = Process.Start(psi)!;
        var stdout = p.StandardOutput.ReadToEndAsync();
        var stderr = p.StandardError.ReadToEndAsync();
        if (!p.WaitForExit(15000))
        {
            try { p.Kill(); } catch { }
            output = "timeout";
            return -1;
        }
        output = stdout.Result + stderr.Result;
        return p.ExitCode;
    }
}

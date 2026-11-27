namespace Takomic.Host;

internal static class Paths
{
    /// <summary>
    /// Optional TAKOMIC_PROFILE lets a second, isolated instance run side by side (tests):
    /// its own data, log, single-instance lock, and no mDNS advertising.
    /// </summary>
    public static string? Profile { get; } =
        Environment.GetEnvironmentVariable("TAKOMIC_PROFILE") is { Length: > 0 } p ? p : null;

    private static string Folder => Profile == null ? "Takomic" : $"Takomic-{Profile}";

    public static string DataDir { get; } = Ensure(MigrateLegacy(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), Folder)));

    /// <summary>
    /// The app was called Koemic until 2026-11-23. Copy its data (host key, paired phones) once,
    /// so existing phones keep working without pairing again. The old folder is left untouched.
    /// </summary>
    private static string MigrateLegacy(string dir)
    {
        var old = Path.Combine(Path.GetDirectoryName(dir)!, Profile == null ? "Koemic" : $"Koemic-{Profile}");
        try
        {
            if (!Directory.Exists(dir) && Directory.Exists(old))
            {
                Directory.CreateDirectory(dir);
                foreach (var f in Directory.GetFiles(old))
                {
                    File.Copy(f, Path.Combine(dir, Path.GetFileName(f)));
                }
                MigratedFromKoemic = true;
            }
        }
        catch
        {
            // a half copy is worse than none: start clean, the phone can pair again
            try { Directory.Delete(dir, true); } catch { }
        }
        return dir;
    }

    public static bool MigratedFromKoemic { get; private set; }

    public static string LogDir { get; } = Ensure(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Folder));

    public static string HostPfx => Path.Combine(DataDir, "host.pfx");
    public static string HostPfxKey => Path.Combine(DataDir, "host.key");
    public static string State => Path.Combine(DataDir, "state.json");
    public static string LogFile => Path.Combine(LogDir, "host.log");

    private static string Ensure(string dir)
    {
        Directory.CreateDirectory(dir);
        return dir;
    }
}

internal static class Log
{
    private static readonly object Gate = new();

    public static void Info(string msg) => Write("INFO", msg);
    public static void Warn(string msg) => Write("WARN", msg);
    public static void Error(string msg) => Write("ERROR", msg);

    private static void Write(string level, string msg)
    {
        var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {level} {msg}";
        lock (Gate)
        {
            try
            {
                var fi = new FileInfo(Paths.LogFile);
                if (fi.Exists && fi.Length > 1_000_000)
                {
                    File.Copy(Paths.LogFile, Paths.LogFile + ".1", overwrite: true);
                    File.WriteAllText(Paths.LogFile, "");
                }
                File.AppendAllText(Paths.LogFile, line + Environment.NewLine);
            }
            catch
            {
                // logging must never take the app down
            }
        }
        System.Diagnostics.Debug.WriteLine(line);
    }
}

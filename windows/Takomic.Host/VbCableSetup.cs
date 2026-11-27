using System.Diagnostics;
using System.IO.Compression;
using System.Security.Cryptography;
using NAudio.CoreAudioApi;

namespace Takomic.Host;

/// <summary>
/// Installs VB-CABLE with the user's consent, following VB-Audio's distribution terms:
/// the package is used AS IS, its origin (www.vb-cable.com) is shown, and the user is
/// told it is donationware. The download is accepted only if its SHA-256 matches.
/// </summary>
internal static class VbCableSetup
{
    private const string ZipUrl = "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip";
    private const string ZipSha256 = "BC44E8974191A5A2427D6C979E2DAB08DBB09925F3F435DFA2F0BA3E45B6EB90";
    private const string SiteUrl = "https://vb-cable.com/";

    /// <summary>Self-test: download, hash, extract and check the setup's Authenticode signer.</summary>
    public static async Task<bool> VerifyDownloadAsync()
    {
        var tmp = Path.Combine(Path.GetTempPath(), "Takomic-VBCABLE-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tmp);
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromMinutes(2) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("Takomic/0.2");
            var bytes = await http.GetByteArrayAsync(ZipUrl);
            var hash = Convert.ToHexString(SHA256.HashData(bytes));
            Log.Info($"selftest: downloaded {bytes.Length} bytes, sha256 {(hash == ZipSha256 ? "OK" : "MISMATCH " + hash)}");
            if (hash != ZipSha256) return false;
            var zip = Path.Combine(tmp, "vbcable.zip");
            await File.WriteAllBytesAsync(zip, bytes);
            ZipFile.ExtractToDirectory(zip, Path.Combine(tmp, "pkg"));
            var setup = Path.Combine(tmp, "pkg", "VBCABLE_Setup_x64.exe");
#pragma warning disable SYSLIB0057
            var signer = System.Security.Cryptography.X509Certificates.X509Certificate.CreateFromSignedFile(setup).Subject;
#pragma warning restore SYSLIB0057
            Log.Info($"selftest: setup signer = {signer}");
            return signer.Contains("BUREL VINCENT", StringComparison.OrdinalIgnoreCase);
        }
        finally
        {
            try { Directory.Delete(tmp, true); } catch { }
        }
    }

    public static bool IsInstalled() => AudioDefaults.FindId(DataFlow.Render, "CABLE Input") != null;

    /// <summary>Shows the consent dialog and installs. Returns true if VB-CABLE is present afterwards.</summary>
    public static async Task<bool> RunAsync(IWin32Window? owner)
    {
        using (var dlg = new ConsentForm())
        {
            if (dlg.ShowDialog(owner) != DialogResult.OK)
            {
                return false;
            }
        }
        var before = AudioDefaults.Take();
        var tmp = Path.Combine(Path.GetTempPath(), "Takomic-VBCABLE-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tmp);
        try
        {
            var zip = Path.Combine(tmp, "vbcable.zip");
            using (var http = new HttpClient { Timeout = TimeSpan.FromMinutes(2) })
            {
                http.DefaultRequestHeaders.UserAgent.ParseAdd("Takomic/0.1");
                await File.WriteAllBytesAsync(zip, await http.GetByteArrayAsync(ZipUrl));
            }
            var hash = Convert.ToHexString(SHA256.HashData(await File.ReadAllBytesAsync(zip)));
            if (hash != ZipSha256)
            {
                Log.Error($"VB-CABLE download hash mismatch: {hash}");
                Fallback(owner, L.T("ダウンロードしたファイルが想定と違ったため、安全のため中止しました。"));
                return false;
            }
            var dir = Path.Combine(tmp, "pkg");
            ZipFile.ExtractToDirectory(zip, dir);
            var setup = Path.Combine(dir, Environment.Is64BitOperatingSystem ? "VBCABLE_Setup_x64.exe" : "VBCABLE_Setup.exe");
            var p = Process.Start(new ProcessStartInfo(setup, "-i -h")
            {
                UseShellExecute = true, Verb = "runas", WorkingDirectory = dir,
            });
            if (p == null) return false;
            await p.WaitForExitAsync();
            Log.Info($"VB-CABLE setup exited with {p.ExitCode}");
        }
        catch (System.ComponentModel.Win32Exception)
        {
            // The user declined the administrator prompt.
            Log.Warn("VB-CABLE setup: administrator permission declined");
            return false;
        }
        catch (Exception ex)
        {
            Log.Error($"VB-CABLE setup failed: {ex.Message}");
            Fallback(owner, L.T("VB-CABLE を入れられませんでした。"));
            return false;
        }
        finally
        {
            try { Directory.Delete(tmp, true); } catch { }
        }

        // The driver can take a moment to register its endpoints.
        for (var i = 0; i < 20 && !IsInstalled(); i++) await Task.Delay(500);
        if (!IsInstalled())
        {
            MessageBox.Show(owner, L.T("VB-CABLE は入りましたが、まだ認識されていません。PC を再起動してから Takomic を開いてください。"),
                "Takomic", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return false;
        }
        FixDefaults(before);
        return true;
    }

    /// <summary>
    /// VB-CABLE's installer may make "CABLE Input" the default speaker, which silences the PC
    /// and feeds system sound into the mic. Put the previous speaker back and, as the user
    /// asked in the dialog, make "CABLE Output" the default microphone.
    /// </summary>
    private static void FixDefaults(AudioDefaults.Snapshot before)
    {
        if (AudioDefaults.IsCableInputDefaultOutput())
        {
            var restore = before.Render != null && AudioDefaults.IsActive(before.Render) &&
                          !string.Equals(before.Render, AudioDefaults.FindId(DataFlow.Render, "CABLE Input"))
                ? before.Render : AudioDefaults.FirstRealOutputId();
            if (restore != null && AudioDefaults.SetDefault(restore))
            {
                Log.Info("restored the previous default speaker");
            }
        }
        if (ConsentForm.LastSetDefaultMic &&
            AudioDefaults.FindId(DataFlow.Capture, "CABLE Output") is { } mic &&
            AudioDefaults.SetDefault(mic))
        {
            Log.Info("set CABLE Output as the default microphone");
        }
    }

    private static void Fallback(IWin32Window? owner, string why)
    {
        var r = MessageBox.Show(owner, why + L.T("\nVB-CABLE の公式サイトを開いて、手動で入れますか？"), "Takomic",
            MessageBoxButtons.YesNo, MessageBoxIcon.Warning);
        if (r == DialogResult.Yes)
        {
            Process.Start(new ProcessStartInfo(SiteUrl) { UseShellExecute = true });
        }
    }

    private sealed class ConsentForm : Form
    {
        public static bool LastSetDefaultMic { get; private set; } = true;
        private readonly CheckBox _mic = new()
        {
            Text = L.T("Windows の既定のマイクを「CABLE Output」（スマホの声）にする"), Checked = true,
            AutoSize = true, Margin = new Padding(0, 8, 0, 0),
        };

        public ConsentForm()
        {
            Text = L.T("Takomic — VB-CABLE を入れる");
            Icon = TrayApp.AppIcon;
            Font = new Font("Yu Gothic UI", 10f);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = MinimizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;
            Padding = new Padding(18);

            var panel = new FlowLayoutPanel
            {
                FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false,
                MaximumSize = new Size(520, 0),
            };
            panel.Controls.Add(new Label
            {
                AutoSize = true, MaximumSize = new Size(500, 0),
                Text = L.T("スマホの声を Windows の「マイク」として使うには、無料の仮想オーディオ機器「VB-CABLE」が必要です。\n\n") +
                       L.T("VB-CABLE は VB-Audio Software が作っているソフトで、Takomic とは別の製品です。") +
                       L.T("公式の配布物をそのまま入れます（Windows の確認画面が2回ほど出ます）。\n\n") +
                       "VB-CABLE is a donationware, all participations are welcome.\n" +
                       L.T("気に入ったら、開発元への寄付をご検討ください。"),
            });
            var link = new LinkLabel { Text = L.T("www.vb-cable.com（開発元・寄付）"), AutoSize = true, Margin = new Padding(0, 6, 0, 0) };
            link.LinkClicked += (_, _) => Process.Start(new ProcessStartInfo(SiteUrl) { UseShellExecute = true });
            panel.Controls.Add(link);
            panel.Controls.Add(_mic);
            var buttons = new FlowLayoutPanel { FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Dock = DockStyle.Fill, Margin = new Padding(0, 14, 0, 0) };
            var ok = new Button { Text = L.T("VB-CABLE を入れる"), AutoSize = true, DialogResult = DialogResult.OK };
            var cancel = new Button { Text = L.T("あとで"), AutoSize = true, DialogResult = DialogResult.Cancel };
            buttons.Controls.Add(ok);
            buttons.Controls.Add(cancel);
            panel.Controls.Add(buttons);
            Controls.Add(panel);
            AcceptButton = ok;
            CancelButton = cancel;
            FormClosing += (_, _) => LastSetDefaultMic = _mic.Checked;
        }
    }
}

using System.Runtime.InteropServices;
using NAudio.CoreAudioApi;

namespace Takomic.Host;

/// <summary>
/// Reads and sets Windows' default audio endpoints. Setting uses the undocumented but
/// long-stable IPolicyConfig COM interface (the same one the Sound control panel uses).
/// </summary>
internal static class AudioDefaults
{
    public sealed record Snapshot(string? Render, string? Capture);

    public static Snapshot Take()
    {
        using var e = new MMDeviceEnumerator();
        return new Snapshot(TryId(e, DataFlow.Render), TryId(e, DataFlow.Capture));
    }

    public static string? DefaultName(DataFlow flow)
    {
        try
        {
            using var e = new MMDeviceEnumerator();
            return e.GetDefaultAudioEndpoint(flow, Role.Multimedia).FriendlyName;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>Sets the device as default for all three roles. Returns false on failure.</summary>
    public static bool SetDefault(string deviceId)
    {
        try
        {
            var policy = (IPolicyConfig)new PolicyConfigClient();
            foreach (var role in new[] { ERole.eConsole, ERole.eMultimedia, ERole.eCommunications })
            {
                Marshal.ThrowExceptionForHR(policy.SetDefaultEndpoint(deviceId, role));
            }
            return true;
        }
        catch (Exception ex)
        {
            Log.Warn($"could not set default audio device: {ex.Message}");
            return false;
        }
    }

    /// <summary>Finds an active endpoint whose name contains the text.</summary>
    public static string? FindId(DataFlow flow, string nameContains)
    {
        using var e = new MMDeviceEnumerator();
        return e.EnumerateAudioEndPoints(flow, DeviceState.Active)
            .FirstOrDefault(d => d.FriendlyName.Contains(nameContains, StringComparison.OrdinalIgnoreCase))?.ID;
    }

    public static bool IsActive(string deviceId)
    {
        try
        {
            using var e = new MMDeviceEnumerator();
            return e.GetDevice(deviceId).State == DeviceState.Active;
        }
        catch
        {
            return false;
        }
    }

    public static bool IsCableInputDefaultOutput() =>
        DefaultName(DataFlow.Render)?.Contains("CABLE Input", StringComparison.OrdinalIgnoreCase) == true ||
        DefaultName(DataFlow.Render)?.Contains("VB-Audio Virtual Cable", StringComparison.OrdinalIgnoreCase) == true;

    /// <summary>Picks a sensible real speaker/headphone to restore when CABLE Input became default.</summary>
    public static string? FirstRealOutputId()
    {
        using var e = new MMDeviceEnumerator();
        return e.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active)
            .FirstOrDefault(d => !d.FriendlyName.Contains("VB-Audio", StringComparison.OrdinalIgnoreCase) &&
                                 !d.FriendlyName.Contains("CABLE", StringComparison.OrdinalIgnoreCase))?.ID;
    }

    /// <summary>If CABLE Input is the default speaker, switch to the first real output device.</summary>
    public static bool RestoreRealSpeaker()
    {
        if (!IsCableInputDefaultOutput())
        {
            return true;
        }
        var id = FirstRealOutputId();
        var ok = id != null && SetDefault(id);
        Log.Info(ok ? $"default speaker restored to {DefaultName(DataFlow.Render)}" : "no real speaker found to restore");
        return ok;
    }

    private static string? TryId(MMDeviceEnumerator e, DataFlow flow)
    {
        try { return e.GetDefaultAudioEndpoint(flow, Role.Multimedia).ID; } catch { return null; }
    }

    private enum ERole { eConsole = 0, eMultimedia = 1, eCommunications = 2 }

    [ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")]
    private class PolicyConfigClient { }

    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPolicyConfig
    {
        [PreserveSig] int GetMixFormat(string id, IntPtr format);
        [PreserveSig] int GetDeviceFormat(string id, bool def, IntPtr format);
        [PreserveSig] int ResetDeviceFormat(string id);
        [PreserveSig] int SetDeviceFormat(string id, IntPtr endpointFormat, IntPtr mixFormat);
        [PreserveSig] int GetProcessingPeriod(string id, bool def, IntPtr defaultPeriod, IntPtr minPeriod);
        [PreserveSig] int SetProcessingPeriod(string id, IntPtr period);
        [PreserveSig] int GetShareMode(string id, IntPtr mode);
        [PreserveSig] int SetShareMode(string id, IntPtr mode);
        [PreserveSig] int GetPropertyValue(string id, IntPtr key, IntPtr value);
        [PreserveSig] int SetPropertyValue(string id, IntPtr key, IntPtr value);
        [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, ERole role);
        [PreserveSig] int SetEndpointVisibility(string id, bool visible);
    }
}

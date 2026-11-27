using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace Takomic.Host;

/// <summary>
/// Plays the received PCM into VB-CABLE's "CABLE Input" render endpoint, so Windows apps
/// can record it from "CABLE Output". Reopens itself if the device disappears.
/// </summary>
internal sealed class AudioSink : IDisposable
{
    public const int SampleRate = 48000;
    private static readonly WaveFormat Format = new(SampleRate, 16, 1);
    private const int MaxLatencyMs = 250;

    private readonly object _gate = new();
    private WasapiOut? _out;
    private BufferedWaveProvider? _buffer;
    private bool _warnedMissing;

    public string? DeviceName { get; private set; }
    public bool IsReady => _out != null && _out.PlaybackState == PlaybackState.Playing;

    public event Action? StateChanged;

    /// <summary>Opens the output if it is not running. Safe to call repeatedly (watchdog).</summary>
    public void Ensure()
    {
        lock (_gate)
        {
            if (IsReady)
            {
                return;
            }
            CloseLocked();
            try
            {
                using var enumerator = new MMDeviceEnumerator();
                var device = enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active)
                    .FirstOrDefault(d => d.FriendlyName.Contains("CABLE Input", StringComparison.OrdinalIgnoreCase));
                if (device == null)
                {
                    if (!_warnedMissing)
                    {
                        Log.Warn("VB-CABLE (CABLE Input) not found");
                        _warnedMissing = true;
                        StateChanged?.Invoke();
                    }
                    return;
                }
                _warnedMissing = false;
                _buffer = new BufferedWaveProvider(Format)
                {
                    BufferDuration = TimeSpan.FromSeconds(2),
                    DiscardOnBufferOverflow = true,
                    ReadFully = true, // emit silence when empty, keeping the stream alive
                };
                _out = new WasapiOut(device, AudioClientShareMode.Shared, true, 20);
                _out.PlaybackStopped += (_, e) =>
                {
                    Log.Warn($"audio output stopped: {e.Exception?.Message ?? "no error"}");
                    StateChanged?.Invoke();
                };
                _out.Init(_buffer);
                _out.Play();
                DeviceName = device.FriendlyName;
                Log.Info($"audio output -> {DeviceName}");
            }
            catch (Exception e)
            {
                Log.Error($"could not open audio output: {e.Message}");
                CloseLocked();
            }
        }
        StateChanged?.Invoke();
    }

    public bool CableMissing => _warnedMissing;

    public void Write(ReadOnlySpan<byte> pcm)
    {
        var buf = _buffer;
        if (buf == null)
        {
            return;
        }
        // Keep latency bounded: if the network delivered a burst, drop what is queued.
        if (buf.BufferedDuration.TotalMilliseconds > MaxLatencyMs)
        {
            buf.ClearBuffer();
        }
        var arr = pcm.ToArray();
        buf.AddSamples(arr, 0, arr.Length);
    }

    public double BufferedMs => _buffer?.BufferedDuration.TotalMilliseconds ?? 0;

    public void Clear() => _buffer?.ClearBuffer();

    private void CloseLocked()
    {
        try { _out?.Stop(); } catch { }
        try { _out?.Dispose(); } catch { }
        _out = null;
        _buffer = null;
        DeviceName = null;
    }

    public void Dispose()
    {
        lock (_gate) { CloseLocked(); }
    }
}

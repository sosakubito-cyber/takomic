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

    public bool IsReady => _out?.PlaybackState == PlaybackState.Playing;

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
                _out = new WasapiOut(device, AudioClientShareMode.Shared, true, 20);
                _out.PlaybackStopped += (_, e) =>
                {
                    Log.Warn($"audio output stopped: {e.Exception?.Message ?? "no error"}");
                    StateChanged?.Invoke();
                };
                _out.Init(CreateBuffer());
                _out.Play();
                Log.Info($"audio output -> {device.FriendlyName}");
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

    internal BufferedWaveProvider CreateBuffer() => _buffer = new BufferedWaveProvider(Format)
    {
        BufferDuration = TimeSpan.FromSeconds(2),
        DiscardOnBufferOverflow = true,
        ReadFully = true, // emit silence when empty, keeping the stream alive
    };

    public void Write(byte[] pcm, int count)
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
        // NAudio copies the samples into its circular buffer before returning.
        buf.AddSamples(pcm, 0, count);
    }

    public double BufferedMs => _buffer?.BufferedDuration.TotalMilliseconds ?? 0;

    public void Clear() => _buffer?.ClearBuffer();

    private void CloseLocked()
    {
        try { _out?.Stop(); } catch { }
        try { _out?.Dispose(); } catch { }
        _out = null;
        _buffer = null;
    }

    public void Dispose()
    {
        lock (_gate) { CloseLocked(); }
    }
}

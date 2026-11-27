using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;

namespace Takomic.Host;

/// <summary>
/// "Speaker" mode: captures what Windows is playing on the default output device (WASAPI
/// loopback) and hands it out as 20 ms frames of 48 kHz stereo s16le for the phone to play.
/// Runs only while at least one phone is listening, and follows default-device changes.
/// </summary>
internal sealed class LoopbackSource : IDisposable, IMMNotificationClient
{
    public const int SampleRate = 48000;
    public const int Channels = 2;
    public const int FrameBytes = SampleRate / 50 * Channels * 2;   // 20 ms = 3840 bytes

    /// <summary>A 20 ms frame. Raised on the capture thread: handlers must not block.</summary>
    public event Action<byte[]>? Frame;

    /// <summary>Raised when capture starts, stops or fails (Problem tells why).</summary>
    public event Action? StateChanged;

    public string? DeviceName { get; private set; }

    /// <summary>null when capturing; "default_is_cable" or "capture_failed" otherwise.</summary>
    public string? Problem { get; private set; }

    private readonly object _gate = new();
    private int _users;
    private MMDeviceEnumerator? _enumerator;
    private WasapiLoopbackCapture? _capture;
    private BufferedWaveProvider? _buffer;
    private ISampleProvider? _chain;
    private float[] _floats = new float[SampleRate];
    private readonly byte[] _frame = new byte[FrameBytes];
    private int _frameFill;

    public void AddUser()
    {
        lock (_gate)
        {
            if (_users++ == 0) StartLocked();
        }
        StateChanged?.Invoke();
    }

    public void RemoveUser()
    {
        lock (_gate)
        {
            if (_users > 0 && --_users == 0) StopLocked();
        }
        StateChanged?.Invoke();
    }

    private void StartLocked()
    {
        StopLocked();
        try
        {
            if (_enumerator == null)
            {
                _enumerator = new MMDeviceEnumerator();
                _enumerator.RegisterEndpointNotificationCallback(this);
            }
            var device = _enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            DeviceName = device.FriendlyName;
            // If Windows plays into VB-CABLE, the loopback would be the phone's own voice:
            // sending it back would echo. Refuse and say why.
            if (device.FriendlyName.Contains("CABLE", StringComparison.OrdinalIgnoreCase))
            {
                Problem = "default_is_cable";
                Log.Warn($"speaker: default output is {device.FriendlyName}; not capturing (would echo)");
                return;
            }
            var capture = new WasapiLoopbackCapture(device);
            var wf = capture.WaveFormat;
            _buffer = new BufferedWaveProvider(wf)
            {
                BufferDuration = TimeSpan.FromSeconds(1),
                DiscardOnBufferOverflow = true,
                ReadFully = false,
            };
            ISampleProvider sp = _buffer.ToSampleProvider();
            if (wf.Channels == 1) sp = new MonoToStereoSampleProvider(sp);
            else if (wf.Channels > 2) sp = new FirstTwoChannels(sp);
            if (wf.SampleRate != SampleRate) sp = new WdlResamplingSampleProvider(sp, SampleRate);
            _chain = sp;
            _frameFill = 0;
            capture.DataAvailable += (_, e) => OnData(e.Buffer, e.BytesRecorded);
            capture.RecordingStopped += (_, e) =>
            {
                if (e.Exception == null) return;
                Log.Warn($"speaker: capture stopped: {e.Exception.Message}");
                RestartSoon();
            };
            capture.StartRecording();
            _capture = capture;
            Problem = null;
            Log.Info($"speaker: capturing {device.FriendlyName} ({wf.SampleRate} Hz, {wf.Channels} ch, {wf.Encoding})");
        }
        catch (Exception e)
        {
            Problem = "capture_failed";
            Log.Error($"speaker: could not capture the default output: {e.Message}");
            StopLocked();
        }
    }

    private void StopLocked()
    {
        var c = _capture;
        _capture = null;
        _buffer = null;
        _chain = null;
        if (c != null)
        {
            try { c.StopRecording(); } catch { }
            try { c.Dispose(); } catch { }
            Log.Info("speaker: capture stopped");
        }
    }

    private void OnData(byte[] data, int count)
    {
        var buffer = _buffer;
        var chain = _chain;
        if (buffer == null || chain == null || count <= 0) return;
        buffer.AddSamples(data, 0, count);
        while (true)
        {
            var n = chain.Read(_floats, 0, _floats.Length);
            if (n <= 0) break;
            for (var i = 0; i < n; i++)
            {
                var v = (short)Math.Clamp((int)(_floats[i] * 32767f), short.MinValue, short.MaxValue);
                _frame[_frameFill++] = (byte)v;
                _frame[_frameFill++] = (byte)(v >> 8);
                if (_frameFill == FrameBytes)
                {
                    Frame?.Invoke((byte[])_frame.Clone());
                    _frameFill = 0;
                }
            }
            if (n < _floats.Length) break;
        }
    }

    private void RestartSoon()
    {
        Task.Run(async () =>
        {
            await Task.Delay(700);
            lock (_gate)
            {
                if (_users > 0) StartLocked();
            }
            StateChanged?.Invoke();
        });
    }

    // IMMNotificationClient: follow the user when they switch speakers/headphones.
    public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId)
    {
        if (flow == DataFlow.Render && role == Role.Multimedia) RestartSoon();
    }

    public void OnDeviceStateChanged(string deviceId, DeviceState newState) { }
    public void OnDeviceAdded(string pwstrDeviceId) { }
    public void OnDeviceRemoved(string deviceId) { }
    public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key) { }

    public void Dispose()
    {
        lock (_gate)
        {
            _users = 0;
            StopLocked();
            try { _enumerator?.UnregisterEndpointNotificationCallback(this); } catch { }
            _enumerator?.Dispose();
            _enumerator = null;
        }
    }

    /// <summary>Keeps the front left/right of a multichannel (e.g. 5.1) mix.</summary>
    private sealed class FirstTwoChannels(ISampleProvider source) : ISampleProvider
    {
        private float[] _src = [];
        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(source.WaveFormat.SampleRate, 2);

        public int Read(float[] buffer, int offset, int count)
        {
            var ch = source.WaveFormat.Channels;
            var frames = count / 2;
            if (_src.Length < frames * ch) _src = new float[frames * ch];
            var got = source.Read(_src, 0, frames * ch) / ch;
            for (var i = 0; i < got; i++)
            {
                buffer[offset + 2 * i] = _src[i * ch];
                buffer[offset + 2 * i + 1] = _src[i * ch + 1];
            }
            return got * 2;
        }
    }
}

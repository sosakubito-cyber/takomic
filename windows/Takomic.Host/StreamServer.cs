using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Authentication;
using System.Text.Json;
using System.Threading.Channels;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Server.Kestrel.Https;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Takomic.Host;

/// <summary>TLS 1.3 WebSocket server implementing docs/protocol.md (v1).</summary>
internal sealed class StreamServer(AudioSink audio) : IAsyncDisposable
{
    private readonly LoopbackSource _loopback = new();
    private WebApplication? _app;

    public int Port { get; private set; }

    public event Action? StateChanged;
    public event Action<string>? Paired;

    public async Task StartAsync(HostIdentity identity, PairingStore store)
    {
        foreach (var port in new[] { store.Port, 53800, 53801, 53802, 0 }.Distinct())
        {
            try
            {
                await StartOnAsync(port, identity, store);
                store.SetPort(Port);
                Log.Info($"listening on port {Port} (TLS 1.3)");
                return;
            }
            catch (Exception e) when (e is IOException || e.InnerException is SocketException || e is SocketException)
            {
                Log.Warn($"port {port} unavailable: {e.Message}");
            }
        }
        throw new InvalidOperationException("no port available");
    }

    private async Task StartOnAsync(int port, HostIdentity identity, PairingStore store)
    {
        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(k =>
        {
            k.Listen(IPAddress.IPv6Any, port, o => o.UseHttps(new HttpsConnectionAdapterOptions
            {
                ServerCertificate = identity.Certificate,
                SslProtocols = SslProtocols.Tls13,
                ClientCertificateMode = ClientCertificateMode.NoCertificate,
            }));
        });
        var app = builder.Build();
        app.UseWebSockets(new WebSocketOptions
        {
            KeepAliveInterval = TimeSpan.FromSeconds(5),
            KeepAliveTimeout = TimeSpan.FromSeconds(10), // drop peers that stop answering pings
        });
        app.MapGet("/v1/info", () => Results.Json(new { app = "takomic", v = 1, id = store.HostId }));
        app.Map("/v1/pair", ctx => HandleAsync(ctx, "pair", store, identity.Fingerprint));
        app.Map("/v1/stream", ctx => HandleAsync(ctx, "hello", store, identity.Fingerprint));
        app.Map("/v1/invite", ctx => HandleAsync(ctx, "invite", store, identity.Fingerprint));
        try
        {
            await app.StartAsync();
            Port = port != 0 ? port : new Uri(app.Urls.First()).Port;
            _app = app;
        }
        catch
        {
            await app.DisposeAsync();
            throw;
        }
    }

    /// <summary>IPv4 addresses phones can try (LAN, Tailscale, ...), most likely first.</summary>
    public static List<string> LocalAddresses()
    {
        var list = new List<(int rank, string ip)>();
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (ni.OperationalStatus != OperationalStatus.Up ||
                ni.NetworkInterfaceType == NetworkInterfaceType.Loopback)
            {
                continue;
            }
            var name = (ni.Name + " " + ni.Description).ToLowerInvariant();
            if (name.Contains("vethernet") || name.Contains("hyper-v") || name.Contains("wsl") ||
                name.Contains("virtualbox") || name.Contains("vmware"))
            {
                continue;
            }
            var properties = ni.GetIPProperties();
            var hasGateway = properties.GatewayAddresses.Any(g => !g.Address.Equals(IPAddress.Any));
            foreach (var ua in properties.UnicastAddresses)
            {
                if (ua.Address.AddressFamily != AddressFamily.InterNetwork)
                {
                    continue;
                }
                var ip = ua.Address.ToString();
                if (ip.StartsWith("169.254.") || ip.StartsWith("127."))
                {
                    continue;
                }
                var rank = name.Contains("tailscale") ? 2 : hasGateway ? 0 : 1;
                list.Add((rank, ip));
            }
        }
        return list.OrderBy(x => x.rank).Select(x => x.ip).Distinct().ToList();
    }

    private static readonly JsonSerializerOptions CamelCase = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase };

    // Optional audio fields preserve the v1 defaults for older phones.
    internal sealed record Request(string Type, string? DeviceId, string? DeviceName, string? Token,
        string? Secret, string? Format, int? Channels, int? SampleRate, bool? Listen)
    {
        public bool SupportsAudio => Format is null or "s16le" && Channels is null or 1
            && SampleRate is null or AudioSink.SampleRate;
    }

    private sealed record Control(string Type, double? T, bool? On);

    internal static T? Parse<T>(ReadOnlySpan<byte> json) where T : class
    {
        try { return JsonSerializer.Deserialize<T>(json, CamelCase); }
        catch (JsonException) { return null; }
    }

    private async Task HandleAsync(HttpContext ctx, string expected, PairingStore store, string fingerprint)
    {
        if (!ctx.WebSockets.IsWebSocketRequest) { ctx.Response.StatusCode = 400; return; }
        using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
        var buffer = new byte[8192 + 1];
        Request? request;
        using (var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15)))
        {
            try
            {
                var (type, size) = await ReceiveAsync(ws, buffer, timeout.Token);
                request = type == WebSocketMessageType.Text ? Parse<Request>(buffer.AsSpan(0, size)) : null;
            }
            catch (Exception e) when (Disconnected(e)) { return; }
        }
        if (request == null || request.Type != expected)
        {
            await RejectAsync(ws, "bad_request");
            return;
        }

        var id = request.DeviceId ?? "";
        if (expected == "pair")
        {
            var name = request.DeviceName ?? "";
            var secret = store.TryPair(request.Token ?? "", id, name);
            if (secret == null)
            {
                Log.Warn("pairing rejected");
                await RejectAsync(ws, "bad_token");
                return;
            }
            Log.Info("phone paired");
            await CloseAsync(ws, new { type = "paired", hostId = store.HostId, hostName = Environment.MachineName, secret });
            Paired?.Invoke(name);
            return;
        }

        var device = store.Authenticate(id, request.Secret ?? "");
        if (device == null)
        {
            Log.Warn($"{expected} rejected (unpaired)");
            await RejectAsync(ws, "unpaired");
            return;
        }
        if (expected == "invite")
        {
            var token = store.NewToken(out var expires);
            Log.Info("invite issued");
            await CloseAsync(ws, new
            {
                type = "invite",
                uri = PairPanel.PairUri(store, fingerprint, Port, token),
                expiresIn = (int)Math.Round((expires - DateTime.UtcNow).TotalSeconds),
            });
            return;
        }
        if (!request.SupportsAudio)
        {
            await RejectAsync(ws, "unsupported_format");
            return;
        }
        await StreamAsync(ws, device, request.Listen == true);
    }

    private const int IdleMs = 8000;
    private readonly Lock _streamGate = new();
    private ActiveStream? _current;

    public (string? Device, AudioFlow Flow) Active
    {
        get { lock (_streamGate) return (_current?.Device.Name, _current?.Flow ?? AudioFlow.Unknown); }
    }

    private sealed class ActiveStream(PairedDevice device, WebSocket socket, LoopbackSource loopback)
    {
        public PairedDevice Device { get; } = device;
        public WebSocket Socket { get; } = socket;
        public long LastMessage { get; set; } = Environment.TickCount64;
        public AudioActivity Activity { get; } = new(Environment.TickCount64);
        public AudioFlow Flow { get; set; }

        // Responses and speaker audio share a socket. Only one send may be in flight.
        private readonly SemaphoreSlim _sendLock = new(1, 1);
        private volatile Channel<byte[]>? _frames;

        public Task ReplyAsync(object value) =>
            SendAsync(JsonSerializer.SerializeToUtf8Bytes(value), WebSocketMessageType.Text);

        private async Task SendAsync(byte[] data, WebSocketMessageType type, Channel<byte[]>? source = null)
        {
            await _sendLock.WaitAsync();
            try
            {
                // Discard queued audio and device notifications after "listen off".
                if (source == null || source == _frames)
                    await Socket.SendAsync(data.AsMemory(), type, true, CancellationToken.None);
            }
            finally { _sendLock.Release(); }
        }

        public async Task CloseOutputAsync(WebSocketCloseStatus status)
        {
            StopListening();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(2));
            await _sendLock.WaitAsync(timeout.Token);
            try { await Socket.CloseOutputAsync(status, null, timeout.Token); }
            finally { _sendLock.Release(); }
        }

        public async Task SetListenAsync(bool on)
        {
            if (!on)
            {
                StopListening();
                await ReplyAsync(new { type = "listening", on = false });
                return;
            }
            if (_frames is { } existing)
            {
                await ReportSpeakerAsync(existing);
                return;
            }
            // Mic-only calls need no queue. Bound speaker latency to 15 x 20 ms.
            var queue = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(15)
            {
                FullMode = BoundedChannelFullMode.DropOldest, SingleReader = true,
            });
            _frames = queue;
            loopback.Frame += OnFrame;
            loopback.StateChanged += OnLoopbackState;
            loopback.AddUser();
            await ReportSpeakerAsync(queue);
            _ = PumpAsync(queue);
        }

        public void StopListening()
        {
            if (_frames is not { } queue) return;
            _frames = null;
            loopback.Frame -= OnFrame;
            loopback.StateChanged -= OnLoopbackState;
            queue.Writer.TryComplete();
            loopback.RemoveUser();
        }

        private void OnFrame(byte[] frame) => _frames?.Writer.TryWrite(frame);

        private void OnLoopbackState()
        {
            if (_frames is { } queue) _ = ReportSpeakerAsync(queue);
        }

        private async Task ReportSpeakerAsync(Channel<byte[]> queue)
        {
            object state = loopback.Problem is { } code
                ? new { type = "listen_error", code }
                : new { type = "listening", on = true, device = loopback.DeviceName };
            try { await SendAsync(JsonSerializer.SerializeToUtf8Bytes(state), WebSocketMessageType.Text, queue); }
            catch (Exception e) when (Disconnected(e)) { Socket.Abort(); }
        }

        private async Task PumpAsync(Channel<byte[]> queue)
        {
            try
            {
                await foreach (var frame in queue.Reader.ReadAllAsync())
                {
                    if (queue != _frames) break;
                    await SendAsync(frame, WebSocketMessageType.Binary, queue);
                }
            }
            catch (Exception e) when (Disconnected(e)) { Socket.Abort(); }
        }
    }

    private static bool Disconnected(Exception e) =>
        e is WebSocketException or IOException or OperationCanceledException or ObjectDisposedException;

    internal async Task StreamAsync(WebSocket ws, PairedDevice device, bool listen)
    {
        var me = new ActiveStream(device, ws, _loopback);
        ActiveStream? previous;
        bool busy;
        lock (_streamGate)
        {
            previous = _current;
            // A reconnect replaces the same phone immediately. Another phone must wait for idle.
            busy = previous != null && previous.Device.DeviceId != device.DeviceId
                && me.LastMessage - previous.LastMessage <= IdleMs;
            if (!busy)
            {
                _current = me;
                audio.Clear();
            }
        }
        if (busy)
        {
            Log.Warn("stream refused (busy)");
            await RejectAsync(ws, "busy");
            return;
        }
        previous?.Socket.Abort();

        try
        {
            StateChanged?.Invoke();
            Log.Info("stream started");
            await me.ReplyAsync(new { type = "ready" });
            if (listen) await me.SetListenAsync(true);
            var buffer = new byte[64 * 1024 + 1];
            using var idle = new CancellationTokenSource();
            while (ws.State == WebSocketState.Open)
            {
                idle.CancelAfter(IdleMs);
                var (type, size) = await ReceiveAsync(ws, buffer, idle.Token);
                idle.CancelAfter(Timeout.Infinite);
                if (type == WebSocketMessageType.Close)
                {
                    await me.CloseOutputAsync(size < 0 ? WebSocketCloseStatus.MessageTooBig : WebSocketCloseStatus.NormalClosure);
                    break;
                }
                var now = Environment.TickCount64;
                lock (_streamGate)
                {
                    if (_current != me) break;
                    me.LastMessage = now;
                    if (type == WebSocketMessageType.Binary)
                    {
                        // A partial 16-bit sample is not a microphone frame.
                        if (size > 0 && size % 2 == 0)
                        {
                            me.Activity.Record(buffer.AsSpan(0, size), now);
                            audio.Write(buffer, size);
                        }
                        continue;
                    }
                }
                switch (Parse<Control>(buffer.AsSpan(0, size)))
                {
                    case { Type: "ping" } ping when double.IsFinite(ping.T ?? 0):
                        var flow = me.Activity.At(now);
                        if (me.Flow != flow)
                        {
                            lock (_streamGate) me.Flow = flow;
                            Log.Info($"microphone: {flow}");
                            StateChanged?.Invoke();
                        }
                        await me.ReplyAsync(new
                        {
                            type = "pong", t = ping.T ?? 0,
                            buffer_ms = Math.Round(audio.BufferedMs, 1), audio_ok = audio.IsReady,
                            rx_ms = me.Activity.AgeMs(now),
                        });
                        break;
                    case { Type: "listen" } change:
                        await me.SetListenAsync(change.On == true);
                        break;
                }
            }
        }
        catch (OperationCanceledException)
        {
            if (Environment.TickCount64 - me.LastMessage >= IdleMs) Log.Info("stream idle, closing");
        }
        catch (Exception e) when (Disconnected(e))
        {
            // Connection dropped or was replaced. The phone reconnects on its own.
        }
        finally
        {
            me.StopListening();
            lock (_streamGate)
            {
                if (_current == me)
                {
                    _current = null;
                    audio.Clear();
                }
            }
            ws.Abort();
            Log.Info("stream ended");
            StateChanged?.Invoke();
        }
    }

    // Reserve the last byte to distinguish overflow from an empty final fragment at the limit.
    private static async ValueTask<(WebSocketMessageType, int)> ReceiveAsync(WebSocket ws, byte[] buffer,
        CancellationToken token)
    {
        var total = 0;
        while (true)
        {
            var result = await ws.ReceiveAsync(buffer.AsMemory(total), token);
            total += result.Count;
            if (total == buffer.Length) return (WebSocketMessageType.Close, -1);
            if (result.EndOfMessage) return (result.MessageType, total);
        }
    }

    private static Task RejectAsync(WebSocket ws, string code) =>
        CloseAsync(ws, new { type = "error", code });

    private static async Task CloseAsync(WebSocket ws, object last)
    {
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(2));
            await ws.SendAsync(JsonSerializer.SerializeToUtf8Bytes(last), WebSocketMessageType.Text, true, timeout.Token);
            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, null, timeout.Token);
        }
        catch (Exception e) when (Disconnected(e))
        {
            // The peer disconnected or did not acknowledge the close.
        }
    }

    public async ValueTask DisposeAsync()
    {
        WebSocket? socket;
        lock (_streamGate) socket = _current?.Socket;
        socket?.Abort();
        if (_app != null)
        {
            await _app.StopAsync().ConfigureAwait(false);
            await _app.DisposeAsync().ConfigureAwait(false);
        }
        _loopback.Dispose();
    }
}

internal enum AudioFlow { Unknown, Audio, PingsOnly, Zeros }

/// <summary>Monotonic milliseconds on one connection. Pings never reset the microphone clock.</summary>
internal sealed class AudioActivity(long started)
{
    private const int GapMs = 3000;
    private const int SilenceMs = 10000;
    private long? _lastAudio;
    private long _lastSound;

    public long AgeMs(long now) => _lastAudio is long last ? now - last : -1;

    public void Record(ReadOnlySpan<byte> pcm, long now)
    {
        if (_lastAudio == null || AgeMs(now) > GapMs || pcm.IndexOfAnyExcept((byte)0) >= 0)
            _lastSound = now;
        _lastAudio = now;
    }

    public AudioFlow At(long now)
    {
        if (now - (_lastAudio ?? started) > GapMs) return AudioFlow.PingsOnly;
        if (_lastAudio == null) return AudioFlow.Unknown;
        return now - _lastSound > SilenceMs ? AudioFlow.Zeros : AudioFlow.Audio;
    }
}

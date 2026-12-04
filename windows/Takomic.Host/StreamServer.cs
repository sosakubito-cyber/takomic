using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Authentication;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading.Channels;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Server.Kestrel.Https;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Takomic.Host;

/// <summary>TLS 1.3 WebSocket server implementing docs/protocol.md (v1).</summary>
internal sealed class StreamServer : IAsyncDisposable
{
    private readonly HostIdentity _identity;
    private readonly PairingStore _store;
    private readonly AudioSink _audio;
    private readonly LoopbackSource _loopback = new();
    private WebApplication? _app;

    public int Port { get; private set; }
    public string? ActiveDevice { get; private set; }

    public event Action? StateChanged;
    public event Action<string>? Paired;

    public StreamServer(HostIdentity identity, PairingStore store, AudioSink audio)
    {
        _identity = identity;
        _store = store;
        _audio = audio;
    }

    public async Task StartAsync()
    {
        foreach (var port in new[] { _store.Port, 53800, 53801, 53802, 0 }.Distinct())
        {
            try
            {
                await StartOnAsync(port);
                _store.SetPort(Port);
                Log.Info($"listening on port {Port} (TLS 1.3)");
                return;
            }
            catch (Exception e) when (e is IOException || e.InnerException is SocketException || e is SocketException)
            {
                Log.Warn($"port {port} unavailable: {e.Message}");
                if (_app != null) { await _app.DisposeAsync(); _app = null; }
            }
        }
        throw new InvalidOperationException("no port available");
    }

    private async Task StartOnAsync(int port)
    {
        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(k =>
        {
            k.Listen(IPAddress.IPv6Any, port, o => o.UseHttps(new HttpsConnectionAdapterOptions
            {
                ServerCertificate = _identity.Certificate,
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
        app.MapGet("/v1/info", () => Results.Json(new { app = "takomic", v = 1, id = _store.HostId }));
        app.Map("/v1/pair", HandlePair);
        app.Map("/v1/stream", HandleStream);
        app.Map("/v1/invite", HandleInvite);
        await app.StartAsync();
        _app = app;
        var addr = app.Urls.FirstOrDefault() ?? "";
        Port = port != 0 ? port : new Uri(addr.Replace("[::]", "localhost")).Port;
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
            var hasGateway = ni.GetIPProperties().GatewayAddresses.Any(g => !g.Address.Equals(IPAddress.Any));
            foreach (var ua in ni.GetIPProperties().UnicastAddresses)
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

    private async Task HandlePair(HttpContext ctx)
    {
        if (!ctx.WebSockets.IsWebSocketRequest) { ctx.Response.StatusCode = 400; return; }
        using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
        var msg = await ReceiveTextAsync(ws, TimeSpan.FromSeconds(15));
        var obj = Parse(msg);
        if (obj?["type"]?.GetValue<string>() != "pair")
        {
            await CloseAsync(ws, new { type = "error", code = "bad_request" });
            return;
        }
        var deviceId = obj["deviceId"]?.GetValue<string>() ?? "";
        var deviceName = obj["deviceName"]?.GetValue<string>() ?? "";
        var secret = _store.TryPair(obj["token"]?.GetValue<string>() ?? "", deviceId, deviceName);
        if (secret == null)
        {
            Log.Warn($"pairing rejected from {ctx.Connection.RemoteIpAddress}");
            await CloseAsync(ws, new { type = "error", code = "bad_token" });
            return;
        }
        Log.Info($"paired: {deviceName} ({ctx.Connection.RemoteIpAddress})");
        await CloseAsync(ws, new
        {
            type = "paired", hostId = _store.HostId, hostName = Environment.MachineName, secret,
        });
        Paired?.Invoke(deviceName);
    }

    /// <summary>
    /// A paired phone asks for a one-time pairing URL to show as a QR code, so another phone can
    /// be added without going to the PC (docs/protocol.md §3.3). Same token rules as the PC's QR.
    /// </summary>
    private async Task HandleInvite(HttpContext ctx)
    {
        if (!ctx.WebSockets.IsWebSocketRequest) { ctx.Response.StatusCode = 400; return; }
        using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
        var obj = Parse(await ReceiveTextAsync(ws, TimeSpan.FromSeconds(15)));
        if (obj?["type"]?.GetValue<string>() != "invite")
        {
            await CloseAsync(ws, new { type = "error", code = "bad_request" });
            return;
        }
        var device = _store.Authenticate(obj["deviceId"]?.GetValue<string>() ?? "",
                                         obj["secret"]?.GetValue<string>() ?? "");
        if (device == null)
        {
            Log.Warn($"invite rejected (unpaired) from {ctx.Connection.RemoteIpAddress}");
            await CloseAsync(ws, new { type = "error", code = "unpaired" });
            return;
        }
        var token = _store.NewToken(out var expires);
        Log.Info($"invite issued to {device.Name}");
        await CloseAsync(ws, new
        {
            type = "invite",
            uri = PairPanel.PairUri(_store, _identity, Port, token),
            expiresIn = (int)Math.Round((expires - DateTime.UtcNow).TotalSeconds),
        });
    }

    private async Task HandleStream(HttpContext ctx)
    {
        if (!ctx.WebSockets.IsWebSocketRequest) { ctx.Response.StatusCode = 400; return; }
        using var ws = await ctx.WebSockets.AcceptWebSocketAsync();
        var hello = Parse(await ReceiveTextAsync(ws, TimeSpan.FromSeconds(15)));
        if (hello?["type"]?.GetValue<string>() != "hello")
        {
            await CloseAsync(ws, new { type = "error", code = "bad_request" });
            return;
        }
        var device = _store.Authenticate(hello["deviceId"]?.GetValue<string>() ?? "",
                                         hello["secret"]?.GetValue<string>() ?? "");
        if (device == null)
        {
            Log.Warn($"stream rejected (unpaired) from {ctx.Connection.RemoteIpAddress}");
            await CloseAsync(ws, new { type = "error", code = "unpaired" });
            return;
        }
        var rate = hello["sampleRate"]?.GetValue<int>() ?? AudioSink.SampleRate;
        if (hello["format"]?.GetValue<string>() is { } fmt && fmt != "s16le" ||
            (hello["channels"]?.GetValue<int>() ?? 1) != 1 || rate != AudioSink.SampleRate)
        {
            await CloseAsync(ws, new { type = "error", code = "unsupported_format" });
            return;
        }
        var me = new ActiveStream(device.DeviceId, device.Name, ws);
        ActiveStream? stale = null;
        lock (_streamGate)
        {
            if (_current != null)
            {
                if (_current.DeviceId == device.DeviceId)
                {
                    // The same phone reconnected (Wi-Fi blip, wake from sleep...). Its old
                    // connection is half-open and would otherwise block it as "busy".
                    stale = _current;
                }
                else if (DateTime.UtcNow - _current.LastMessage > IdleTimeout)
                {
                    stale = _current; // the other phone went silent: let this one in
                }
                else
                {
                    Log.Warn($"stream refused (busy): {device.Name} while {_current.Name} is sending");
                    _ = CloseAsync(ws, new { type = "error", code = "busy" });
                    return;
                }
            }
            _current = me;
        }
        if (stale != null)
        {
            Log.Info($"replacing stale stream from {stale.Name}");
            stale.Abort();
        }
        // Text replies and speaker frames share the socket: one send at a time.
        var sendLock = new SemaphoreSlim(1, 1);
        async Task SendText(object o)
        {
            await sendLock.WaitAsync();
            try { await SendJsonAsync(ws, o); }
            finally { sendLock.Release(); }
        }
        // Speaker mode: the PC's sound goes back to the phone on this same connection.
        // At most ~300 ms may queue; older frames are dropped so latency stays low.
        var frames = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(15)
        {
            FullMode = BoundedChannelFullMode.DropOldest, SingleReader = true,
        });
        var listening = false;
        void OnFrame(byte[] f) => frames.Writer.TryWrite(f);
        object ListenState()
        {
            if (_loopback.Problem is { } p) return new { type = "listen_error", code = p };
            return new { type = "listening", on = true, device = _loopback.DeviceName };
        }
        void OnLoopbackState()
        {
            if (listening) _ = SendText(ListenState()).ContinueWith(_ => { });
        }
        async Task SetListen(bool on)
        {
            if (on == listening) return;
            listening = on;
            if (on)
            {
                _loopback.Frame += OnFrame;
                _loopback.StateChanged += OnLoopbackState;
                _loopback.AddUser();
                Log.Info($"speaker: {device.Name} is listening");
            }
            else
            {
                _loopback.Frame -= OnFrame;
                _loopback.StateChanged -= OnLoopbackState;
                _loopback.RemoveUser();
                await SendText(new { type = "listening", on = false });
                Log.Info($"speaker: {device.Name} stopped listening");
            }
        }
        var pump = Task.Run(async () =>
        {
            try
            {
                await foreach (var f in frames.Reader.ReadAllAsync(me.Cancel.Token))
                {
                    await sendLock.WaitAsync(me.Cancel.Token);
                    try { await ws.SendAsync(f, WebSocketMessageType.Binary, true, me.Cancel.Token); }
                    finally { sendLock.Release(); }
                }
            }
            catch
            {
                // connection closed; the receive loop cleans up
            }
        });
        try
        {
            ActiveDevice = device.Name;
            _audio.Clear();
            StateChanged?.Invoke();
            Log.Info($"streaming from {device.Name} ({ctx.Connection.RemoteIpAddress})");
            await SendText(new { type = "ready" });
            if (Flag(hello["listen"])) await SetListen(true);
            var buf = new byte[64 * 1024];
            while (ws.State == WebSocketState.Open && !me.Cancel.IsCancellationRequested)
            {
                // The phone sends audio every 20 ms and a ping every 2 s; silence means the
                // connection is dead even if TCP has not noticed yet.
                using var idle = CancellationTokenSource.CreateLinkedTokenSource(me.Cancel.Token);
                idle.CancelAfter(IdleTimeout);
                var (type, len) = await ReceiveMessageAsync(ws, buf, idle.Token);
                me.LastMessage = DateTime.UtcNow;
                if (type == WebSocketMessageType.Close) break;
                if (type == WebSocketMessageType.Binary)
                {
                    var pcm = buf.AsSpan(0, len - len % 2);
                    _audio.Write(pcm);
                    // A new run of audio (first frame, or after a gap): silence counts from here.
                    if (me.LastMessage - me.LastAudio > NoAudioAfter) me.LastSound = me.LastMessage;
                    me.LastAudio = me.LastMessage;
                    if (pcm.IndexOfAnyExcept((byte)0) >= 0) me.LastSound = me.LastMessage;
                }
                else if (type == WebSocketMessageType.Text)
                {
                    var m = Parse(Encoding.UTF8.GetString(buf, 0, len));
                    var mtype = m?["type"]?.GetValue<string>();
                    if (mtype == "ping")
                    {
                        CheckAudioFlow(me);
                        await SendText(new
                        {
                            type = "pong", t = m!["t"]?.GetValue<double>() ?? 0,
                            buffer_ms = Math.Round(_audio.BufferedMs, 1), audio_ok = _audio.IsReady,
                            // How long ago the last audio frame arrived (-1: none yet on this
                            // connection). Lets the phone notice that its pings get through
                            // while its audio does not, and restart its sending side.
                            rx_ms = me.LastAudio == DateTime.MinValue
                                ? -1 : Math.Round((DateTime.UtcNow - me.LastAudio).TotalMilliseconds),
                        });
                    }
                    else if (mtype == "listen")
                    {
                        await SetListen(Flag(m!["on"]));
                        if (listening) await SendText(ListenState());
                    }
                }
            }
        }
        catch (OperationCanceledException) when (!me.Cancel.IsCancellationRequested)
        {
            Log.Info($"stream from {device.Name} idle for {IdleTimeout.TotalSeconds:0} s; closing");
        }
        catch (Exception e) when (e is WebSocketException or OperationCanceledException or IOException)
        {
            // connection dropped or replaced; the phone reconnects on its own
        }
        finally
        {
            if (listening)
            {
                listening = false;
                _loopback.Frame -= OnFrame;
                _loopback.StateChanged -= OnLoopbackState;
                _loopback.RemoveUser();
            }
            frames.Writer.TryComplete();
            var wasCurrent = false;
            lock (_streamGate)
            {
                if (_current == me)
                {
                    _current = null;
                    wasCurrent = true;
                }
            }
            if (wasCurrent)
            {
                _audio.Clear();
                ActiveDevice = null;
            }
            try { ws.Abort(); } catch { }
            Log.Info($"stream ended ({device.Name})");
            StateChanged?.Invoke();
        }
    }

    private static readonly TimeSpan IdleTimeout = TimeSpan.FromSeconds(8);
    private static readonly TimeSpan NoAudioAfter = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan SilentAfter = TimeSpan.FromSeconds(10);
    private readonly object _streamGate = new();
    private ActiveStream? _current;

    /// <summary>
    /// What the current connection carries: audio, only pings (the phone's mic is off or its
    /// audio side stopped), or audio that is exact digital zero (the phone's mic is muted).
    /// </summary>
    public AudioFlow ActiveFlow => _current?.Flow ?? AudioFlow.None;

    /// <summary>Called on every ping (2 s): logs and shows changes in what arrives.</summary>
    private void CheckAudioFlow(ActiveStream me)
    {
        var now = DateTime.UtcNow;
        var lastAudio = me.LastAudio > me.Started ? me.LastAudio : me.Started;
        var flow = now - lastAudio > NoAudioAfter ? AudioFlow.PingsOnly
            : now - me.LastSound > SilentAfter ? AudioFlow.Zeros
            : AudioFlow.Audio;
        if (flow == AudioFlow.Audio && me.LastAudio == DateTime.MinValue) return; // too early to tell
        if (flow == me.Flow) return;
        me.Flow = flow;
        Log.Info(flow switch
        {
            AudioFlow.PingsOnly => $"no audio from {me.Name} for {NoAudioAfter.TotalSeconds:0} s (connection alive)",
            AudioFlow.Zeros => $"audio from {me.Name} is digital silence for {SilentAfter.TotalSeconds:0} s",
            _ => $"audio from {me.Name} arriving",
        });
        StateChanged?.Invoke();
    }

    private sealed class ActiveStream(string deviceId, string name, WebSocket ws)
    {
        public string DeviceId { get; } = deviceId;
        public string Name { get; } = name;
        public CancellationTokenSource Cancel { get; } = new();
        public DateTime LastMessage { get; set; } = DateTime.UtcNow;
        public DateTime Started { get; } = DateTime.UtcNow;
        public DateTime LastAudio { get; set; } = DateTime.MinValue;
        public DateTime LastSound { get; set; } = DateTime.UtcNow;
        public AudioFlow Flow { get; set; } = AudioFlow.Unknown;

        public void Abort()
        {
            try { Cancel.Cancel(); } catch { }
            try { ws.Abort(); } catch { }
        }
    }

    private static async Task<(WebSocketMessageType, int)> ReceiveMessageAsync(WebSocket ws, byte[] buf,
        CancellationToken token)
    {
        var total = 0;
        while (true)
        {
            var r = await ws.ReceiveAsync(new ArraySegment<byte>(buf, total, buf.Length - total), token);
            total += r.Count;
            if (r.EndOfMessage || total >= buf.Length) return (r.MessageType, total);
        }
    }

    private static async Task<string?> ReceiveTextAsync(WebSocket ws, TimeSpan timeout)
    {
        using var cts = new CancellationTokenSource(timeout);
        var buf = new byte[8192];
        var total = 0;
        try
        {
            while (true)
            {
                var r = await ws.ReceiveAsync(new ArraySegment<byte>(buf, total, buf.Length - total), cts.Token);
                if (r.MessageType != WebSocketMessageType.Text) return null;
                total += r.Count;
                if (r.EndOfMessage) return Encoding.UTF8.GetString(buf, 0, total);
                if (total >= buf.Length) return null;
            }
        }
        catch (OperationCanceledException)
        {
            return null;
        }
    }

    private static bool Flag(JsonNode? n)
    {
        try { return n?.GetValue<bool>() ?? false; } catch { return false; }
    }

    private static JsonNode? Parse(string? s)
    {
        if (s == null) return null;
        try { return JsonNode.Parse(s); } catch { return null; }
    }

    private static Task SendJsonAsync(WebSocket ws, object o) =>
        ws.SendAsync(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(o)), WebSocketMessageType.Text, true,
            CancellationToken.None);

    private static async Task CloseAsync(WebSocket ws, object last)
    {
        try
        {
            await SendJsonAsync(ws, last);
            await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, null, CancellationToken.None);
        }
        catch
        {
            // ignore
        }
    }

    public async ValueTask DisposeAsync()
    {
        if (_app != null)
        {
            await _app.StopAsync();
            await _app.DisposeAsync();
        }
        _loopback.Dispose();
    }
}

internal enum AudioFlow { None, Unknown, Audio, PingsOnly, Zeros }

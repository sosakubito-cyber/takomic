// dotnet run --project tests/WindowsChecks
// Exercise the host after pairing over local pipes. No network, audio devices or Windows UI.
using System.IO.Pipes;
using System.Net.WebSockets;
using System.Text.Json;
using Takomic.Host;

static void Check(bool ok, string message)
{
    if (!ok) throw new InvalidOperationException(message);
}

var defaults = StreamServer.Parse<StreamServer.Request>("""{"type":"hello","v":1}"""u8);
Check(defaults is { Type: "hello", SupportsAudio: true }, "v1 format defaults");
foreach (var message in new[] { "[]", "null", "{", """{"type":3}""", """{"channels":"one"}""" })
    Check(StreamServer.Parse<StreamServer.Request>(System.Text.Encoding.UTF8.GetBytes(message)) == null,
        "invalid request parsed");
Check(defaults! with { Channels = 2 } is { SupportsAudio: false }, "stereo mic");
Check(defaults with { SampleRate = 44100 } is { SupportsAudio: false }, "unexpected rate");
Check(defaults with { Format = "float" } is { SupportsAudio: false }, "unexpected encoding");
Console.WriteLine("PASS v1 defaults, malformed requests and unsupported audio formats");

var activity = new AudioActivity(0);
Check(activity.AgeMs(100) == -1 && activity.At(3000) == AudioFlow.Unknown, "startup grace");
Check(activity.At(3001) == AudioFlow.PingsOnly, "pings are not audio");
var frame = new byte[1920];
for (int ms = 4000; ms <= 14000; ms += 20) activity.Record(frame, ms);
Check(activity.At(14000) == AudioFlow.Audio && activity.At(14001) == AudioFlow.Zeros, "10 s of zeros");
frame[^1] = 1;
activity.Record(frame, 14020);
Check(activity.At(14020) == AudioFlow.Audio && activity.AgeMs(14035) == 15, "sound resumed");
Check(activity.At(17021) == AudioFlow.PingsOnly, "audio stopped");
activity.Record(new byte[2], 30000);
Check(activity.At(30000) == AudioFlow.Audio, "a gap resets the silence clock");
Check(TrayApp.Status(false, true, null, AudioFlow.Unknown).Kind == StatusKind.Waiting, "waiting for a phone");
Check(TrayApp.Status(true, false, "phone", AudioFlow.Audio).Kind == StatusKind.Problem, "missing cable wins");
Check(TrayApp.Status(false, false, "phone", AudioFlow.Audio).Kind == StatusKind.Problem, "output not ready");
foreach (var flow in Enum.GetValues<AudioFlow>())
{
    var steam = TrayApp.Status(false, true, "phone", flow).Kind == StatusKind.Receiving;
    Check(steam == (flow is AudioFlow.Unknown or AudioFlow.Audio), $"unexpected steam for {flow}");
}
Console.WriteLine("PASS audio arrival, silence, gaps, recovery and tray status");

Environment.SetEnvironmentVariable("TAKOMIC_PROFILE", "windows-checks");
using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(25));
var ct = timeout.Token;
using var audio = new AudioSink();
var playback = audio.CreateBuffer();
await using var host = new StreamServer(audio);

async Task<(WebSocket Phone, Task Ended)> Connect(string id)
{
    var name = Guid.NewGuid().ToString("N");
    var server = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
        PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly, 8192, 8192);
    var client = new NamedPipeClientStream(".", name, PipeDirection.InOut, PipeOptions.Asynchronous);
    await Task.WhenAll(server.WaitForConnectionAsync(ct), client.ConnectAsync(ct));
    var socket = WebSocket.CreateFromStream(server, true, null, Timeout.InfiniteTimeSpan);
    async Task Run()
    {
        using (socket) await host.StreamAsync(socket, new PairedDevice { DeviceId = id, Name = id }, false);
    }
    return (WebSocket.CreateFromStream(client, false, null, Timeout.InfiniteTimeSpan), Run());
}

async Task<JsonElement> Reply(WebSocket ws, string type)
{
    var buffer = new byte[1024];
    var result = await ws.ReceiveAsync(buffer.AsMemory(), ct);
    Check(result.EndOfMessage && result.MessageType == WebSocketMessageType.Text, "expected one short text reply");
    var json = JsonSerializer.Deserialize<JsonElement>(buffer.AsSpan(0, result.Count));
    Check(json.GetProperty("type").GetString() == type, $"expected {type}");
    return json;
}

async Task<long> Ping(WebSocket ws)
{
    await ws.SendAsync("{\"type\":\"pi"u8.ToArray(), WebSocketMessageType.Text, false, ct);
    await ws.SendAsync("ng\",\"t\":42.5}"u8.ToArray(), WebSocketMessageType.Text, true, ct);
    var pong = await Reply(ws, "pong");
    Check(pong.GetProperty("t").GetDouble() == 42.5, "ping timestamp");
    return pong.GetProperty("rx_ms").GetInt64();
}

var (first, ended) = await Connect("one");
using var firstPhone = first;
await Reply(first, "ready");
foreach (var invalid in new byte[][] { [], [1], [1, 2, 3] })
    await first.SendAsync(invalid, WebSocketMessageType.Binary, true, ct);
Check(await Ping(first) == -1 && playback.BufferedBytes == 0, "incomplete PCM counted as audio");
new Random(42).NextBytes(frame);
await first.SendAsync(frame.AsMemory(0, 1), WebSocketMessageType.Binary, false, ct);
await first.SendAsync(frame.AsMemory(1), WebSocketMessageType.Binary, true, ct);
Check(await Ping(first) >= 0 && host.Active.Flow == AudioFlow.Audio, "fragmented audio");
Check(audio.BufferedMs == 20, "a 1920-byte frame should last 20 ms");
var output = new byte[frame.Length];
playback.Read(output, 0, output.Length);
Check(output.AsSpan().SequenceEqual(frame), "playback differs from the original PCM");
await first.SendAsync(new byte[64 * 1024], WebSocketMessageType.Binary, false, ct);
await first.SendAsync(Array.Empty<byte>(), WebSocketMessageType.Binary, true, ct);
Check(await Ping(first) >= 0 && playback.BufferedBytes == 65536, "empty final fragment at the size limit");
Console.WriteLine("PASS fragmented text, byte-exact 20 ms playback buffer, invalid PCM and 64 KiB limit");

var (second, refused) = await Connect("two");
using var secondPhone = second;
Check((await Reply(second, "error")).GetProperty("code").GetString() == "busy", "other phone must wait");
var close = await second.ReceiveAsync(new byte[128].AsMemory(), ct);
Check(close.MessageType == WebSocketMessageType.Close, "host did not finish busy response");
await second.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, null, ct);
await refused.WaitAsync(ct);
var (unresponsive, drained) = await Connect("two");
using var unresponsivePhone = unresponsive;
await Reply(unresponsive, "error");
await drained.WaitAsync(TimeSpan.FromSeconds(5), ct); // no close acknowledgement
Check(await Ping(first) >= 0 && playback.BufferedBytes == 65536, "busy displaced the first phone");

var (next, finished) = await Connect("one");
using var newPhone = next;
await Reply(next, "ready");
await ended.WaitAsync(ct);
Check(host.Active.Device == "one" && await Ping(next) == -1 && playback.BufferedBytes == 0,
    "replacement inherited audio or timestamps");
await next.SendAsync(frame, WebSocketMessageType.Binary, true, ct);
Check(await Ping(next) >= 0 && audio.BufferedMs == 20, "replacement cannot write audio");
await next.CloseOutputAsync(WebSocketCloseStatus.NormalClosure, null, ct);
var closed = await next.ReceiveAsync(new byte[128].AsMemory(), ct);
Check(closed.MessageType == WebSocketMessageType.Close && next.CloseStatus == WebSocketCloseStatus.NormalClosure,
    "host did not acknowledge a normal close");
await finished.WaitAsync(ct);
Check(host.Active.Device == null && playback.BufferedBytes == 0, "disconnect left a stale phone or audio");
Console.WriteLine("PASS busy, same-phone reconnection and clean disconnect");

var (oversize, rejected) = await Connect("oversize");
using var oversizedPhone = oversize;
await Reply(oversize, "ready");
await oversize.SendAsync(new byte[64 * 1024 + 1], WebSocketMessageType.Binary, true, ct);
await oversize.ReceiveAsync(new byte[128].AsMemory(), ct);
Check(oversize.CloseStatus == WebSocketCloseStatus.MessageTooBig, "accepted truncated audio");
await rejected.WaitAsync(ct);

var (idle, timedOut) = await Connect("idle");
using var idlePhone = idle;
await Reply(idle, "ready");
var started = Environment.TickCount64;
await timedOut.WaitAsync(TimeSpan.FromSeconds(12), ct);
var elapsed = Environment.TickCount64 - started;
Check(elapsed >= 7000 && host.Active.Device == null, "unexpected idle timeout");
Console.WriteLine($"PASS oversize rejection and idle disconnect after {elapsed} ms");

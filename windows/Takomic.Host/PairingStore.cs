using System.Security.Cryptography;
using System.Text.Json;

namespace Takomic.Host;

internal sealed record PairedDevice
{
    public string DeviceId { get; init; } = "";
    public string Name { get; init; } = "";
    public string SecretSha256 { get; init; } = "";
    public DateTime PairedAt { get; init; }
    public DateTime? LastSeen { get; init; }
}

internal sealed class HostState
{
    public string HostId { get; set; } = Guid.NewGuid().ToString();
    public int Port { get; set; } = 53800;
    public List<PairedDevice> Devices { get; set; } = new();
}

/// <summary>Paired devices and one-time pairing tokens. Only hashes of device secrets are stored.</summary>
internal sealed class PairingStore
{
    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };
    private readonly object _gate = new();
    private readonly HostState _state;
    // One-time pairing tokens and their expiry. The PC's QR window and invitations shown on
    // already-paired phones each hold their own token, so one never invalidates the other.
    private readonly Dictionary<string, DateTime> _tokens = new();
    private const int MaxTokens = 8;

    public event Action? Changed;

    public PairingStore() : this(Load()) => Save();

    internal PairingStore(HostState state) => _state = state;

    private static HostState Load()
    {
        try
        {
            if (File.Exists(Paths.State))
            {
                return JsonSerializer.Deserialize<HostState>(File.ReadAllText(Paths.State)) ?? new();
            }
        }
        catch (Exception e)
        {
            Log.Error($"could not read state.json: {e.Message}");
        }
        return new();
    }

    public string HostId => _state.HostId;
    public int Port => _state.Port;

    public int DeviceCount
    {
        get { lock (_gate) return _state.Devices.Count; }
    }

    public IReadOnlyList<PairedDevice> Devices
    {
        get { lock (_gate) { return _state.Devices.OrderByDescending(d => d.PairedAt).ToArray(); } }
    }

    /// <summary>Creates a fresh single-use token valid for 5 minutes.</summary>
    public string NewToken(out DateTime expires)
    {
        lock (_gate)
        {
            var now = DateTime.UtcNow;
            foreach (var old in _tokens.Where(kv => kv.Value <= now).Select(kv => kv.Key).ToList())
            {
                _tokens.Remove(old);
            }
            while (_tokens.Count >= MaxTokens)
            {
                _tokens.Remove(_tokens.MinBy(kv => kv.Value).Key);
            }
            var token = Base64Url(RandomNumberGenerator.GetBytes(16));
            expires = now.AddMinutes(5);
            _tokens[token] = expires;
            return token;
        }
    }

    public void CancelToken(string? token)
    {
        if (token == null) return;
        lock (_gate) { _tokens.Remove(token); }
    }

    /// <summary>Consumes the token and registers the device. Returns the device secret, or null.</summary>
    public string? TryPair(string token, string deviceId, string deviceName)
    {
        string secret;
        lock (_gate)
        {
            var given = System.Text.Encoding.UTF8.GetBytes(token);
            string? match = null;
            foreach (var (t, exp) in _tokens)
            {
                // Compare against every live token in constant time; no early exit.
                if (DateTime.UtcNow < exp && CryptographicOperations.FixedTimeEquals(System.Text.Encoding.UTF8.GetBytes(t), given))
                {
                    match = t;
                }
            }
            if (match == null || string.IsNullOrWhiteSpace(deviceId))
            {
                return null;
            }
            _tokens.Remove(match); // single use
            secret = Base64Url(RandomNumberGenerator.GetBytes(32));
            _state.Devices.RemoveAll(d => d.DeviceId == deviceId);
            var name = deviceName.Trim();
            _state.Devices.Add(new PairedDevice
            {
                DeviceId = deviceId,
                Name = name.Length == 0 ? L.T("スマホ") : name[..Math.Min(64, name.Length)],
                SecretSha256 = Hash(secret),
                PairedAt = DateTime.Now,
            });
            Save();
        }
        Changed?.Invoke();
        return secret;
    }

    public PairedDevice? Authenticate(string deviceId, string secret)
    {
        lock (_gate)
        {
            var index = _state.Devices.FindIndex(x => x.DeviceId == deviceId);
            if (index < 0) return null;
            var d = _state.Devices[index];
            var ok = CryptographicOperations.FixedTimeEquals(
                Convert.FromHexString(d.SecretSha256), Convert.FromHexString(Hash(secret)));
            if (!ok)
            {
                return null;
            }
            _state.Devices[index] = d with { LastSeen = DateTime.Now };
            Save();
            return _state.Devices[index];
        }
    }

    public void Remove(string deviceId)
    {
        lock (_gate)
        {
            _state.Devices.RemoveAll(d => d.DeviceId == deviceId);
            Save();
        }
        Changed?.Invoke();
    }

    public void SetPort(int port)
    {
        lock (_gate) { _state.Port = port; Save(); }
    }

    private void Save()
    {
        try
        {
            var tmp = Paths.State + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(_state, JsonOpts));
            File.Move(tmp, Paths.State, overwrite: true);
        }
        catch (Exception e)
        {
            Log.Error($"could not save state.json: {e.Message}");
        }
    }

    private static string Hash(string s) =>
        Convert.ToHexString(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(s)));

    private static string Base64Url(byte[] b) =>
        Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}

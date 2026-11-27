using System.Runtime.InteropServices;

namespace Takomic.Host;

/// <summary>
/// Advertises _takomic._tcp.local with Windows' built-in DNS-SD (dnsapi.dll, Windows 10+),
/// so phones can find the PC again after its IP address changes. Discovery is never
/// trusted on its own: phones still pin the TLS certificate fingerprint.
/// </summary>
internal sealed class Mdns : IDisposable
{
    private IntPtr _instance = IntPtr.Zero;
    private DNS_SERVICE_REGISTER_REQUEST _request;
    private readonly RegisterCallback _callback;
    private bool _registered;

    public Mdns()
    {
        _callback = OnRegistered; // keep the delegate alive
    }

    public void Register(string hostId, int port)
    {
        try
        {
            var pc = Environment.MachineName;
            var serviceName = $"Takomic {pc}._takomic._tcp.local";
            var hostName = $"{pc}.local";
            var keys = new[] { "id", "v" };
            var values = new[] { hostId, "1" };
            _instance = DnsServiceConstructInstance(serviceName, hostName, IntPtr.Zero, IntPtr.Zero,
                (ushort)port, 0, 0, (uint)keys.Length, keys, values);
            if (_instance == IntPtr.Zero)
            {
                Log.Warn("mDNS: DnsServiceConstructInstance failed");
                return;
            }
            _request = new DNS_SERVICE_REGISTER_REQUEST
            {
                Version = 1, // DNS_QUERY_REQUEST_VERSION1
                InterfaceIndex = 0,
                pServiceInstance = _instance,
                pRegisterCompletionCallback = Marshal.GetFunctionPointerForDelegate(_callback),
                pQueryContext = IntPtr.Zero,
                hCredentials = IntPtr.Zero,
                unicastEnabled = false,
            };
            var rc = DnsServiceRegister(ref _request, IntPtr.Zero);
            if (rc != 9506) // DNS_REQUEST_PENDING
            {
                Log.Warn($"mDNS: DnsServiceRegister returned {rc}");
                return;
            }
            _registered = true;
        }
        catch (Exception e)
        {
            Log.Warn($"mDNS not available: {e.Message}");
        }
    }

    private void OnRegistered(uint status, IntPtr context, IntPtr instance)
    {
        Log.Info(status == 0 ? "mDNS: advertising _takomic._tcp" : $"mDNS: registration status {status}");
        if (instance != IntPtr.Zero)
        {
            DnsServiceFreeInstance(instance);
        }
    }

    public void Dispose()
    {
        if (_registered)
        {
            try { DnsServiceDeRegister(ref _request, IntPtr.Zero); } catch { }
            _registered = false;
        }
        if (_instance != IntPtr.Zero)
        {
            DnsServiceFreeInstance(_instance);
            _instance = IntPtr.Zero;
        }
    }

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate void RegisterCallback(uint status, IntPtr pQueryContext, IntPtr pInstance);

    [StructLayout(LayoutKind.Sequential)]
    private struct DNS_SERVICE_REGISTER_REQUEST
    {
        public uint Version;
        public uint InterfaceIndex;
        public IntPtr pServiceInstance;
        public IntPtr pRegisterCompletionCallback;
        public IntPtr pQueryContext;
        public IntPtr hCredentials;
        [MarshalAs(UnmanagedType.Bool)] public bool unicastEnabled;
    }

    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr DnsServiceConstructInstance(string pServiceName, string pHostName,
        IntPtr pIp4, IntPtr pIp6, ushort wPort, ushort wPriority, ushort wWeight, uint dwPropertiesCount,
        [MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[] keys,
        [MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[] values);

    [DllImport("dnsapi.dll")]
    private static extern void DnsServiceFreeInstance(IntPtr pInstance);

    [DllImport("dnsapi.dll")]
    private static extern uint DnsServiceRegister(ref DNS_SERVICE_REGISTER_REQUEST pRequest, IntPtr pCancel);

    [DllImport("dnsapi.dll")]
    private static extern uint DnsServiceDeRegister(ref DNS_SERVICE_REGISTER_REQUEST pRequest, IntPtr pCancel);
}

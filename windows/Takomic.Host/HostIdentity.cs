using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace Takomic.Host;

/// <summary>The host's self-signed TLS certificate. Phones pin its SHA-256 fingerprint.</summary>
internal sealed class HostIdentity
{
    public X509Certificate2 Certificate { get; }
    public string Fingerprint { get; }

    private HostIdentity(X509Certificate2 cert)
    {
        Certificate = cert;
        Fingerprint = Convert.ToHexString(SHA256.HashData(cert.RawData));
    }

    public static HostIdentity LoadOrCreate()
    {
        if (File.Exists(Paths.HostPfx) && File.Exists(Paths.HostPfxKey))
        {
            try
            {
                var password = Unprotect(File.ReadAllBytes(Paths.HostPfxKey));
                var cert = X509CertificateLoader.LoadPkcs12FromFile(
                    Paths.HostPfx, password, X509KeyStorageFlags.UserKeySet | X509KeyStorageFlags.Exportable);
                if (cert.NotAfter > DateTime.Now.AddDays(30))
                {
                    return new HostIdentity(cert);
                }
                Log.Warn("host certificate is about to expire; creating a new one (phones must pair again)");
            }
            catch (Exception e)
            {
                Log.Error($"could not load host certificate ({e.Message}); creating a new one");
            }
        }
        return new HostIdentity(Create());
    }

    private static X509Certificate2 Create()
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var name = new X500DistinguishedName($"CN=Takomic {Environment.MachineName}");
        var req = new CertificateRequest(name, key, HashAlgorithmName.SHA256);
        req.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        req.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, true));
        req.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(
            new OidCollection { new Oid("1.3.6.1.5.5.7.3.1") }, false)); // serverAuth
        var san = new SubjectAlternativeNameBuilder();
        san.AddDnsName(Environment.MachineName);
        req.CertificateExtensions.Add(san.Build());
        using var cert = req.CreateSelfSigned(DateTimeOffset.Now.AddDays(-1), DateTimeOffset.Now.AddYears(10));

        var password = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));
        var pfx = cert.Export(X509ContentType.Pkcs12, password);
        File.WriteAllBytes(Paths.HostPfx, pfx);
        File.WriteAllBytes(Paths.HostPfxKey, Protect(password));
        Log.Info("created a new host certificate");
        // Reload from PKCS#12 so SChannel can use the private key.
        return X509CertificateLoader.LoadPkcs12(pfx, password,
            X509KeyStorageFlags.UserKeySet | X509KeyStorageFlags.Exportable);
    }

    private static byte[] Protect(string s) =>
        ProtectedData.Protect(System.Text.Encoding.UTF8.GetBytes(s), null, DataProtectionScope.CurrentUser);

    private static string Unprotect(byte[] b) =>
        System.Text.Encoding.UTF8.GetString(ProtectedData.Unprotect(b, null, DataProtectionScope.CurrentUser));
}

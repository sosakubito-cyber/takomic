import CryptoKit
import Foundation
import Security

/// A Windows host this phone has paired with (docs/protocol.md §3).
struct PairedHost: Codable, Equatable {
    var hostId: String
    var hostName: String
    var hosts: [String]        // IPv4 addresses, most recently working first
    var port: Int
    var fingerprint: String    // SHA-256 of the host certificate (DER), uppercase hex
}

/// Contents of a `takomic://pair?...` QR code.
struct PairingOffer {
    var hostId: String
    var hostName: String
    var hosts: [String]
    var port: Int
    var fingerprint: String
    var token: String

    init?(url: URL) {
        guard url.scheme == "takomic", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func q(_ k: String) -> String? { items.first { $0.name == k }?.value }
        guard q("v") == "1", let id = q("id"), let fp = q("fp"), fp.count == 64,
              let t = q("t"), let p = q("p").flatMap(Int.init), let h = q("h") else { return nil }
        hostId = id
        hostName = q("n") ?? "PC"
        hosts = h.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        port = p
        fingerprint = fp.uppercased()
        token = t
        if hosts.isEmpty { return nil }
    }
}

/// Persists the paired PCs (UserDefaults) and one secret per PC (Keychain, keyed by hostId).
/// Several PCs can be remembered; one of them is active (the one the phone connects to).
enum PairingStore {
    private static let hostsKey = "pairedHosts"
    private static let activeKey = "activeHostId"
    private static let legacyHostKey = "pairedHost"   // 1.0.3 and earlier: a single PC
    private static let deviceKey = "deviceId"
    private static let service = "jp.shibehasu.koemic.secret"

    static var deviceId: String {
        if let id = UserDefaults.standard.string(forKey: deviceKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: deviceKey)
        return id
    }

    /// All remembered PCs, in the order they were added. Only PCs whose secret is still in the
    /// Keychain count.
    static func all() -> [PairedHost] {
        migrateLegacy()
        guard let data = UserDefaults.standard.data(forKey: hostsKey),
              let hosts = try? JSONDecoder().decode([PairedHost].self, from: data) else { return [] }
        return hosts.filter { readSecret(account: $0.hostId) != nil }
    }

    /// The active PC and its secret.
    static func load() -> (PairedHost, String)? {
        let hosts = all()
        let activeId = UserDefaults.standard.string(forKey: activeKey)
        guard let host = hosts.first(where: { $0.hostId == activeId }) ?? hosts.first,
              let secret = readSecret(account: host.hostId) else { return nil }
        return (host, secret)
    }

    static func secret(for hostId: String) -> String? { readSecret(account: hostId) }

    /// Adds or updates a PC (same hostId = same PC). A new secret means a new pairing, which
    /// also makes that PC the active one.
    static func save(_ host: PairedHost, secret: String? = nil) {
        var hosts = all()
        if let i = hosts.firstIndex(where: { $0.hostId == host.hostId }) {
            hosts[i] = host
        } else {
            hosts.append(host)
        }
        if let secret {
            writeSecret(secret, account: host.hostId)
            setActive(host.hostId)
        }
        write(hosts)
    }

    static func setActive(_ hostId: String) {
        UserDefaults.standard.set(hostId, forKey: activeKey)
    }

    /// Forgets one PC. If it was the active one, the first remaining PC becomes active.
    static func remove(_ hostId: String) {
        deleteSecret(account: hostId)
        let hosts = all().filter { $0.hostId != hostId }
        write(hosts)
        if UserDefaults.standard.string(forKey: activeKey) == hostId {
            if let next = hosts.first { setActive(next.hostId) } else {
                UserDefaults.standard.removeObject(forKey: activeKey)
            }
        }
    }

    private static func write(_ hosts: [PairedHost]) {
        if let data = try? JSONEncoder().encode(hosts) {
            UserDefaults.standard.set(data, forKey: hostsKey)
        }
    }

    /// Moves the single PC of 1.0.3 and earlier into the list, once.
    private static func migrateLegacy() {
        let d = UserDefaults.standard
        guard d.data(forKey: hostsKey) == nil else { return }
        if let data = d.data(forKey: legacyHostKey),
           let host = try? JSONDecoder().decode(PairedHost.self, from: data) {
            if let list = try? JSONEncoder().encode([host]) { d.set(list, forKey: hostsKey) }
            d.set(host.hostId, forKey: activeKey)
        } else if let empty = try? JSONEncoder().encode([PairedHost]()) {
            d.set(empty, forKey: hostsKey)
        }
        d.removeObject(forKey: legacyHostKey)
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func writeSecret(_ s: String, account: String) {
        deleteSecret(account: account)
        var q = base(account)
        q[kSecValueData as String] = Data(s.utf8)
        // Readable after first unlock so streaming can resume in the background.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    private static func readSecret(account: String) -> String? {
        var q = base(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private static func deleteSecret(account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }
}

/// Accepts a TLS server only if its leaf certificate's SHA-256 equals the pinned fingerprint.
enum CertificatePinning {
    static func evaluate(_ challenge: URLAuthenticationChallenge, expected: String?)
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let expected,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return (.cancelAuthenticationChallenge, nil)
        }
        let der = SecCertificateCopyData(leaf) as Data
        let fp = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined()
        if fp == expected {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.cancelAuthenticationChallenge, nil)
    }
}

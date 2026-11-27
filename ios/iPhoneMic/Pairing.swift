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

/// Persists the paired host (UserDefaults) and its secret (Keychain).
enum PairingStore {
    private static let hostKey = "pairedHost"
    private static let deviceKey = "deviceId"
    private static let service = "jp.shibehasu.koemic.secret"

    static var deviceId: String {
        if let id = UserDefaults.standard.string(forKey: deviceKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: deviceKey)
        return id
    }

    static func load() -> (PairedHost, String)? {
        guard let data = UserDefaults.standard.data(forKey: hostKey),
              let host = try? JSONDecoder().decode(PairedHost.self, from: data),
              let secret = readSecret(account: host.hostId) else { return nil }
        return (host, secret)
    }

    static func save(_ host: PairedHost, secret: String? = nil) {
        if let data = try? JSONEncoder().encode(host) {
            UserDefaults.standard.set(data, forKey: hostKey)
        }
        if let secret { writeSecret(secret, account: host.hostId) }
    }

    static func clear() {
        if let data = UserDefaults.standard.data(forKey: hostKey),
           let host = try? JSONDecoder().decode(PairedHost.self, from: data) {
            deleteSecret(account: host.hostId)
        }
        UserDefaults.standard.removeObject(forKey: hostKey)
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

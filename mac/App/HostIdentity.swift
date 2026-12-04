import CryptoKit
import Foundation
import Security

/// The host's self-signed TLS certificate (docs/protocol.md §1). Phones pin its SHA-256.
///
/// The ECDSA P-256 private key lives in the login keychain (the Mac counterpart of DPAPI on
/// Windows); the certificate itself is public and is kept in Application Support.
final class HostIdentity {
    let identity: SecIdentity
    let certificate: Data
    let fingerprint: String

    private static let keyTag = Data("jp.shibehasu.takomic.hostkey".utf8)
    private static let keyLabel = "Takomic host key"

    private init(identity: SecIdentity, certificate: Data) {
        self.identity = identity
        self.certificate = certificate
        fingerprint = Data(SHA256.hash(data: certificate)).hexUpper
    }

    static func loadOrCreate() throws -> HostIdentity {
        if let key = findKey(), let der = try? Data(contentsOf: Paths.hostCertificate),
           let cert = SecCertificateCreateWithData(nil, der as CFData),
           let notAfter = notAfterDate(cert), notAfter > Date().addingTimeInterval(30 * 86400),
           publicKeyMatches(cert, key), let id = identity(for: cert) {
            return HostIdentity(identity: id, certificate: der)
        }
        // New key and certificate: phones that paired before must pair again.
        deleteKeys()
        let key = try createKey()
        let der = try makeCertificate(key: key)
        try der.write(to: Paths.hostCertificate, options: .atomic)
        guard let cert = SecCertificateCreateWithData(nil, der as CFData), let id = identity(for: cert) else {
            throw HostError("could not pair the new certificate with its key")
        }
        Log.info("created a new host certificate")
        return HostIdentity(identity: id, certificate: der)
    }

    // MARK: Keychain

    private static func findKey() -> SecKey? {
        let q: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: keyTag,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecReturnRef: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }

    private static func deleteKeys() {
        let q: [CFString: Any] = [kSecClass: kSecClassKey, kSecAttrApplicationTag: keyTag]
        while SecItemDelete(q as CFDictionary) == errSecSuccess {}
        let c: [CFString: Any] = [kSecClass: kSecClassCertificate, kSecAttrLabel: "Takomic host"]
        while SecItemDelete(c as CFDictionary) == errSecSuccess {}
    }

    private static func createKey() throws -> SecKey {
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecAttrLabel: keyLabel,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: keyTag,
                kSecAttrLabel: keyLabel,
            ] as [CFString: Any],
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &error) else {
            throw HostError("could not create the host key: \(error!.takeRetainedValue())")
        }
        return key
    }

    private static func identity(for cert: SecCertificate) -> SecIdentity? {
        var id: SecIdentity?
        if SecIdentityCreateWithCertificate(nil, cert, &id) == errSecSuccess, let id { return id }
        // Some systems only find the pair when the certificate is in the keychain too.
        let add: [CFString: Any] = [kSecClass: kSecClassCertificate, kSecValueRef: cert, kSecAttrLabel: "Takomic host"]
        _ = SecItemAdd(add as CFDictionary, nil)
        if SecIdentityCreateWithCertificate(nil, cert, &id) == errSecSuccess, let id { return id }
        return nil
    }

    private static func publicKeyMatches(_ cert: SecCertificate, _ key: SecKey) -> Bool {
        guard let a = SecCertificateCopyKey(cert), let b = SecKeyCopyPublicKey(key),
              let da = SecKeyCopyExternalRepresentation(a, nil), let db = SecKeyCopyExternalRepresentation(b, nil)
        else { return false }
        return (da as Data) == (db as Data)
    }

    private static func notAfterDate(_ cert: SecCertificate) -> Date? {
        let keys = [kSecOIDX509V1ValidityNotAfter] as CFArray
        guard let values = SecCertificateCopyValues(cert, keys, nil) as? [CFString: Any],
              let entry = values[kSecOIDX509V1ValidityNotAfter] as? [CFString: Any],
              let n = entry[kSecPropertyKeyValue] as? NSNumber else { return nil }
        return Date(timeIntervalSinceReferenceDate: n.doubleValue)
    }

    // MARK: Certificate (DER)

    /// Like the Windows host: ECDSA P-256, 10 years, CN=Takomic <name>, serverAuth, SAN = host name.
    private static func makeCertificate(key: SecKey) throws -> Data {
        guard let pub = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(pub, nil) as Data? else {
            throw HostError("no public key")
        }
        let sigAlg = DER.seq(DER.oid("1.2.840.10045.4.3.2")) // ecdsa-with-SHA256
        let name = DER.seq(DER.set(DER.seq(DER.oid("2.5.4.3"), DER.utf8("Takomic \(MacName.computer)"))))
        var serial = [UInt8](Data.random(16))
        serial[0] &= 0x7F
        let spki = DER.seq(DER.seq(DER.oid("1.2.840.10045.2.1"), DER.oid("1.2.840.10045.3.1.7")),
                           DER.bitString([UInt8](point)))
        let now = Date()
        let validity = DER.seq(DER.time(now.addingTimeInterval(-86400)),
                               DER.time(now.addingTimeInterval(10 * 365.25 * 86400)))
        let extensions = DER.explicit(3, DER.seq(
            DER.seq(DER.oid("2.5.29.19"), DER.bool(true), DER.octet(DER.seq())),           // basicConstraints: not a CA
            DER.seq(DER.oid("2.5.29.15"), DER.bool(true), DER.octet(DER.tlv(0x03, [0x07, 0x80]))), // digitalSignature
            DER.seq(DER.oid("2.5.29.37"), DER.octet(DER.seq(DER.oid("1.3.6.1.5.5.7.3.1")))), // serverAuth
            DER.seq(DER.oid("2.5.29.17"), DER.octet(DER.seq(DER.tlv(0x82, Array("\(MacName.localHost).local".utf8)))))
        ))
        let tbs = DER.seq(DER.explicit(0, DER.int([2])), DER.int(serial), sigAlg, name, validity, name, spki,
                          extensions)
        var error: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, Data(tbs) as CFData, &error)
        else {
            throw HostError("could not sign the certificate: \(error!.takeRetainedValue())")
        }
        return Data(DER.seq(tbs, sigAlg, DER.bitString([UInt8](sig as Data))))
    }
}

struct HostError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

/// Just enough DER to write an X.509 certificate.
enum DER {
    static func length(_ n: Int) -> [UInt8] {
        if n < 0x80 { return [UInt8(n)] }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 {
            bytes.insert(UInt8(v & 0xFF), at: 0)
            v >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] { [tag] + length(content.count) + content }
    static func seq(_ items: [UInt8]...) -> [UInt8] { tlv(0x30, items.flatMap { $0 }) }
    static func set(_ items: [UInt8]...) -> [UInt8] { tlv(0x31, items.flatMap { $0 }) }
    static func explicit(_ n: UInt8, _ content: [UInt8]) -> [UInt8] { tlv(0xA0 | n, content) }
    static func octet(_ b: [UInt8]) -> [UInt8] { tlv(0x04, b) }
    static func bitString(_ b: [UInt8]) -> [UInt8] { tlv(0x03, [0] + b) }
    static func bool(_ v: Bool) -> [UInt8] { tlv(0x01, [v ? 0xFF : 0x00]) }
    static func utf8(_ s: String) -> [UInt8] { tlv(0x0C, Array(s.utf8)) }

    static func int(_ bytes: [UInt8]) -> [UInt8] {
        var b = bytes.isEmpty ? [0] : bytes
        while b.count > 1 && b[0] == 0 && b[1] < 0x80 { b.removeFirst() }
        if b[0] >= 0x80 { b.insert(0, at: 0) }
        return tlv(0x02, b)
    }

    static func oid(_ s: String) -> [UInt8] {
        let parts = s.split(separator: ".").map { UInt64($0)! }
        var out: [UInt8] = [UInt8(parts[0] * 40 + parts[1])]
        for p in parts.dropFirst(2) {
            var chunk: [UInt8] = [UInt8(p & 0x7F)]
            var v = p >> 7
            while v > 0 {
                chunk.insert(UInt8(v & 0x7F) | 0x80, at: 0)
                v >>= 7
            }
            out += chunk
        }
        return tlv(0x06, out)
    }

    /// UTCTime (years before 2050), as X.509 requires.
    static func time(_ d: Date) -> [UInt8] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(0x17, Array(f.string(from: d).utf8))
    }
}

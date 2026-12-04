import CryptoKit
import Foundation

struct PairedDevice: Codable, Identifiable, Equatable {
    var deviceId: String
    var name: String
    var secretSha256: String
    var pairedAt: Date
    var lastSeen: Date?
    var id: String { deviceId }
}

private struct HostState: Codable {
    var hostId = UUID().uuidString.lowercased()
    var port = 53800
    var devices: [PairedDevice] = []
}

/// Paired phones and one-time pairing tokens (docs/protocol.md §3). Only SHA-256 hashes of the
/// device secrets are stored. Thread-safe.
final class PairingStore {
    static let maxTokens = 8
    static let tokenLifetime: TimeInterval = 5 * 60

    private let lock = NSLock()
    private var state: HostState
    private var tokens: [String: Date] = [:] // token -> expiry

    var onChange: (() -> Void)?

    init() {
        var loaded: HostState?
        if let data = try? Data(contentsOf: Paths.state) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            do { loaded = try dec.decode(HostState.self, from: data) } catch {
                Log.error("could not read state.json: \(error)")
            }
        }
        state = loaded ?? HostState()
        save()
    }

    var hostId: String { lock.locked { state.hostId } }
    var port: Int { lock.locked { state.port } }
    var devices: [PairedDevice] { lock.locked { state.devices } }

    /// A fresh single-use token valid for 5 minutes. Up to 8 live at once, so the QR window on
    /// the Mac and invitations from phones (§3.3) do not cancel each other.
    func newToken() -> (token: String, expires: Date) {
        lock.locked {
            let now = Date()
            tokens = tokens.filter { $0.value > now }
            while tokens.count >= Self.maxTokens, let oldest = tokens.min(by: { $0.value < $1.value }) {
                tokens.removeValue(forKey: oldest.key)
            }
            let token = Data.random(16).base64URL
            let expires = now.addingTimeInterval(Self.tokenLifetime)
            tokens[token] = expires
            return (token, expires)
        }
    }

    func cancelToken(_ token: String?) {
        guard let token else { return }
        lock.locked { _ = tokens.removeValue(forKey: token) }
    }

    /// Consumes the token and registers the device. Returns the device secret, or nil.
    func tryPair(token: String, deviceId: String, deviceName: String) -> String? {
        let secret: String? = lock.locked {
            let given = Data(token.utf8)
            let now = Date()
            var match: String?
            for (t, expires) in tokens {
                // Compare against every live token; no early exit.
                if constantTimeEqual(Data(t.utf8), given) && now < expires { match = t }
            }
            guard let match, !deviceId.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            tokens.removeValue(forKey: match) // single use
            let secret = Data.random(32).base64URL
            let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            state.devices.removeAll { $0.deviceId == deviceId }
            state.devices.append(PairedDevice(
                deviceId: deviceId,
                name: trimmed.isEmpty ? L("スマホ", "Phone") : String(trimmed.prefix(64)),
                secretSha256: Self.hash(secret),
                pairedAt: Date()))
            saveLocked()
            return secret
        }
        if secret != nil { onChange?() }
        return secret
    }

    func authenticate(deviceId: String, secret: String) -> PairedDevice? {
        lock.locked {
            guard let i = state.devices.firstIndex(where: { $0.deviceId == deviceId }) else { return nil }
            let stored = Data(hex: state.devices[i].secretSha256)
            let given = Data(hex: Self.hash(secret))
            guard let stored, let given, constantTimeEqual(stored, given) else { return nil }
            state.devices[i].lastSeen = Date()
            saveLocked()
            return state.devices[i]
        }
    }

    func remove(deviceId: String) {
        lock.locked {
            state.devices.removeAll { $0.deviceId == deviceId }
            saveLocked()
        }
        onChange?()
    }

    func setPort(_ port: Int) {
        lock.locked {
            state.port = port
            saveLocked()
        }
    }

    private func save() { lock.locked { saveLocked() } }

    private func saveLocked() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        do {
            let data = try enc.encode(state)
            try data.write(to: Paths.state, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Paths.state.path)
        } catch {
            Log.error("could not save state.json: \(error)")
        }
    }

    static func hash(_ s: String) -> String { Data(SHA256.hash(data: Data(s.utf8))).hexUpper }
}

extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var out = Data(capacity: hex.count / 2)
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
        self = out
    }
}

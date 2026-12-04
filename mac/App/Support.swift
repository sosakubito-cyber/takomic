import Foundation
import os
import SystemConfiguration

/// Japanese when the Mac's first preferred language is Japanese, English otherwise.
/// TAKOMIC_LANG=en|ja overrides it (for testing).
let isJapanese: Bool = {
    if let forced = ProcessInfo.processInfo.environment["TAKOMIC_LANG"] { return forced.hasPrefix("ja") }
    // The language macOS picked for this app (System Settings > General > Language & Region >
    // Applications can set Japanese for Takomic alone); needs the en/ja .lproj folders in the bundle.
    return (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "").hasPrefix("ja")
}()

func L(_ ja: String, _ en: String) -> String { isJapanese ? ja : en }

enum Paths {
    /// ~/Library/Application Support/Takomic (state.json, host.cer). Only the user can read it.
    static let support: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Takomic", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return url
    }()
    static var state: URL { support.appendingPathComponent("state.json") }
    static var hostCertificate: URL { support.appendingPathComponent("host.cer") }

    /// ~/Library/Logs/Takomic (host.log; debug builds also write pair-uri.debug.txt).
    static let logs: URL = {
        let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Takomic", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static var logFile: URL { logs.appendingPathComponent("host.log") }
}

enum Log {
    private static let queue = DispatchQueue(label: "takomic.log")
    private static let logger = Logger(subsystem: "jp.shibehasu.takomic.mac", category: "host")
    private static var handle: FileHandle?
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    static func info(_ s: String) { write("INFO", s) }
    static func warn(_ s: String) { write("WARN", s) }
    static func error(_ s: String) { write("ERROR", s) }

    private static func write(_ level: String, _ s: String) {
        logger.log("\(level, privacy: .public) \(s, privacy: .public)")
        let line = "\(stamp.string(from: Date())) \(level) \(s)\n"
        queue.async {
            if handle == nil { openFile() }
            handle?.write(Data(line.utf8))
        }
    }

    private static func openFile() {
        let url = Paths.logFile
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_000_000 {
            let old = url.appendingPathExtension("old")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
    }
}

enum MacName {
    /// The name people gave this Mac ("Yuki's MacBook Air"); shown on the phone.
    static var computer: String {
        if let n = SCDynamicStoreCopyComputerName(nil, nil) as String?, !n.isEmpty { return n }
        return Host.current().localizedName ?? "Mac"
    }

    /// The Bonjour host name without ".local" ("Yukis-MacBook-Air").
    static var localHost: String {
        if let n = SCDynamicStoreCopyLocalHostName(nil) as String?, !n.isEmpty { return n }
        return "mac"
    }
}

extension Data {
    var hexUpper: String { map { String(format: "%02X", $0) }.joined() }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func random(_ count: Int) -> Data {
        var d = Data(count: count)
        let ok = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        precondition(ok == errSecSuccess, "no random bytes")
        return d
    }
}

/// Compares in time that depends only on the lengths, not on where the bytes differ.
func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
    if a.count != b.count { return false }
    var diff: UInt8 = 0
    for i in 0..<a.count { diff |= a[a.startIndex + i] ^ b[b.startIndex + i] }
    return diff == 0
}

func jsonString(_ object: [String: Any]) -> String {
    guard let d = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
        return "{}"
    }
    return String(decoding: d, as: UTF8.self)
}

extension NSLock {
    @discardableResult
    func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

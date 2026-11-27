import Foundation
import Network

/// Finds the paired host again via Bonjour (_takomic._tcp) when its stored addresses stop
/// working (e.g. DHCP gave the PC a new IP). The result is only an address to try:
/// the TLS fingerprint is still checked before any audio is sent.
final class Discovery {
    private var browser: NWBrowser?
    private var probes: [NWConnection] = []
    private var finished = false

    func find(hostId: String, timeout: TimeInterval = 6, completion: @escaping ([String]) -> Void) {
        stop()
        finished = false
        var found: [String] = []
        let params = NWParameters()
        params.includePeerToPeer = false
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_takomic._tcp", domain: nil), using: params)
        browser = b
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for r in results {
                guard case .bonjour(let txt) = r.metadata, txt["id"] == hostId else { continue }
                self.resolve(r.endpoint) { ip in
                    if let ip, !found.contains(ip) { found.append(ip) }
                }
            }
        }
        b.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, !self.finished else { return }
            self.finished = true
            self.stop()
            completion(found)
        }
    }

    private func resolve(_ endpoint: NWEndpoint, done: @escaping (String?) -> Void) {
        let params = NWParameters.tcp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let c = NWConnection(to: endpoint, using: params)
        probes.append(c)
        c.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if case .hostPort(let host, _) = c.currentPath?.remoteEndpoint {
                    var s = "\(host)"
                    if let pct = s.firstIndex(of: "%") { s = String(s[..<pct]) }
                    done(s)
                } else {
                    done(nil)
                }
                c.cancel()
            case .failed, .cancelled:
                break
            default:
                break
            }
        }
        c.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
        probes.forEach { $0.cancel() }
        probes.removeAll()
    }
}

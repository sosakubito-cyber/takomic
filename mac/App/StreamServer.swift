import Foundation
import Network
import SystemConfiguration

enum AudioFlow { case none, unknown, audio, pingsOnly, zeros }

/// TLS 1.3 WebSocket server implementing docs/protocol.md (v1), like windows/Takomic.Host/StreamServer.cs.
final class StreamServer {
    let identity: HostIdentity
    let store: PairingStore
    let feed: AudioFeed
    let tap: SystemAudioTap
    let queue = DispatchQueue(label: "takomic.server", qos: .userInitiated)

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: WSConnection] = [:]
    private var current: StreamSession?

    private(set) var port = 0
    /// Called on the server queue whenever the streaming state changes.
    var onStateChanged: (() -> Void)?
    var onPaired: ((String) -> Void)?

    static let idleTimeout: TimeInterval = 8
    static let noAudioAfter: TimeInterval = 3
    static let silentAfter: TimeInterval = 10

    init(identity: HostIdentity, store: PairingStore, feed: AudioFeed, tap: SystemAudioTap) {
        self.identity = identity
        self.store = store
        self.feed = feed
        self.tap = tap
    }

    // MARK: Listening

    func start(completion: @escaping (Bool) -> Void) {
        var candidates: [Int] = []
        for p in [store.port, 53800, 53801, 53802, 0] where !candidates.contains(p) { candidates.append(p) }
        queue.async { self.tryListen(candidates, completion) }
    }

    private func tryListen(_ ports: [Int], _ completion: @escaping (Bool) -> Void) {
        guard let port = ports.first else {
            Log.error("no port available")
            return completion(false)
        }
        let tls = NWProtocolTLS.Options()
        let sec = tls.securityProtocolOptions
        sec_protocol_options_set_local_identity(sec, sec_identity_create(identity.identity)!)
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv13)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: tls, tcp: tcp)
        params.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = port == 0 ? try NWListener(using: params) :
                try NWListener(using: params, on: NWEndpoint.Port(rawValue: UInt16(port))!)
        } catch {
            Log.warn("port \(port) unavailable: \(error)")
            return tryListen(Array(ports.dropFirst()), completion)
        }
        var txt = NWTXTRecord()
        txt["id"] = store.hostId
        txt["v"] = "1"
        listener.service = NWListener.Service(name: "Takomic \(MacName.computer)", type: "_takomic._tcp",
                                              domain: nil, txtRecord: txt.data)
        var settled = false
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard !settled else { return }
                settled = true
                self.port = Int(listener.port?.rawValue ?? 0)
                self.store.setPort(self.port)
                Log.info("listening on port \(self.port) (TLS 1.3), Bonjour _takomic._tcp")
                completion(true)
            case let .failed(error):
                listener.cancel()
                if !settled {
                    settled = true
                    Log.warn("port \(port) unavailable: \(error)")
                    self.tryListen(Array(ports.dropFirst()), completion)
                } else {
                    Log.error("listener failed: \(error); restarting")
                    self.queue.asyncAfter(deadline: .now() + 2) { self.tryListen([self.port, 0], { _ in }) }
                }
            default:
                break
            }
        }
        listener.serviceRegistrationUpdateHandler = { change in
            if case let .add(endpoint) = change { Log.info("Bonjour: registered \(endpoint)") }
        }
        listener.newConnectionHandler = { [weak self] c in self?.accept(c) }
        self.listener = listener
        listener.start(queue: queue)
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for c in connections.values { c.abort() }
        }
    }

    private func accept(_ c: NWConnection) {
        let ws = WSConnection(c, queue: queue)
        let key = ObjectIdentifier(ws)
        connections[key] = ws
        ws.onRequest = { [weak self] ws, req in self?.route(ws, req) }
        ws.onClose = { [weak self] in self?.connections.removeValue(forKey: key) }
        ws.start()
    }

    // MARK: Routes

    private func route(_ ws: WSConnection, _ req: HTTPRequest) {
        switch req.path {
        case "/v1/info":
            ws.respond(status: "200 OK", json: ["app": "takomic", "v": 1, "id": store.hostId])
        case "/v1/pair", "/v1/stream", "/v1/invite":
            guard req.method == "GET", req.isWebSocketUpgrade else {
                return ws.respond(status: "400 Bad Request", json: ["error": "websocket_required"])
            }
            let onClose = ws.onClose
            ws.accept(req)
            ws.onClose = onClose
            ws.idleLimit = 15 // the first message must come within 15 s
            ws.onText = { [weak self, weak ws] text in
                guard let self, let ws else { return }
                ws.onText = nil
                let msg = Self.parse(text)
                switch req.path {
                case "/v1/pair": self.handlePair(ws, msg)
                case "/v1/invite": self.handleInvite(ws, msg)
                default: self.handleStream(ws, msg)
                }
            }
            ws.onBinary = { [weak ws] _ in ws?.close(last: ["type": "error", "code": "bad_request"]) }
        default:
            ws.respond(status: "404 Not Found", json: ["error": "not_found"])
        }
    }

    private func handlePair(_ ws: WSConnection, _ msg: [String: Any]?) {
        ws.onBinary = nil
        guard let msg, msg["type"] as? String == "pair" else {
            return ws.close(last: ["type": "error", "code": "bad_request"])
        }
        let deviceName = msg["deviceName"] as? String ?? ""
        guard let secret = store.tryPair(token: msg["token"] as? String ?? "",
                                         deviceId: msg["deviceId"] as? String ?? "", deviceName: deviceName) else {
            Log.warn("pairing rejected from \(ws.remote)")
            return ws.close(last: ["type": "error", "code": "bad_token"])
        }
        let name = store.devices.first { $0.deviceId == msg["deviceId"] as? String }?.name ?? deviceName
        Log.info("paired: \(name) (\(ws.remote))")
        ws.close(last: ["type": "paired", "hostId": store.hostId, "hostName": MacName.computer, "secret": secret])
        onPaired?(name)
    }

    private func handleInvite(_ ws: WSConnection, _ msg: [String: Any]?) {
        ws.onBinary = nil
        guard let msg, msg["type"] as? String == "invite" else {
            return ws.close(last: ["type": "error", "code": "bad_request"])
        }
        guard let device = store.authenticate(deviceId: msg["deviceId"] as? String ?? "",
                                              secret: msg["secret"] as? String ?? "") else {
            Log.warn("invite rejected (unpaired) from \(ws.remote)")
            return ws.close(last: ["type": "error", "code": "unpaired"])
        }
        let (token, expires) = store.newToken()
        Log.info("invite issued to \(device.name)")
        ws.close(last: ["type": "invite", "uri": pairURI(token: token),
                        "expiresIn": Int(expires.timeIntervalSinceNow.rounded())])
    }

    /// The `takomic://pair` URL in a pairing QR code (docs/protocol.md §3.1).
    func pairURI(token: String) -> String {
        func esc(_ s: String) -> String {
            s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn:
                "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s
        }
        return "takomic://pair?v=1&id=\(esc(store.hostId))&n=\(esc(MacName.computer))" +
            "&h=\(esc(Self.localAddresses().joined(separator: ",")))&p=\(port)&fp=\(identity.fingerprint)&t=\(token)"
    }

    // MARK: Streaming (§4)

    private func handleStream(_ ws: WSConnection, _ hello: [String: Any]?) {
        ws.onBinary = nil
        guard let hello, hello["type"] as? String == "hello" else {
            return ws.close(last: ["type": "error", "code": "bad_request"])
        }
        guard let device = store.authenticate(deviceId: hello["deviceId"] as? String ?? "",
                                              secret: hello["secret"] as? String ?? "") else {
            Log.warn("stream rejected (unpaired) from \(ws.remote)")
            return ws.close(last: ["type": "error", "code": "unpaired"])
        }
        let rate = Self.int(hello["sampleRate"]) ?? 48000
        let channels = Self.int(hello["channels"]) ?? 1
        if let fmt = hello["format"] as? String, fmt != "s16le" { return unsupported(ws) }
        guard rate == 48000, channels == 1 else { return unsupported(ws) }

        let me = StreamSession(deviceId: device.deviceId, name: device.name, ws: ws)
        if let cur = current, cur !== me {
            if cur.deviceId == device.deviceId {
                // The same phone reconnected (Wi-Fi blip, wake from sleep...). Its old
                // connection is half-open and would otherwise block it as "busy".
                Log.info("replacing stale stream from \(cur.name)")
                end(cur)
                cur.ws.abort()
            } else if Date().timeIntervalSince(cur.lastMessage) > Self.idleTimeout {
                Log.info("replacing stale stream from \(cur.name)")
                end(cur)
                cur.ws.abort()
            } else {
                Log.warn("stream refused (busy): \(device.name) while \(cur.name) is sending")
                return ws.close(last: ["type": "error", "code": "busy"])
            }
        }
        current = me
        feed.clear()
        feed.start()
        Log.info("streaming from \(device.name) (\(ws.remote))")
        ws.sendJSON(["type": "ready"])
        onStateChanged?()

        ws.idleLimit = Self.idleTimeout
        ws.onIdle = { [weak me] in
            guard let me else { return }
            Log.info("stream from \(me.name) idle for \(Int(Self.idleTimeout)) s; closing")
            me.ws.abort()
        }
        ws.onBinary = { [weak self, weak me] data in
            guard let self, let me else { return }
            self.receiveAudio(me, data)
        }
        ws.onText = { [weak self, weak me] text in
            guard let self, let me else { return }
            self.receiveText(me, Self.parse(text))
        }
        let previousClose = ws.onClose
        ws.onClose = { [weak self, weak me] in
            previousClose?()
            guard let self, let me else { return }
            self.end(me)
        }
        if Self.flag(hello["listen"]) { setListen(me, true) }
    }

    private func unsupported(_ ws: WSConnection) {
        ws.close(last: ["type": "error", "code": "unsupported_format"])
    }

    private func receiveAudio(_ me: StreamSession, _ data: Data) {
        let now = Date()
        me.lastMessage = now
        // A new run of audio (first frame, or after a gap): silence counts from here.
        if me.lastAudio.map({ now.timeIntervalSince($0) > Self.noAudioAfter }) ?? true { me.lastSound = now }
        me.lastAudio = now
        if data.contains(where: { $0 != 0 }) { me.lastSound = now }
        if current === me { feed.write(pcm16: data) }
    }

    private func receiveText(_ me: StreamSession, _ m: [String: Any]?) {
        me.lastMessage = Date()
        switch m?["type"] as? String {
        case "ping":
            checkAudioFlow(me)
            let rx: Double = me.lastAudio.map { (Date().timeIntervalSince($0) * 1000).rounded() } ?? -1
            me.ws.sendJSON([
                "type": "pong",
                "t": Self.number(m?["t"]) ?? 0,
                "buffer_ms": (feed.bufferedMs * 10).rounded() / 10,
                "audio_ok": feed.isReady,
                // How long ago the last audio frame arrived (-1: none yet on this connection).
                "rx_ms": rx,
            ])
        case "listen":
            let on = Self.flag(m?["on"])
            // Turning on sends "listening" once capture is up (subscribe calls back).
            if on && me.listening { me.ws.sendJSON(listenState()) } else { setListen(me, on) }
        default:
            break
        }
    }

    private func end(_ me: StreamSession) {
        if me.listening { setListen(me, false, notify: false) }
        guard current === me else { return }
        current = nil
        feed.stop()
        Log.info("stream ended (\(me.name))")
        onStateChanged?()
    }

    // MARK: Speaker (§4.1)

    private func listenState() -> [String: Any] {
        if let p = tap.problem { return ["type": "listen_error", "code": p] }
        return ["type": "listening", "on": true, "device": tap.deviceName ?? "Mac"]
    }

    private func setListen(_ me: StreamSession, _ on: Bool, notify: Bool = true) {
        guard on != me.listening else { return }
        me.listening = on
        let key = ObjectIdentifier(me)
        if on {
            tap.subscribe(key, queue: queue, frame: { [weak me] frame in
                // At most ~300 ms may queue; newer frames are dropped beyond that (15 x 20 ms).
                guard let me, me.ws.isOpen, me.ws.pendingSends < 15 else { return }
                me.ws.sendBinary(frame)
            }, state: { [weak self, weak me] in
                guard let self, let me, me.listening, me.ws.isOpen else { return }
                me.ws.sendJSON(self.listenState())
            })
            Log.info("speaker: \(me.name) is listening")
        } else {
            tap.unsubscribe(key)
            if notify { me.ws.sendJSON(["type": "listening", "on": false]) }
            Log.info("speaker: \(me.name) stopped listening")
        }
        onStateChanged?()
    }

    // MARK: State for the menu

    struct Snapshot {
        var device: String?
        var flow: AudioFlow
        var listening: Bool
    }

    func snapshot() -> Snapshot {
        guard let c = current else { return Snapshot(device: nil, flow: .none, listening: false) }
        return Snapshot(device: c.name, flow: c.flow, listening: c.listening)
    }

    /// Called on every ping (2 s): logs and shows changes in what arrives.
    private func checkAudioFlow(_ me: StreamSession) {
        let now = Date()
        let lastAudio = me.lastAudio.map { max($0, me.started) } ?? me.started
        let flow: AudioFlow = now.timeIntervalSince(lastAudio) > Self.noAudioAfter ? .pingsOnly
            : now.timeIntervalSince(me.lastSound) > Self.silentAfter ? .zeros : .audio
        if flow == .audio && me.lastAudio == nil { return } // too early to tell
        if flow == me.flow { return }
        me.flow = flow
        switch flow {
        case .pingsOnly: Log.info("no audio from \(me.name) for \(Int(Self.noAudioAfter)) s (connection alive)")
        case .zeros: Log.info("audio from \(me.name) is digital silence for \(Int(Self.silentAfter)) s")
        default: Log.info("audio from \(me.name) arriving")
        }
        onStateChanged?()
    }

    // MARK: Helpers

    static func parse(_ s: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }

    static func flag(_ v: Any?) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false }
    static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
    static func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    /// IPv4 addresses phones can try (LAN, Tailscale, ...), most likely first.
    static func localAddresses() -> [String] {
        var primary: String?
        if let store = SCDynamicStoreCreate(nil, "Takomic" as CFString, nil, nil),
           let g = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] {
            primary = g["PrimaryInterface"] as? String
        }
        var list: [(rank: Int, ip: String)] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            defer { p = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0,
                  let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            if ["bridge", "vmenet", "vnic", "awdl", "llw", "anpi", "ap"].contains(where: { name.hasPrefix($0) }) {
                continue
            }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0,
                              NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("169.254.") || ip.hasPrefix("127.") { continue }
            let tailscale = name.hasPrefix("utun") && isCGNAT(ip)
            list.append((tailscale ? 2 : name == primary ? 0 : 1, ip))
        }
        var seen = Set<String>()
        return list.sorted { $0.rank < $1.rank }.map(\.ip).filter { seen.insert($0).inserted }
    }

    private static func isCGNAT(_ ip: String) -> Bool { // 100.64.0.0/10
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
    }
}

final class StreamSession {
    let deviceId: String
    let name: String
    let ws: WSConnection
    let started = Date()
    var lastMessage = Date()
    var lastAudio: Date?
    var lastSound = Date()
    var flow: AudioFlow = .unknown
    var listening = false

    init(deviceId: String, name: String, ws: WSConnection) {
        self.deviceId = deviceId
        self.name = name
        self.ws = ws
    }
}

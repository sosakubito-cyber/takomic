import CryptoKit
import Foundation
import Network

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String] // lower-cased names

    var isWebSocketUpgrade: Bool {
        headers["upgrade"]?.lowercased() == "websocket" && headers["sec-websocket-key"] != nil
    }
}

/// One TLS connection: reads an HTTP/1.1 request, then either answers it or upgrades it to a
/// WebSocket (RFC 6455, server side). Everything runs on the server's serial queue.
final class WSConnection {
    let connection: NWConnection
    let queue: DispatchQueue
    let remote: String

    var onRequest: ((WSConnection, HTTPRequest) -> Void)?
    var onText: ((String) -> Void)?
    var onBinary: ((Data) -> Void)?
    var onClose: (() -> Void)?
    /// Called when no text or binary message arrived for `idleLimit` seconds.
    var onIdle: (() -> Void)?
    var idleLimit: TimeInterval = 15

    private(set) var isOpen = false // upgraded and not closed
    private(set) var pendingSends = 0
    private var buffer: [UInt8] = []
    private var upgraded = false
    private var finished = false
    private var closeSent = false
    private var message: [UInt8] = []
    private var messageOpcode: UInt8 = 0
    private var lastData = Date()
    private var lastAny = Date()
    private var lastPing = Date()
    private var timer: DispatchSourceTimer?

    static let maxMessage = 64 * 1024
    static let maxHeader = 16 * 1024

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
        if case let .hostPort(host, _) = connection.endpoint {
            var h = "\(host)"
            if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
            if h.hasPrefix("::ffff:") { h = String(h.dropFirst(7)) }
            remote = h
        } else {
            remote = "\(connection.endpoint)"
        }
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.finish()
            default: break
            }
        }
        connection.start(queue: queue)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        receive()
    }

    // MARK: Receiving

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(contentsOf: data)
                self.lastAny = Date()
                if self.upgraded { self.parseFrames() } else { self.parseRequest() }
            }
            if complete || error != nil {
                self.finish()
            } else if !self.finished {
                self.receive()
            }
        }
    }

    private func parseRequest() {
        guard let end = find([13, 10, 13, 10]) else {
            if buffer.count > Self.maxHeader { abort() }
            return
        }
        let head = String(decoding: buffer[..<end], as: UTF8.self)
        buffer.removeFirst(end + 4)
        var lines = head.components(separatedBy: "\r\n")
        let parts = lines.removeFirst().split(separator: " ")
        guard parts.count >= 2 else { return respond(status: "400 Bad Request", json: ["error": "bad_request"]) }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var path = String(parts[1])
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        onRequest?(self, HTTPRequest(method: String(parts[0]), path: path, headers: headers))
    }

    private func find(_ needle: [UInt8]) -> Int? {
        guard buffer.count >= needle.count else { return nil }
        for i in 0...(buffer.count - needle.count) where buffer[i] == needle[0] {
            if Array(buffer[i..<i + needle.count]) == needle { return i }
        }
        return nil
    }

    private func parseFrames() {
        while !finished {
            guard buffer.count >= 2 else { return }
            let b0 = buffer[0], b1 = buffer[1]
            let fin = b0 & 0x80 != 0
            let opcode = b0 & 0x0F
            guard b1 & 0x80 != 0 else { return close(code: 1002) } // clients must mask
            var length = Int(b1 & 0x7F)
            var offset = 2
            if length == 126 {
                guard buffer.count >= 4 else { return }
                length = Int(buffer[2]) << 8 | Int(buffer[3])
                offset = 4
            } else if length == 127 {
                guard buffer.count >= 10 else { return }
                var v: UInt64 = 0
                for i in 2..<10 { v = v << 8 | UInt64(buffer[i]) }
                guard v <= UInt64(Self.maxMessage) else { return close(code: 1009) }
                length = Int(v)
                offset = 10
            }
            guard length <= Self.maxMessage else { return close(code: 1009) }
            guard buffer.count >= offset + 4 + length else { return }
            let mask = Array(buffer[offset..<offset + 4])
            var payload = Array(buffer[(offset + 4)..<(offset + 4 + length)])
            for i in 0..<payload.count { payload[i] ^= mask[i & 3] }
            buffer.removeFirst(offset + 4 + length)
            handleFrame(fin: fin, opcode: opcode, payload: payload)
        }
    }

    private func handleFrame(fin: Bool, opcode: UInt8, payload: [UInt8]) {
        switch opcode {
        case 0x0, 0x1, 0x2:
            if opcode != 0 {
                message = payload
                messageOpcode = opcode
            } else {
                message += payload
            }
            guard message.count <= Self.maxMessage else { return close(code: 1009) }
            guard fin else { return }
            lastData = Date()
            let data = message
            message = []
            if messageOpcode == 0x1 {
                onText?(String(decoding: data, as: UTF8.self))
            } else if messageOpcode == 0x2 {
                onBinary?(Data(data))
            }
        case 0x8:
            if !closeSent { sendFrame(0x8, Data(payload.prefix(2))) }
            closeSent = true
            connection.send(content: nil, isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.abort()
            })
        case 0x9:
            sendFrame(0xA, Data(payload))
        case 0xA:
            break // pong to our keep-alive ping
        default:
            close(code: 1002)
        }
    }

    // MARK: Sending

    func accept(_ request: HTTPRequest) {
        let key = request.headers["sec-websocket-key"] ?? ""
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
            "Sec-WebSocket-Accept: \(Data(digest).base64EncodedString())\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        upgraded = true
        isOpen = true
        lastData = Date()
        lastAny = Date()
        if !buffer.isEmpty { parseFrames() }
    }

    func respond(status: String, json: [String: Any]) {
        let body = Data(jsonString(json).utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n" +
            "Connection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, isComplete: true,
                        completion: .contentProcessed { [weak self] _ in self?.abort() })
    }

    func sendText(_ s: String) { sendFrame(0x1, Data(s.utf8)) }
    func sendJSON(_ o: [String: Any]) { sendText(jsonString(o)) }
    func sendBinary(_ d: Data) { sendFrame(0x2, d) }

    private func sendFrame(_ opcode: UInt8, _ payload: Data) {
        guard !finished, !closeSent else { return }
        var head: [UInt8] = [0x80 | opcode]
        let n = payload.count
        if n < 126 {
            head.append(UInt8(n))
        } else if n < 65536 {
            head += [126, UInt8(n >> 8), UInt8(n & 0xFF)]
        } else {
            head.append(127)
            for i in (0..<8).reversed() { head.append(UInt8((n >> (i * 8)) & 0xFF)) }
        }
        pendingSends += 1
        connection.send(content: Data(head) + payload, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.pendingSends -= 1
            if error != nil { self.abort() }
        })
    }

    /// Sends a last JSON message, then closes the WebSocket normally.
    func close(last: [String: Any]) {
        sendJSON(last)
        close(code: 1000)
    }

    func close(code: UInt16 = 1000) {
        guard !finished else { return }
        if upgraded && !closeSent {
            sendFrame(0x8, Data([UInt8(code >> 8), UInt8(code & 0xFF)]))
            closeSent = true
        }
        isOpen = false
        // Give the close frame a moment to go out; the peer normally closes first.
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.abort() }
    }

    func abort() {
        guard !finished else { return }
        connection.cancel()
        finish()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        isOpen = false
        timer?.cancel()
        timer = nil
        if connection.state != .cancelled { connection.cancel() }
        let cb = onClose
        onClose = nil
        onText = nil
        onBinary = nil
        onRequest = nil
        cb?()
        onIdle = nil
    }

    // MARK: Keep-alive

    private func tick() {
        let now = Date()
        if !upgraded {
            if now.timeIntervalSince(lastAny) > 15 { abort() }
            return
        }
        if now.timeIntervalSince(lastData) > idleLimit {
            lastData = now // report once per period
            if let onIdle { onIdle() } else { abort() }
            return
        }
        // Like the Windows host: ping every 5 s, drop peers that stop answering for 10 s.
        if now.timeIntervalSince(lastAny) > 10 { return abort() }
        if now.timeIntervalSince(lastPing) >= 5 {
            lastPing = now
            sendFrame(0x9, Data())
        }
    }
}

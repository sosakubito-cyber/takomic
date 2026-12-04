import AVFoundation
import Foundation
import os
import UIKit
import UserNotifications

/// Captures the microphone and streams 48 kHz mono Int16 PCM to the paired Windows host
/// (docs/protocol.md) over a certificate-pinned TLS WebSocket. Keeps running in the
/// background (UIBackgroundModes = audio) and tries to resume after interruptions.
final class MicStreamer: NSObject, ObservableObject {
    // MARK: published UI state
    @Published private(set) var isOn = false
    @Published private(set) var statusText = String(localized: "待機中")
    @Published private(set) var isError = false
    @Published private(set) var detailText: String?
    @Published private(set) var linkReady = false      // the PC accepted the stream
    @Published private(set) var rttMs: Double?
    @Published private(set) var bufferMs: Double?
    @Published private(set) var level: Float = 0
    @Published private(set) var pairedHost: PairedHost?
    @Published private(set) var knownHosts: [PairedHost] = []   // every remembered PC, active one included
    @Published private(set) var pairingInProgress = false
    @Published var voiceProcessing: Bool {
        didSet { UserDefaults.standard.set(voiceProcessing, forKey: Keys.vp) }
    }
    @Published var autoStart: Bool {
        didSet { UserDefaults.standard.set(autoStart, forKey: Keys.auto) }
    }
    /// Speaker mode: play the PC's sound on this iPhone. Independent of the mic switch.
    @Published var listen: Bool {
        didSet {
            UserDefaults.standard.set(listen, forKey: Keys.listen)
            if listen != oldValue { listenChanged() }
        }
    }
    @Published private(set) var listening = false        // the PC is sending its sound
    @Published private(set) var listenProblem: String?

    private enum Keys {
        static let vp = "voiceProcessing", auto = "autoStart", listen = "listen"
    }

    /// The connection and audio engine run while the mic or the speaker is on.
    private var active: Bool { isOn || listen }
    private var isDemo = false
    private static let resumeNotificationID = "mic-stopped"

    // MARK: audio
    private var engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000,
                                          channels: 1, interleaved: true)!
    private var audioRunning = false
    private var inputTapped = false
    private let speaker = SpeakerOutput()
    private var speakerNode: AVAudioSourceNode?
    private var lastRebuild = Date.distantPast
    private var restartTimer: Timer?
    private var restartAttempts = 0
    /// Voice processing is on in the running engine. It routes playback to the iPhone's own
    /// speaker even when Bluetooth headphones are connected (it cannot use A2DP), so it is left
    /// off while the PC's sound plays into headphones: there is no echo to remove then.
    private var vpEngaged = false
    private var routeRebuild: DispatchWorkItem?

    // MARK: audio watchdog
    // "送信中" must mean audio is really leaving the phone. The engine can stop on its own
    // (a configuration change right after a start), the microphone can deliver no buffers or
    // only digital zeros, and the send side can stall while pings still get through. The
    // watchdog checks once a second and rebuilds the engine; the PC's pong (rx_ms) catches
    // the send side.
    private struct TapClock { var lastBuffer: TimeInterval; var lastSound: TimeInterval }
    private let tapClock = OSAllocatedUnfairLock(
        initialState: TapClock(lastBuffer: Date().timeIntervalSince1970, lastSound: Date().timeIntervalSince1970))
    private var watchdog: Timer?
    private var readyAt = Date.distantPast
    private var interruptedAt: Date?
    private var lastZeroRecovery = Date.distantPast
    private var sendStalls = 0
    private static let log = Logger(subsystem: "jp.shibehasu.koemic", category: "audio")

    // MARK: network
    private lazy var urlSession = URLSession(configuration: .ephemeral, delegate: self,
                                             delegateQueue: OperationQueue.main)
    private var secret: String?
    private var expectedFingerprint: String?   // pinned fingerprint for the current connection
    private var pinMismatch = false            // a server presented a different certificate
    private var hostBusy = false               // another phone is streaming to the PC
    private var task: URLSessionWebSocketTask?
    private var ready = false
    private var hostIndex = 0
    private var failuresThisRound = 0
    private var reconnectAttempt = 0
    private var pingTimer: Timer?
    private let discovery = Discovery()
    private var discovering = false
    private let sendQueue = DispatchQueue(label: "takomic.send")
    private var pending = Data()           // touched only on sendQueue
    private var inFlight = 0               // touched only on sendQueue
    private var sendTask: URLSessionWebSocketTask?  // touched only on sendQueue
    private let chunkBytes = 1920          // 20 ms at 48 kHz Int16 mono

    override init() {
        let d = UserDefaults.standard
        voiceProcessing = d.object(forKey: Keys.vp) as? Bool ?? true
        autoStart = d.object(forKey: Keys.auto) as? Bool ?? true
        listen = d.object(forKey: Keys.listen) as? Bool ?? false
        super.init()
        if ProcessInfo.processInfo.arguments.contains("-TakomicDemoStreaming") {
            startDemo()   // App Store screenshots in the simulator: no mic, no network
            return
        }
        if let (host, secret) = PairingStore.load() {
            pairedHost = host
            self.secret = secret
        }
        knownHosts = PairingStore.all()
        #if DEBUG
        // Simulator tests: pair without the "Open in Takomic?" prompt of `simctl openurl`.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-TakomicPairURL"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
            DispatchQueue.main.async { self.pair(with: url) }
        }
        #endif
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onInterruption(_:)),
                       name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(onRouteChange(_:)),
                       name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(onMediaReset(_:)),
                       name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        nc.addObserver(self, selector: #selector(onBecameActive(_:)),
                       name: UIApplication.didBecomeActiveNotification, object: nil)
        if pairedHost != nil {
            DispatchQueue.main.async {
                if self.autoStart {
                    self.start()
                } else if self.listen {
                    self.listenChanged()
                }
            }
        }
    }

    // MARK: pairing

    /// Pairs with the host described by a scanned `takomic://pair` URL.
    func pair(with url: URL) {
        guard let offer = PairingOffer(url: url) else {
            setStatus("Takomic の QR コードではないようです", error: true)
            return
        }
        isOn = false
        teardown()
        pairingInProgress = true
        pinMismatch = false
        setStatus("「\(offer.hostName)」とつないでいます…\n「ローカルネットワーク」の許可を求められたら「許可」を押してください")
        tryPair(offer, index: 0, round: 0)
    }

    /// Tries every address in the QR code; repeats the whole list a few times, because the
    /// very first attempt fails while iOS is still showing the Local Network permission prompt.
    private func tryPair(_ offer: PairingOffer, index: Int, round: Int) {
        guard index < offer.hosts.count else {
            if round < 4 && !pinMismatch {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    guard let self, self.pairingInProgress else { return }
                    self.tryPair(offer, index: 0, round: round + 1)
                }
                return
            }
            pairingInProgress = false
            if pinMismatch {
                setStatus("PC の鍵が QR コードと一致しませんでした。別の機器に接続した可能性があります。PC で新しい QR コードを出してやり直してください",
                          error: true)
            } else {
                setStatus("PC に届きませんでした。同じ Wi-Fi につながっているか、PC の Takomic が動いているか、iPhone の「設定 → プライバシーとセキュリティ → ローカルネットワーク」で Takomic がオンかを確かめてください",
                          error: true)
            }
            return
        }
        guard let url = URL(string: "wss://\(offer.hosts[index]):\(offer.port)/v1/pair") else {
            tryPair(offer, index: index + 1, round: round)
            return
        }
        expectedFingerprint = offer.fingerprint
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        let t = urlSession.webSocketTask(with: req)
        t.resume()
        let msg: [String: Any] = ["type": "pair", "v": 1, "token": offer.token,
                                  "deviceId": PairingStore.deviceId, "deviceName": UIDevice.current.name]
        t.send(.string(Self.json(msg))) { _ in }
        t.receive { [weak self] result in
            guard let self else { return }
            t.cancel(with: .normalClosure, reason: nil)
            switch result {
            case .success(.string(let s)):
                let obj = Self.parse(s)
                if obj?["type"] as? String == "paired", let secret = obj?["secret"] as? String {
                    // The address that worked goes first.
                    var hosts = offer.hosts
                    hosts.swapAt(0, index)
                    let host = PairedHost(hostId: offer.hostId,
                                          hostName: obj?["hostName"] as? String ?? offer.hostName,
                                          hosts: hosts, port: offer.port, fingerprint: offer.fingerprint)
                    PairingStore.save(host, secret: secret)
                    self.knownHosts = PairingStore.all()
                    self.pairedHost = host
                    self.secret = secret
                    self.pairingInProgress = false
                    self.setStatus("「\(host.hostName)」とつながりました")
                    self.start()
                } else if obj?["code"] as? String == "bad_token" {
                    self.pairingInProgress = false
                    self.setStatus("QR コードの期限が切れているか、すでに使われています。PC で新しい QR コードを出してください",
                                   error: true)
                } else {
                    self.tryPair(offer, index: index + 1, round: round)
                }
            default:
                self.tryPair(offer, index: index + 1, round: round)
            }
        }
    }

    // MARK: inviting another phone

    enum InviteError: Error { case unpaired, oldHost, unreachable }

    /// Asks the paired PC for a one-time `takomic://pair` URL that another phone can scan from
    /// this screen (docs/protocol.md §3.3). Tries each known address of the PC in turn.
    func requestInvite(_ done: @escaping (Result<(uri: URL, expiresIn: Int), InviteError>) -> Void) {
        guard let host = pairedHost, let secret, !host.hosts.isEmpty else { done(.failure(.unpaired)); return }
        tryInvite(host, secret: secret, index: 0, sawOldHost: false, done)
    }

    private func tryInvite(_ host: PairedHost, secret: String, index: Int, sawOldHost: Bool,
                           _ done: @escaping (Result<(uri: URL, expiresIn: Int), InviteError>) -> Void) {
        guard index < host.hosts.count else { done(.failure(sawOldHost ? .oldHost : .unreachable)); return }
        guard let url = URL(string: "wss://\(host.hosts[index]):\(host.port)/v1/invite") else {
            tryInvite(host, secret: secret, index: index + 1, sawOldHost: sawOldHost, done)
            return
        }
        expectedFingerprint = host.fingerprint   // the same PC the stream connection pins
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        let t = urlSession.webSocketTask(with: req)
        t.resume()
        let msg: [String: Any] = ["type": "invite", "v": 1, "deviceId": PairingStore.deviceId, "secret": secret]
        t.send(.string(Self.json(msg))) { _ in }
        t.receive { [weak self] result in
            guard let self else { return }
            // A PC older than Takomic 0.2.5 has no /v1/invite and answers the upgrade with 404.
            let old = (t.response as? HTTPURLResponse)?.statusCode == 404
            t.cancel(with: .normalClosure, reason: nil)
            if case .success(.string(let s)) = result, let obj = Self.parse(s) {
                if obj["type"] as? String == "invite", let u = (obj["uri"] as? String).flatMap(URL.init(string:)) {
                    done(.success((u, obj["expiresIn"] as? Int ?? 300)))
                    return
                }
                if obj["code"] as? String == "unpaired" { done(.failure(.unpaired)); return }
            }
            self.tryInvite(host, secret: secret, index: index + 1, sawOldHost: sawOldHost || old, done)
        }
    }

    /// Forgets the active PC. If other PCs are remembered, switches to the next one (mic off).
    func unpair() {
        guard let current = pairedHost else { return }
        isOn = false
        teardown()
        PairingStore.remove(current.hostId)
        knownHosts = PairingStore.all()
        if let (next, s) = PairingStore.load() {
            pairedHost = next
            secret = s
            setStatus("「\(current.hostName)」の登録を解除しました")
        } else {
            pairedHost = nil
            secret = nil
            setStatus("PC との登録を解除しました")
        }
    }

    /// Forgets a PC that is not the active one.
    func forget(_ hostId: String) {
        guard hostId != pairedHost?.hostId else { unpair(); return }
        PairingStore.remove(hostId)
        knownHosts = PairingStore.all()
    }

    /// Connects to another remembered PC. The mic and "Hear the PC" stay as they were.
    func switchTo(_ hostId: String) {
        guard hostId != pairedHost?.hostId, !isDemo,
              let host = PairingStore.all().first(where: { $0.hostId == hostId }),   // freshest addresses
              let s = PairingStore.secret(for: hostId) else { return }
        let wasOn = isOn
        isOn = false
        teardown()
        PairingStore.setActive(hostId)
        pairedHost = host
        secret = s
        pinMismatch = false
        hostBusy = false
        reconnectAttempt = 0
        setStatus("「\(host.hostName)」に切り替えました")
        if wasOn {
            start()
        } else if listen {
            listenChanged()
        }
    }

    // MARK: public controls

    /// Mic on (the takoyaki).
    func start() {
        guard !isOn, pairedHost != nil, !isDemo else { return }
        isOn = true
        restartAttempts = 0
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        AVAudioApplication.requestRecordPermission { granted in
            DispatchQueue.main.async {
                guard granted else {
                    self.isOn = false
                    self.setStatus("マイクの使用が許可されていません（設定 → Takomic）", error: true)
                    return
                }
                guard self.isOn else { return }
                self.rebuildAudio()
                self.ensureConnected()
            }
        }
    }

    /// Mic off. The speaker (if on) keeps playing the PC's sound.
    func stop() {
        guard !isDemo else { return }
        isOn = false
        level = 0
        if listen {
            rebuildAudio()        // drop the microphone, keep playback
            updateStatus()
        } else {
            teardown()
        }
    }

    /// Everything off: audio, connection, discovery.
    private func teardown() {
        restartTimer?.invalidate(); restartTimer = nil
        watchdog?.invalidate(); watchdog = nil
        stopAudio()
        disconnect()
        discovery.stop()
        discovering = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        cancelResumeNotification()
        level = 0
        detailText = nil
        listening = false
        speaker.reset()
        setStatus("停止中")
    }

    private func ensureConnected() {
        guard active, task == nil, !discovering else { return }
        hostIndex = 0
        failuresThisRound = 0
        connect()
    }

    private func listenChanged() {
        guard pairedHost != nil, !isDemo else { return }
        listenProblem = nil
        if listen {
            speaker.reset()
            rebuildAudio()
            if let t = task, ready {
                t.send(.string("{\"type\":\"listen\",\"on\":true}")) { _ in }
            } else {
                ensureConnected()
            }
        } else {
            listening = false
            if let t = task, ready {
                t.send(.string("{\"type\":\"listen\",\"on\":false}")) { _ in }
            }
            if isOn {
                rebuildAudio()
                updateStatus()
            } else {
                teardown()
            }
        }
    }

    // MARK: audio engine

    private func configureSession() throws {
        let s = AVAudioSession.sharedInstance()
        if isOn {
            // mixWithOthers: music/video in other apps does not stop the mic.
            try s.setCategory(.playAndRecord, mode: .default,
                              options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            // Speaker only: plain playback, so iOS shows no recording indicator.
            try s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try? s.setPreferredSampleRate(48000)
        try? s.setPreferredIOBufferDuration(0.02)
        try s.setActive(true)
        Self.log.notice("""
            session active: route=\(s.currentRoute.inputs.map { "\($0.portName)[\($0.portType.rawValue)]" }.joined(separator: ","), privacy: .public)->\
            \(s.currentRoute.outputs.map { "\($0.portName)[\($0.portType.rawValue)]" }.joined(separator: ","), privacy: .public) \
            inputs=\((s.availableInputs ?? []).map { "\($0.portName)[\($0.portType.rawValue)]" }.joined(separator: ","), privacy: .public)
            """)
    }

    /// A fresh engine: whether the microphone is used decides the session category and the
    /// voice-processing I/O, which cannot be changed on a running engine.
    private func rebuildAudio() {
        lastRebuild = Date()
        let now = lastRebuild.timeIntervalSince1970
        tapClock.withLock { $0 = TapClock(lastBuffer: now, lastSound: now) }
        stopAudio()
        NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange,
                                                  object: nil)
        if vpEngaged {
            // Release voice processing first, so the session route below shows the real
            // output (Bluetooth headphones) and not the speaker voice processing forced.
            try? engine.inputNode.setVoiceProcessingEnabled(false)
            vpEngaged = false
        }
        engine = AVAudioEngine()
        speakerNode = nil
        startAudioOrRetry()
        startWatchdog()
    }

    private func startWatchdog() {
        guard watchdog == nil, !isDemo else { return }
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.checkAudio()
        }
    }

    private func checkAudio() {
        guard active else { watchdog?.invalidate(); watchdog = nil; return }
        guard restartTimer == nil else { return }   // a retry loop is already in charge
        if !audioRunning {
            // An interruption that never reported its end (it happens): try again later.
            if let t = interruptedAt, Date().timeIntervalSince(t) > 5 {
                interruptedAt = nil
                Self.log.notice("interruption without an end; restarting audio")
                startAudioOrRetry()
            }
            return
        }
        if Date().timeIntervalSince(lastRebuild) < 3 {
            if !engine.isRunning { Self.log.notice("engine not running \(String(format: "%.1f", Date().timeIntervalSince(self.lastRebuild)), privacy: .public) s after start") }
            return
        }
        if !engine.isRunning {
            restartEngine("engine found stopped")
            return
        }
        guard isOn else { return }
        let now = Date().timeIntervalSince1970
        let c = tapClock.withLock { $0 }
        if now - c.lastBuffer > 2 {
            recoverAudio("no microphone buffers for 2 s")
        } else if now - c.lastSound > 10, Date().timeIntervalSince(lastZeroRecovery) > 30 {
            lastZeroRecovery = Date()
            recoverAudio("microphone delivers digital silence")
        }
    }

    private func recoverAudio(_ why: String) {
        Self.log.notice("restarting audio: \(why, privacy: .public)")
        rebuildAudio()
    }

    /// Restart the existing engine after it stopped itself (configuration change). Falls back
    /// to a full rebuild if that fails or keeps happening.
    private var engineRestarts: [Date] = []
    private func restartEngine(_ why: String) {
        let now = Date()
        engineRestarts = engineRestarts.filter { now.timeIntervalSince($0) < 10 } + [now]
        if engineRestarts.count > 5 {
            engineRestarts.removeAll()
            recoverAudio("\(why) keeps stopping the engine")
            return
        }
        do {
            if isOn {
                let input = engine.inputNode
                let fmt = input.outputFormat(forBus: 0)
                guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
                    recoverAudio("no input format after \(why)")
                    return
                }
                input.removeTap(onBus: 0)
                converter = AVAudioConverter(from: fmt, to: outFormat)
                input.installTap(onBus: 0, bufferSize: 960, format: fmt) { [weak self] buf, _ in
                    self?.process(buf)
                }
                inputTapped = true
            }
            let t = now.timeIntervalSince1970
            tapClock.withLock { $0 = TapClock(lastBuffer: t, lastSound: t) }
            engine.prepare()
            try engine.start()
            Self.log.notice("engine restarted after \(why, privacy: .public): running=\(self.engine.isRunning, privacy: .public)")
        } catch {
            recoverAudio("restart after \(why) failed: \(error.localizedDescription)")
        }
    }

    /// The PC reports how long ago its last audio frame arrived. If pings arrive but audio
    /// does not while the microphone here is fine, the send side is stuck: reconnect.
    private func checkDelivery(rxMs: Double) {
        let settled = Date().timeIntervalSince(readyAt) > 4 && Date().timeIntervalSince(lastRebuild) > 4
        let lastBuffer = tapClock.withLock { $0.lastBuffer }
        let micFine = Date().timeIntervalSince1970 - lastBuffer < 1
        guard isOn, audioRunning, engine.isRunning, settled, micFine else { sendStalls = 0; return }
        sendStalls = (rxMs < 0 || rxMs > 3000) ? sendStalls + 1 : 0
        guard sendStalls >= 2 else { return }
        sendStalls = 0
        Self.log.notice("PC gets pings but no audio (rx_ms \(rxMs, privacy: .public)); reconnecting")
        disconnect()
        ensureConnected()
    }

    private func startAudio() throws {
        if audioRunning && engine.isRunning { return }
        guard active else { return }
        try configureSession()
        if isOn {
            let input = engine.inputNode
            // With voice processing, iOS also removes our own playback (the PC's sound) from
            // the microphone, so the PC does not hear itself. Not while that sound goes to
            // headphones: voice processing would pull it back to the iPhone's speaker.
            let toHeadphones = listen && Self.headphoneOutput(AVAudioSession.sharedInstance().currentRoute)
            let useVP = voiceProcessing && !toHeadphones
            if toHeadphones && voiceProcessing {
                Self.log.notice("headphones connected: voice processing left off so the PC's sound plays there")
            }
            if input.isVoiceProcessingEnabled != useVP {
                try? input.setVoiceProcessingEnabled(useVP)
            }
            vpEngaged = input.isVoiceProcessingEnabled
            if useVP {
                var duck = AVAudioVoiceProcessingOtherAudioDuckingConfiguration()
                duck.enableAdvancedDucking = false
                duck.duckingLevel = .min
                input.voiceProcessingOtherAudioDuckingConfiguration = duck
                input.isVoiceProcessingInputMuted = false   // a muted VP input sends only zeros
            }
            let inFormat = input.outputFormat(forBus: 0)
            guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
                throw NSError(domain: "Takomic", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: String(localized: "マイクが使えません")])
            }
            converter = AVAudioConverter(from: inFormat, to: outFormat)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 960, format: inFormat) { [weak self] buf, _ in
                self?.process(buf)
            }
            inputTapped = true
        }
        if let old = speakerNode {
            engine.detach(old)
            speakerNode = nil
        }
        if listen {
            let node = speaker.makeNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: SpeakerOutput.format)
            speakerNode = node
        }
        NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange,
                                                  object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onEngineConfigChange(_:)),
                                               name: .AVAudioEngineConfigurationChange,
                                               object: engine)
        engine.prepare()
        try engine.start()
        audioRunning = true
        let session = AVAudioSession.sharedInstance()
        Self.log.notice("""
            engine started: running=\(self.engine.isRunning, privacy: .public) mic=\(self.isOn, privacy: .public) \
            vp=\(self.vpEngaged, privacy: .public) listen=\(self.listen, privacy: .public) \
            category=\(session.category.rawValue, privacy: .public) \
            route=\(session.currentRoute.inputs.map(\.portName).joined(separator: ","), privacy: .public)->\
            \(session.currentRoute.outputs.map(\.portName).joined(separator: ","), privacy: .public)
            """)
    }

    private func stopAudio() {
        if inputTapped {
            engine.inputNode.removeTap(onBus: 0)
            inputTapped = false
        }
        engine.stop()
        audioRunning = false
    }

    /// Start audio now, or keep retrying (e.g. while another app holds the mic).
    private func startAudioOrRetry() {
        guard active else { return }
        do {
            try startAudio()
            restartTimer?.invalidate(); restartTimer = nil
            restartAttempts = 0
            cancelResumeNotification()
            updateStatus()
        } catch {
            audioRunning = false
            restartAttempts += 1
            setStatus(isOn ? "マイクを再開できません（他のアプリが使用中かもしれません）" : "音を再生できません。しばらくして自動で再試行します",
                      error: true)
            if UIApplication.shared.applicationState != .active && restartAttempts == 1 {
                postResumeNotification()
            }
            scheduleAudioRetry()
        }
    }

    private func scheduleAudioRetry() {
        guard active, restartTimer == nil else { return }
        restartTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.active || (self.audioRunning && self.engine.isRunning) {
                self.restartTimer?.invalidate(); self.restartTimer = nil
                return
            }
            self.startAudioOrRetry()
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        let now = Date().timeIntervalSince1970
        var peak: Float = 0
        if let ch = buffer.floatChannelData?[0] {
            for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(ch[i])) }
            DispatchQueue.main.async { self.level = peak }
        }
        tapClock.withLock {
            $0.lastBuffer = now
            if peak > 0 { $0.lastSound = now }
        }
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard err == nil, out.frameLength > 0, let p = out.int16ChannelData?[0] else { return }
        let data = Data(bytes: p, count: Int(out.frameLength) * 2)
        sendQueue.async { self.enqueue(data) }
    }

    // MARK: sending (sendQueue)

    private func enqueue(_ data: Data) {
        guard let t = sendTask else { pending.removeAll(); return }
        pending.append(data)
        while pending.count >= chunkBytes {
            let chunk = pending.prefix(chunkBytes)
            pending.removeFirst(chunkBytes)
            if inFlight > 25 { continue }  // network stalled: drop instead of piling up latency
            inFlight += 1
            t.send(.data(Data(chunk))) { [weak self] _ in
                self?.sendQueue.async { self?.inFlight -= 1 }
            }
        }
    }

    // MARK: WebSocket

    private func connect() {
        guard active, let host = pairedHost, let secret else { return }
        if host.hosts.isEmpty { rediscover(); return }
        let ip = host.hosts[hostIndex % host.hosts.count]
        guard let url = URL(string: "wss://\(ip):\(host.port)/v1/stream") else { return }
        expectedFingerprint = host.fingerprint
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        let t = urlSession.webSocketTask(with: req)
        task = t
        ready = false
        t.resume()
        let hello: [String: Any] = ["type": "hello", "v": 1, "deviceId": PairingStore.deviceId,
                                    "secret": secret, "sampleRate": 48000, "format": "s16le", "channels": 1,
                                    "listen": listen]
        t.send(.string(Self.json(hello))) { _ in }
        receive(on: t)
        if reconnectAttempt == 0 {
            setStatus("「\(host.hostName)」に接続中…")
        }
    }

    private func receive(on t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self, t === self.task else { return }
            switch result {
            case .success(.string(let s)):
                self.handleMessage(s, on: t)
                if t === self.task { self.receive(on: t) }
            case .success(.data(let d)):
                if self.listen { self.speaker.push(d) }   // the PC's sound (speaker mode)
                self.receive(on: t)
            case .success:
                self.receive(on: t)
            case .failure:
                self.connectionLost(t)
            }
        }
    }

    private func handleMessage(_ s: String, on t: URLSessionWebSocketTask) {
        guard let obj = Self.parse(s), let type = obj["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            linkReady = true
            hostBusy = false
            reconnectAttempt = 0
            failuresThisRound = 0
            promoteCurrentHost()
            readyAt = Date()
            sendStalls = 0
            sendQueue.async { self.sendTask = t; self.pending.removeAll(); self.inFlight = 0 }
            startPings()
            updateStatus()
        case "pong":
            if let sent = obj["t"] as? Double {
                let rtt = Date().timeIntervalSince1970 * 1000 - sent
                let buf = obj["buffer_ms"] as? Double ?? 0
                detailText = String(format: "往復 %.0f ms ／ PC側バッファ %.0f ms", rtt, buf)
                rttMs = rtt
                bufferMs = buf
            }
            if let rx = obj["rx_ms"] as? Double { checkDelivery(rxMs: rx) }
        case "listening":
            listening = obj["on"] as? Bool ?? false
            listenProblem = nil
            updateStatus()
        case "listen_error":
            listening = false
            listenProblem = obj["code"] as? String == "default_is_cable"
                ? String(localized: "PC の音の出力先が CABLE Input です。Windows でスピーカーに戻してください")
                : String(localized: "PC の音を取り込めませんでした")
            updateStatus()
        case "error":
            switch obj["code"] as? String {
            case "unpaired":
                task = nil
                t.cancel(with: .normalClosure, reason: nil)
                let name = pairedHost?.hostName ?? "PC"
                unpair()
                setStatus("「\(name)」での登録が解除されています。PC で QR コードを出して、もう一度つないでください",
                          error: true)
            case "busy":
                hostBusy = true
                setStatus("別のスマホが送信中です（そちらが止まると自動で切り替わります）", error: true)
            default:
                break
            }
        default:
            break
        }
    }

    /// Moves the address that just worked to the front of the stored list.
    private func promoteCurrentHost() {
        guard var host = pairedHost, !host.hosts.isEmpty else { return }
        let i = hostIndex % host.hosts.count
        if i != 0 {
            let ip = host.hosts.remove(at: i)
            host.hosts.insert(ip, at: 0)
            hostIndex = 0
            pairedHost = host
            PairingStore.save(host)
        }
    }

    private func connectionLost(_ t: URLSessionWebSocketTask) {
        guard t === task else { return }
        let wasReady = ready
        ready = false
        linkReady = false
        rttMs = nil
        bufferMs = nil
        sendQueue.async { self.sendTask = nil; self.pending.removeAll(); self.inFlight = 0 }
        pingTimer?.invalidate(); pingTimer = nil
        task = nil
        listening = false
        speaker.reset()
        guard active, let host = pairedHost else { return }
        if hostBusy {
            // The PC is reachable but another phone is sending: wait and try the same address.
            hostBusy = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, self.active, self.task == nil, !self.discovering else { return }
                self.connect()
            }
            return
        }
        if !wasReady {
            // Try the next stored address; after a full round, look the PC up again via Bonjour.
            hostIndex += 1
            failuresThisRound += 1
            if failuresThisRound >= max(1, host.hosts.count) {
                failuresThisRound = 0
                rediscover()
                return
            }
            connect()
            return
        }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        let delay = min(5.0, 0.5 * pow(2.0, Double(reconnectAttempt)))
        reconnectAttempt += 1
        setStatus("PC に再接続しています…", error: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.active, self.task == nil, !self.discovering else { return }
            self.connect()
        }
    }

    private func rediscover() {
        guard let host = pairedHost, !discovering else { return }
        discovering = true
        setStatus("「\(host.hostName)」を探しています…", error: true)
        discovery.find(hostId: host.hostId) { [weak self] ips in
            guard let self else { return }
            self.discovering = false
            guard self.active, var h = self.pairedHost else { return }
            let new = ips.filter { !h.hosts.contains($0) }
            if !new.isEmpty {
                h.hosts.insert(contentsOf: new, at: 0)
                h.hosts = Array(h.hosts.prefix(8))
                self.pairedHost = h
                PairingStore.save(h)
            }
            self.hostIndex = 0
            self.scheduleReconnect()
        }
    }

    private func disconnect() {
        pingTimer?.invalidate(); pingTimer = nil
        let t = task
        task = nil
        ready = false
        linkReady = false
        rttMs = nil
        bufferMs = nil
        sendQueue.async { self.sendTask = nil; self.pending.removeAll(); self.inFlight = 0 }
        t?.cancel(with: .normalClosure, reason: nil)
    }

    private func startPings() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, let t = self.task, self.ready else { return }
            let now = Date().timeIntervalSince1970 * 1000
            t.send(.string("{\"type\":\"ping\",\"t\":\(now)}")) { _ in }
        }
    }

    // MARK: status

    private func updateStatus() {
        guard active else { return }
        if !audioRunning {
            setStatus(isOn ? "マイクを再開できません（他のアプリが使用中かもしれません）" : "音を再生できません。しばらくして自動で再試行します",
                      error: true)
        } else if hostBusy {
            setStatus("別のスマホが送信中です（そちらが止まると自動で切り替わります）", error: true)
        } else if ready {
            setStatus(isOn ? "送信中" : "PC の音を再生中")
        } else {
            setStatus("PC に接続中…")
        }
    }

    /// Status lines are localized here (Localizable.xcstrings, Japanese source, English).
    private func setStatus(_ s: String.LocalizationValue, error: Bool = false) {
        statusText = String(localized: s)
        isError = error
    }

    // MARK: notifications

    private func postResumeNotification() {
        let c = UNMutableNotificationContent()
        c.title = String(localized: "Takomic のマイクが止まっています")
        c.body = String(localized: "タップするとマイクを再開します")
        c.sound = .default
        let req = UNNotificationRequest(identifier: Self.resumeNotificationID, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    private func cancelResumeNotification() {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [Self.resumeNotificationID])
        c.removeDeliveredNotifications(withIdentifiers: [Self.resumeNotificationID])
    }

    // MARK: system events

    @objc private func onInterruption(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        DispatchQueue.main.async {
            guard self.active else { return }
            switch type {
            case .began:
                self.interruptedAt = Date()
                self.audioRunning = false
                self.level = 0
                self.setStatus(self.isOn ? "他のアプリがマイクを使用中（終わったら自動で再開します）"
                                         : "他のアプリが音声を使用中（終わったら自動で再開します）", error: true)
            case .ended:
                self.interruptedAt = nil
                self.startAudioOrRetry()
            @unknown default:
                break
            }
        }
    }

    @objc private func onEngineConfigChange(_ n: Notification) {
        // Route or format changed (e.g. AirPods connected): rebuild the tap and playback.
        // Starting an engine can itself report a change; ignore those to avoid a loop.
        // The engine is stopped when this arrives. With voice processing it arrives ~0.4 s after
        // every start (seen on iPhone 13, iOS 26, mic + speaker on): rebuilding the engine only
        // repeats it, so restart the same engine with the tap reinstalled for the new format.
        DispatchQueue.main.async {
            let since = Date().timeIntervalSince(self.lastRebuild)
            Self.log.notice("engine configuration change \(String(format: "%.2f", since), privacy: .public) s after start; running=\(self.engine.isRunning, privacy: .public)")
            guard self.active, self.audioRunning, !self.engine.isRunning else { return }
            self.restartEngine("configuration change")
        }
    }

    /// Headphones or a Bluetooth audio device: the PC's sound should play there.
    private static func headphoneOutput(_ route: AVAudioSessionRouteDescription) -> Bool {
        route.outputs.contains { [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .headphones].contains($0.portType) }
    }

    @objc private func onRouteChange(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        Self.log.notice("route change reason=\(raw, privacy: .public) outputs=\(outs.map { "\($0.portName)[\($0.portType.rawValue)]" }.joined(separator: ","), privacy: .public)")
        guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async {
            // Mic and speaker both on: whether voice processing may run depends on where the
            // PC's sound goes, so start again with the new device. Speaker only (playback
            // category) already follows the system's output by itself.
            guard self.active, self.isOn, self.listen, !self.isDemo else { return }
            Self.log.notice("audio device \(reason == .newDeviceAvailable ? "connected" : "disconnected", privacy: .public); restarting audio")
            self.routeRebuild?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.active, self.isOn, self.listen else { return }
                self.rebuildAudio()
                self.updateStatus()
            }
            self.routeRebuild = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    @objc private func onMediaReset(_ n: Notification) {
        DispatchQueue.main.async {
            self.engine = AVAudioEngine()
            self.speakerNode = nil
            self.inputTapped = false
            self.vpEngaged = false
            self.audioRunning = false
            if self.active { self.startAudioOrRetry() }
        }
    }

    @objc private func onBecameActive(_ n: Notification) {
        guard active else { return }
        if !(audioRunning && engine.isRunning) { startAudioOrRetry() }
        if task == nil && !discovering { connect() }
    }

    // MARK: demo (screenshots)

    private var demoTimer: Timer?

    private func startDemo() {
        isDemo = true
        pairedHost = PairedHost(hostId: "demo", hostName: "DESKTOP-PC", hosts: ["192.168.1.20"],
                                port: 53800, fingerprint: String(repeating: "0", count: 64))
        knownHosts = [pairedHost!, PairedHost(hostId: "demo2", hostName: "LAPTOP", hosts: ["192.168.1.21"],
                                              port: 53800, fingerprint: String(repeating: "0", count: 64))]
        isOn = true
        linkReady = true
        rttMs = 12
        bufferMs = 38
        setStatus("送信中")
        var phase = 0.0
        demoTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            phase += 0.35
            self?.level = Float(0.18 + 0.14 * sin(phase) + 0.08 * sin(phase * 2.7))
        }
    }

    // MARK: helpers

    private static func json(_ o: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    private static func parse(_ s: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]
    }
}

extension MicStreamer: URLSessionTaskDelegate, URLSessionWebSocketDelegate {
    // Certificate pinning: only the paired host's certificate is accepted.
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        pin(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        pin(challenge, completionHandler)
    }

    private func pin(_ challenge: URLAuthenticationChallenge,
                     _ completionHandler: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (d, c) = CertificatePinning.evaluate(challenge, expected: expectedFingerprint)
        if d == .cancelAuthenticationChallenge,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            pinMismatch = true
        }
        completionHandler(d, c)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        connectionLost(webSocketTask)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let t = task as? URLSessionWebSocketTask { connectionLost(t) }
    }
}

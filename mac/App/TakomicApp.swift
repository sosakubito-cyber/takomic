import AppKit
import ServiceManagement
import SwiftUI

@main
struct TakomicApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = HostModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(model)
        } label: {
            Image(systemName: model.menuSymbol)
        }
        Window(L("スマホをつなぐ", "Connect a phone"), id: "pair") {
            PairView().environmentObject(model)
        }
        .windowResizability(.contentSize)
        Window(L("つないだスマホ", "Paired phones"), id: "devices") {
            DevicesView().environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // One Takomic per user: a second copy hands over to the first and quits.
        let me = NSRunningApplication.current
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first(where: { $0.processIdentifier != me.processIdentifier }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }
        HostModel.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HostModel.shared.shutdown()
    }
}

/// Everything the menu and windows show. Lives on the main thread.
final class HostModel: ObservableObject {
    static let shared = HostModel()

    @Published private(set) var started = false
    @Published private(set) var startError: String?
    @Published private(set) var activeDevice: String?
    @Published private(set) var flow: AudioFlow = .none
    @Published private(set) var listening = false
    @Published private(set) var devices: [PairedDevice] = []
    @Published private(set) var driverInstalled = false
    @Published private(set) var launchAtLogin = false
    @Published private(set) var lastPaired: String?

    private(set) var server: StreamServer?
    let store = PairingStore()
    private let feed = AudioFeed()
    private let tap = SystemAudioTap()

    var menuSymbol: String {
        if !driverInstalled || startError != nil { return "mic.slash" }
        if activeDevice != nil { return flow == .pingsOnly || flow == .zeros ? "mic.badge.xmark" : "mic.fill" }
        return "mic"
    }

    var statusText: String {
        if let startError { return L("起動できません：", "Cannot start: ") + startError }
        if !started { return L("起動中…", "Starting…") }
        if !driverInstalled { return L("Takomic Microphone が入っていません", "Takomic Microphone is not installed") }
        guard let d = activeDevice else {
            return devices.isEmpty ? L("スマホをつないでください", "Connect a phone to start")
                : L("スマホからの接続を待っています", "Waiting for your phone")
        }
        switch flow {
        case .pingsOnly: return L("\(d)：接続中（マイクはオフ）", "\(d): connected (mic off)")
        case .zeros: return L("\(d)：受信中（無音）", "\(d): receiving (silent)")
        default: return L("\(d) から受信中", "Receiving from \(d)")
        }
    }

    func start() {
        Log.info("Takomic for Mac \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") starting")
        driverInstalled = feed.isInstalled
        devices = store.devices
        launchAtLogin = SMAppService.mainApp.status == .enabled
        setUpLoginItemOnce()
        store.onChange = { [weak self] in DispatchQueue.main.async { self?.devices = self?.store.devices ?? [] } }
        let identity: HostIdentity
        do {
            identity = try HostIdentity.loadOrCreate()
        } catch {
            Log.error("host identity: \(error)")
            startError = "\(error)"
            return
        }
        Log.info("host fingerprint \(identity.fingerprint.prefix(16))…")
        let server = StreamServer(identity: identity, store: store, feed: feed, tap: tap)
        server.onStateChanged = { [weak self] in
            let snap = server.snapshot()
            DispatchQueue.main.async { self?.apply(snap) }
        }
        server.onPaired = { [weak self] name in
            DispatchQueue.main.async {
                self?.lastPaired = name
                #if DEBUG
                self?.writeDebugPairURI()
                #endif
            }
        }
        self.server = server
        server.start { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                self.started = ok
                if !ok { self.startError = L("待ち受けのポートが開けません", "no port to listen on") }
                #if DEBUG
                if ok { self.writeDebugPairURI() }
                #endif
            }
        }
        // The plug-in may be installed while Takomic runs.
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let installed = self.feed.isInstalled
            if installed != self.driverInstalled { self.driverInstalled = installed }
        }
    }

    func shutdown() {
        server?.stop()
        feed.stop()
    }

    private func apply(_ s: StreamServer.Snapshot) {
        activeDevice = s.device
        flow = s.flow
        listening = s.listening
    }

    // MARK: Pairing

    func newPairing() -> (uri: String, token: String, expires: Date)? {
        guard let server, started else { return nil }
        let (token, expires) = store.newToken()
        lastPaired = nil
        return (server.pairURI(token: token), token, expires)
    }

    func cancelPairing(_ token: String?) { store.cancelToken(token) }

    func remove(_ device: PairedDevice) {
        store.remove(deviceId: device.deviceId)
        Log.info("removed paired phone \(device.name)")
    }

    #if DEBUG
    /// Debug builds only: lets tests/fake_phone.py pair without a camera.
    private func writeDebugPairURI() {
        guard let p = newPairing() else { return }
        try? p.uri.write(to: Paths.logs.appendingPathComponent("pair-uri.debug.txt"), atomically: true, encoding: .utf8)
    }
    #endif

    // MARK: Launch at login

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Log.warn("launch at login: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// The first time Takomic runs from /Applications, it starts itself at login (like Windows).
    private func setUpLoginItemOnce() {
        let key = "didSetUpLoginItem"
        guard !UserDefaults.standard.bool(forKey: key), Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        UserDefaults.standard.set(true, forKey: key)
        setLaunchAtLogin(true)
    }
}

struct MenuContent: View {
    @EnvironmentObject var model: HostModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.statusText)
        if model.listening {
            Text(L("スマホで Mac の音を再生中", "Playing this Mac's sound on the phone"))
        }
        Divider()
        Button(L("スマホをつなぐ…", "Connect a phone…")) { show("pair") }
            .disabled(!model.started)
        Button(L("つないだスマホ…", "Paired phones…")) { show("devices") }
        Divider()
        Toggle(L("ログイン時に起動", "Open at login"), isOn: Binding(
            get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        Button(L("ログを開く", "Open log")) { NSWorkspace.shared.open(Paths.logFile) }
        Divider()
        Button(L("Takomic を終了", "Quit Takomic")) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func show(_ id: String) {
        openWindow(id: id)
        NSApp.activate(ignoringOtherApps: true)
    }
}

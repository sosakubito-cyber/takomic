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
            Image(nsImage: MenuIcon.image(model.menuState, frame: model.steamFrame))
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Started by the system at login (no window then), or by the person (show one).
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == AEEventID(kAEOpenApplication) &&
            event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Opening Takomic again (Finder, Launchpad, Spotlight) while it runs: show a window, since a
    /// menu bar item alone is easy to miss (and can hide behind the notch).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowManager.shared.showHome()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One Takomic per user: a second copy hands over to the first and quits.
        let me = NSRunningApplication.current
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first(where: { $0.processIdentifier != me.processIdentifier }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }
        HostModel.shared.start(showWindow: !launchedAtLogin)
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
    /// Frame of the steam loop in the menu bar mark (advances only while receiving).
    @Published private(set) var steamFrame = 0
    private var steamTimer: Timer?

    private(set) var server: StreamServer?
    let store = PairingStore()
    private let feed = AudioFeed()
    private let tap = SystemAudioTap()

    var menuState: MenuIcon.State {
        if !driverInstalled || startError != nil { return .problem }
        if activeDevice != nil && flow != .pingsOnly && flow != .zeros { return .receiving }
        return .idle
    }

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

    func start(showWindow: Bool) {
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
                if showWindow { WindowManager.shared.showHome() }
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
        updateSteam()
    }

    private func updateSteam() {
        if menuState == .receiving {
            guard steamTimer == nil else { return }
            steamTimer = Timer.scheduledTimer(withTimeInterval: 1 / MenuIcon.framesPerSecond, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.steamFrame = (self.steamFrame + 1) % MenuIcon.steamFrames
            }
        } else {
            steamTimer?.invalidate()
            steamTimer = nil
        }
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

    var body: some View {
        Text(model.statusText)
        if model.listening {
            Text(L("スマホで Mac の音を再生中", "Playing this Mac's sound on the phone"))
        }
        Divider()
        Button(L("Takomic を開く…", "Open Takomic…")) { WindowManager.shared.show(.status) }
        Button(L("スマホをつなぐ…", "Connect a phone…")) { WindowManager.shared.show(.pair) }
            .disabled(!model.started)
        Button(L("つないだスマホ…", "Paired phones…")) { WindowManager.shared.show(.devices) }
        Divider()
        Toggle(L("ログイン時に起動", "Open at login"), isOn: Binding(
            get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        Button(L("ログを開く", "Open log")) { NSWorkspace.shared.open(Paths.logFile) }
        Divider()
        Button(L("Takomic を終了", "Quit Takomic")) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// The app's windows, made with AppKit so that they can be opened from anywhere (the menu, a
/// reopen event, the first launch), not only from inside SwiftUI views.
final class WindowManager: NSObject, NSWindowDelegate {
    enum Kind: String { case status, pair, devices }
    static let shared = WindowManager()
    private var windows: [Kind: NSWindow] = [:]

    /// The pairing QR code until a phone is paired, then the status window.
    func showHome() {
        show(HostModel.shared.devices.isEmpty ? .pair : .status)
    }

    func show(_ kind: Kind) {
        NSApp.activate(ignoringOtherApps: true)
        if let w = windows[kind] {
            w.makeKeyAndOrderFront(nil)
            return
        }
        let model = HostModel.shared
        let view: AnyView
        let title: String
        switch kind {
        case .status:
            title = "Takomic"
            view = AnyView(StatusView().environmentObject(model))
        case .pair:
            title = L("スマホをつなぐ", "Connect a phone")
            view = AnyView(PairView(close: { [weak self] in self?.windows[.pair]?.close() }).environmentObject(model))
        case .devices:
            title = L("つないだスマホ", "Paired phones")
            view = AnyView(DevicesView().environmentObject(model))
        }
        // A plain hosting view sized once: a hosting controller that keeps adjusting the window's
        // constraints crashed AppKit ("more Update Constraints in Window passes than views").
        let host = NSHostingView(rootView: view)
        if #available(macOS 13.0, *) { host.sizingOptions = [] }
        let size = host.fittingSize
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: max(size.width, 360), height: max(size.height, 200)),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        w.title = title
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        windows[kind] = w
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        for (k, v) in windows where v === w {
            windows.removeValue(forKey: k)
            // Dropping the hosting view ends the views, so the QR code's token is cancelled.
            DispatchQueue.main.async { w.contentView = nil }
        }
    }
}

/// What Takomic is doing, with the same actions as the menu bar item.
struct StatusView: View {
    @EnvironmentObject var model: HostModel

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            Text("Takomic").font(.title2.bold())
            Label(model.statusText, systemImage: model.menuSymbol).font(.headline)
            if model.listening {
                Text(L("スマホで Mac の音を再生中", "Playing this Mac's sound on the phone")).foregroundStyle(.secondary)
            }
            if model.driverInstalled {
                Text(L("録音するアプリでは、入力に「Takomic Microphone」を選んでください。",
                       "In the app you record with, choose “Takomic Microphone” as the input."))
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack {
                Button(L("スマホをつなぐ…", "Connect a phone…")) { WindowManager.shared.show(.pair) }
                    .disabled(!model.started)
                Button(L("つないだスマホ…", "Paired phones…")) { WindowManager.shared.show(.devices) }
            }
            Toggle(L("ログイン時に起動", "Open at login"), isOn: Binding(
                get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            Text(L("この窓を閉じても Takomic は動き続けます。画面上部のメニューバーにあるマイクの印からも操作できます。",
                   "Takomic keeps running when you close this window. You can also use the mic icon in the menu bar."))
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(width: 380)
    }
}

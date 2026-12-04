import AppKit
import Combine
import CoreAudio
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
        // Development only: `Takomic --render-previews <folder>` draws the windows to PNG files and quits.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-previews"), i + 1 < args.count {
            Previews.render(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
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
    /// Also show Takomic in the Dock: a full menu bar hides status items behind the camera notch.
    @Published private(set) var showInDock = UserDefaults.standard.bool(forKey: "showInDock")
    @Published private(set) var lastPaired: String?
    /// Frame of the steam loop in the menu bar mark (advances only while receiving).
    @Published private(set) var steamFrame = 0
    private var steamTimer: Timer?
    /// Voice arrives but no app has recorded from Takomic Microphone for 10 s.
    @Published private(set) var micUnused = false
    /// The Mac's default input is Takomic Microphone.
    @Published private(set) var defaultIsTakomic = false
    /// What the default input was before "use Takomic for this Mac" (to switch back).
    @Published private(set) var previousInputName: String?
    private var previousInputUID: String?
    private var unusedSince: Date?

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
        if showInDock { NSApp.setActivationPolicy(.regular) }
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
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkMicUse() }
        checkMicUse()
    }

    func shutdown() {
        server?.stop()
        feed.stop()
    }

    /// Every 2 s: is any app recording from Takomic Microphone while the phone sends its voice?
    private func checkMicUse() {
        let isDefault = InputDevice.defaultIsTakomic
        if isDefault != defaultIsTakomic { defaultIsTakomic = isDefault }
        let receiving = menuState == .receiving
        if receiving && !InputDevice.micInUse {
            if unusedSince == nil { unusedSince = Date() }
        } else {
            unusedSince = nil
        }
        let unused = unusedSince.map { Date().timeIntervalSince($0) >= 10 } ?? false
        if unused != micUnused {
            micUnused = unused
            if unused { Log.info("voice arrives but no app records from Takomic Microphone") }
        }
    }

    func setShowInDock(_ on: Bool) {
        showInDock = on
        UserDefaults.standard.set(on, forKey: "showInDock")
        NSApp.setActivationPolicy(on ? .regular : .accessory)
        if on { NSApp.activate(ignoringOtherApps: true) }
    }

    /// "Use as This Mac's Input": on makes Takomic Microphone the default input; off goes back
    /// to the input chosen before (or opens Sound settings when that is unknown).
    var macInputBinding: Binding<Bool> {
        Binding(get: { self.defaultIsTakomic }, set: { on in
            if on {
                self.useTakomicAsInput()
            } else if self.previousInputName != nil {
                self.restorePreviousInput()
            } else if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        })
    }

    /// Makes Takomic Microphone the Mac's input for apps that follow the system setting.
    func useTakomicAsInput() {
        let mic = InputDevice.micID
        guard mic != kAudioObjectUnknown else { return }
        let current = InputDevice.defaultInput
        if current != mic {
            previousInputUID = InputDevice.uid(current)
            previousInputName = InputDevice.name(current)
        }
        if InputDevice.setDefaultInput(mic) { Log.info("default input set to Takomic Microphone") }
        checkMicUse()
    }

    /// Back to the input that was chosen before.
    func restorePreviousInput() {
        guard let uid = previousInputUID else { return }
        let id = AudioFeed.deviceID(uid: uid)
        if id != kAudioObjectUnknown, InputDevice.setDefaultInput(id) {
            Log.info("default input set back to \(previousInputName ?? uid)")
            previousInputUID = nil
            previousInputName = nil
        }
        checkMicUse()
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

    /// Sample states for `--render-previews` (development only).
    func setPreview(device: String?, micUnused: Bool, defaultIsTakomic: Bool, previous: String?, paired: String?) {
        started = true
        driverInstalled = true
        activeDevice = device
        flow = device == nil ? .none : .audio
        self.micUnused = micUnused
        self.defaultIsTakomic = defaultIsTakomic
        previousInputName = previous
        lastPaired = paired
        devices = [PairedDevice(deviceId: "x", name: "iPhone", secretSha256: "", pairedAt: Date())]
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
        if model.micUnused {
            Label(L("使っているアプリがありません", "No app is using Takomic Microphone"),
                  systemImage: "exclamationmark.triangle")
        }
        if model.listening {
            Text(L("スマホで Mac の音を再生中", "Playing this Mac's sound on the phone"))
        }
        Divider()
        Section(L("マイク", "Microphone")) {
            Text(L("使うアプリでマイクを「Takomic Microphone」に", "Choose “Takomic Microphone” in your app"))
            Toggle(L("Mac の入力にする", "Use as This Mac's Input"), isOn: model.macInputBinding)
                .disabled(!model.driverInstalled)
        }
        Divider()
        Button(L("スマホをつなぐ…", "Connect a Phone…")) { WindowManager.shared.show(.pair) }
            .disabled(!model.started)
        Button(L("つないだスマホ…", "Paired Phones…")) { WindowManager.shared.show(.devices) }
        Divider()
        Toggle(L("ログイン時に起動", "Open at Login"), isOn: Binding(
            get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
        Toggle(L("Dock に表示", "Show in Dock"), isOn: Binding(
            get: { model.showInDock }, set: { model.setShowInDock($0) }))
        Button(L("ログを開く", "Open Log")) { NSWorkspace.shared.open(Paths.logFile) }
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
    private var hosts: [Kind: NSView] = [:]
    private var watch: AnyCancellable?

    override init() {
        super.init()
        // Fit open windows to their content after it changes (sized by hand: see show()).
        watch = HostModel.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.fitWindows() }
        }
    }

    private func fitWindows() {
        for (kind, w) in windows {
            guard let host = hosts[kind] else { continue }
            let want = host.fittingSize
            let have = w.contentRect(forFrameRect: w.frame).size
            if abs(want.height - have.height) > 1 || abs(want.width - have.width) > 1 {
                var frame = w.frame
                let newFrame = w.frameRect(forContentRect: NSRect(origin: .zero, size: want))
                frame.origin.y += frame.height - newFrame.height // keep the top edge in place
                frame.size = newFrame.size
                w.setFrame(frame, display: true, animate: false)
            }
        }
    }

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
        if #available(macOS 13.0, *) { host.sizingOptions = [.intrinsicContentSize] }
        let size = host.fittingSize
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: max(size.width, 360), height: max(size.height, 200)),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        host.autoresizingMask = [.width, .height]
        w.contentView = host
        hosts[kind] = host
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
            hosts.removeValue(forKey: k)
            // Dropping the hosting view ends the views, so the QR code's token is cancelled.
            DispatchQueue.main.async { w.contentView = nil }
        }
    }
}

/// What Takomic is doing, with the same actions as the menu bar item.
struct StatusView: View {
    @EnvironmentObject var model: HostModel

    var body: some View {
        Form {
            Section {
                LabeledContent(L("状態", "Status"), value: model.statusText)
                if model.micUnused {
                    Label(L("使っているアプリがありません", "No app is using Takomic Microphone"),
                          systemImage: "exclamationmark.triangle")
                }
                if model.listening {
                    LabeledContent(L("PC の音", "Mac sound"), value: L("スマホで再生中", "Playing on the phone"))
                }
            }
            Section {
                Toggle(L("Mac の入力にする", "Use as This Mac's Input"), isOn: model.macInputBinding)
                    .disabled(!model.driverInstalled)
            } header: {
                Text(L("マイク", "Microphone"))
            } footer: {
                Text(L("使うアプリ（Zoom・Claude・QuickTime など）でマイクを「Takomic Microphone」にしてください。「PC の音を聞く」には設定は要りません。",
                       "Choose “Takomic Microphone” in the app you use (Zoom, Claude, QuickTime…). “Hear the PC” needs no setting."))
            }
            Section {
                LabeledContent {
                    Image(nsImage: MenuIcon.image(.idle)).renderingMode(.template).foregroundStyle(.primary)
                } label: {
                    Text(L("メニューバーの右上にあるこの印", "Look for this mark at the top right of the menu bar"))
                }
                Toggle(L("Dock にも表示", "Also Show in Dock"), isOn: Binding(
                    get: { model.showInDock }, set: { model.setShowInDock($0) }))
            } header: {
                Text(L("メニューバー", "Menu Bar"))
            } footer: {
                Text(L("見つからないときは、メニューバーがいっぱいで、印がカメラの部分（ノッチ）の裏に隠れています。システム設定の「メニューバー」でほかのアイコンを減らすか、Dock に表示してください。",
                       "Can't see it? The menu bar is full and macOS hides icons behind the camera notch. Turn off some icons in System Settings → Menu Bar, or show Takomic in the Dock."))
            }
            Section {
                Toggle(L("ログイン時に起動", "Open at Login"), isOn: Binding(
                    get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                HStack {
                    Button(L("スマホをつなぐ…", "Connect a Phone…")) { WindowManager.shared.show(.pair) }
                        .disabled(!model.started)
                    Button(L("つないだスマホ…", "Paired Phones…")) { WindowManager.shared.show(.devices) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

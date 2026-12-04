import AppKit
import Combine

/// The menu bar item: a plain NSStatusItem with a native NSMenu.
///
/// macOS places a new status item furthest left, so on a notched MacBook with a full menu bar it
/// lands behind the camera housing and cannot be seen. The item has a fixed autosave name and,
/// until the person moves it themselves, a preferred position near the right end (the value is
/// the distance from the right edge of the screen, the same kind macOS stores for its own items).
/// After it appears, its frame is checked against the notch and the screen; if it is still hidden,
/// Takomic also shows itself in the Dock and says so once.
final class StatusItemController: NSObject, NSMenuDelegate {
    static let shared = StatusItemController()
    static let autosaveName = "TakomicStatusItem"
    private static let positionKey = "NSStatusItem Preferred Position \(autosaveName)"
    private static let placedKey = "statusItemPlaced"
    static let preferredPosition = 275.0

    private var item: NSStatusItem?
    private var watch: AnyCancellable?
    private(set) var hidden = false

    func install() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.placedKey) {
            defaults.set(Self.preferredPosition, forKey: Self.positionKey)
            defaults.set(true, forKey: Self.placedKey)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = Self.autosaveName
        item.behavior = []
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        updateImage()
        watch = HostModel.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateImage() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.checkVisible() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.checkVisible() }
    }

    private func updateImage() {
        let model = HostModel.shared
        item?.button?.image = MenuIcon.image(model.menuState, frame: model.steamFrame)
    }

    /// Where the item is, and whether the notch or the screen edge hides it.
    func checkVisible() {
        guard let frame = item?.button?.window?.frame, let screen = item?.button?.window?.screen ?? NSScreen.main
        else { return }
        var hiddenNow = !screen.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) || frame.width < 1
        var where_ = "x=\(Int(frame.minX))..\(Int(frame.maxX)) of \(Int(screen.frame.width))"
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let notch = NSRect(x: left.maxX, y: left.minY, width: right.minX - left.maxX, height: left.height)
            where_ += ", notch x=\(Int(notch.minX))..\(Int(notch.maxX))"
            if notch.width > 0 && frame.intersects(notch) { hiddenNow = true }
        }
        let from = Int(screen.frame.maxX - frame.maxX)
        Log.info("menu bar item at \(where_) (\(from) pt from the right): \(hiddenNow ? "HIDDEN" : "visible")")
        hidden = hiddenNow
        if hiddenNow && !HostModel.shared.showInDock {
            HostModel.shared.setShowInDock(true)
            HostModel.shared.noteMenuBarHidden()
        }
    }

    // MARK: Menu (rebuilt each time it opens, so it shows the current state)

    func menuNeedsUpdate(_ menu: NSMenu) {
        let m = HostModel.shared
        menu.removeAllItems()
        menu.addItem(info(m.statusText))
        if m.micUnused {
            let warn = info(L("使っているアプリがありません", "No app is using Takomic Microphone"))
            warn.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            menu.addItem(warn)
        }
        if m.listening { menu.addItem(info(L("スマホで Mac の音を再生中", "Playing this Mac's sound on the phone"))) }
        menu.addItem(.separator())
        if #available(macOS 14.0, *) {
            menu.addItem(NSMenuItem.sectionHeader(title: L("マイク", "Microphone")))
        }
        menu.addItem(info(L("使うアプリでマイクを「Takomic Microphone」に", "Choose “Takomic Microphone” in your app")))
        let input = action(L("Mac の入力にする", "Use as This Mac's Input"), #selector(toggleInput))
        input.state = m.defaultIsTakomic ? .on : .off
        input.isEnabled = m.driverInstalled
        menu.addItem(input)
        menu.addItem(.separator())
        let pair = action(L("スマホをつなぐ…", "Connect a Phone…"), #selector(connectPhone))
        pair.isEnabled = m.started
        menu.addItem(pair)
        menu.addItem(action(L("つないだスマホ…", "Paired Phones…"), #selector(pairedPhones)))
        menu.addItem(.separator())
        let login = action(L("ログイン時に起動", "Open at Login"), #selector(toggleLogin))
        login.state = m.launchAtLogin ? .on : .off
        menu.addItem(login)
        let dock = action(L("Dock に表示", "Show in Dock"), #selector(toggleDock))
        dock.state = m.showInDock ? .on : .off
        menu.addItem(dock)
        menu.addItem(action(L("ログを開く", "Open Log"), #selector(openLog)))
        menu.addItem(.separator())
        let quit = action(L("Takomic を終了", "Quit Takomic"), #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func info(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func action(_ title: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func toggleInput() {
        HostModel.shared.macInputBinding.wrappedValue.toggle()
    }

    @objc private func connectPhone() { WindowManager.shared.show(.pair) }
    @objc private func pairedPhones() { WindowManager.shared.show(.devices) }
    @objc private func toggleLogin() { HostModel.shared.setLaunchAtLogin(!HostModel.shared.launchAtLogin) }
    @objc private func toggleDock() { HostModel.shared.setShowInDock(!HostModel.shared.showInDock) }
    @objc private func openLog() { NSWorkspace.shared.open(Paths.logFile) }
    @objc private func quit() { NSApp.terminate(nil) }
}

import AppKit
import SwiftUI

/// Draws the windows in sample states to PNG files, so wording can be reviewed without a phone.
/// Development only: `open -n -W Takomic.app --args --render-previews <folder>`.
enum Previews {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = HostModel.shared
        let cases: [(String, () -> Void, AnyView)] = [
            ("1_paired", { model.setPreview(device: nil, micUnused: false, defaultIsTakomic: false, previous: nil, paired: "iPhone") },
             AnyView(PairView().environmentObject(model))),
            ("2_status_unused", { model.setPreview(device: "iPhone", micUnused: true, defaultIsTakomic: false, previous: nil, paired: nil) },
             AnyView(StatusView().environmentObject(model))),
            ("3_status_default", { model.setPreview(device: "iPhone", micUnused: false, defaultIsTakomic: true, previous: "MacBook Air Microphone", paired: nil) },
             AnyView(StatusView().environmentObject(model))),
        ]
        var notes: [String] = []
        for (name, setUp, view) in cases {
            setUp()
            let host = NSHostingView(rootView: view)
            host.sizingOptions = [.intrinsicContentSize]
            let size = host.fittingSize
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                             backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: .aqua)
            w.backgroundColor = .windowBackgroundColor
            w.contentView = host
            host.frame = NSRect(origin: .zero, size: size)
            w.orderFrontRegardless()
            // Let a few display cycles run: the crash in 0.1.1 happened in one.
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            host.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
            var note = name + ": fitting " + NSStringFromSize(size)
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                // An opaque window-coloured background, then the view on top.
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                NSColor(white: 0.93, alpha: 1).setFill()
                host.bounds.fill()
                NSGraphicsContext.restoreGraphicsState()
                host.cacheDisplay(in: host.bounds, to: rep)
                do {
                    try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
                } catch {
                    note += " write failed: " + String(describing: error)
                }
            } else {
                note += " no bitmap"
            }
            w.orderOut(nil)
            notes.append(note)
        }
        try? notes.joined(separator: "\n").write(to: folder.appendingPathComponent("notes.txt"), atomically: true,
                                                  encoding: .utf8)
    }
}

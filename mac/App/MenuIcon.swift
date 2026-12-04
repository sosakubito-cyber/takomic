import AppKit

/// The menu bar mark: a takoyaki (ball, a zigzag of mayonnaise, bits of aonori), drawn as a
/// template image so macOS colours it for light and dark menu bars.
enum MenuIcon {
    enum State { case idle, receiving, problem }

    static func image(_ state: State) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            let ball = NSRect(x: 2, y: 2, width: 14, height: 14)
            NSColor.black.setStroke()
            NSColor.black.setFill()
            if state == .receiving {
                NSBezierPath(ovalIn: ball).fill()
                NSGraphicsContext.current?.compositingOperation = .clear
            } else {
                let outline = NSBezierPath(ovalIn: ball.insetBy(dx: 0.8, dy: 0.8))
                outline.lineWidth = 1.6
                outline.stroke()
            }
            // Mayonnaise zigzag across the top half.
            let zig = NSBezierPath()
            zig.lineWidth = 1.4
            zig.lineCapStyle = .round
            zig.lineJoinStyle = .round
            zig.move(to: NSPoint(x: 5, y: 10.5))
            zig.line(to: NSPoint(x: 7, y: 12.5))
            zig.line(to: NSPoint(x: 9, y: 10.5))
            zig.line(to: NSPoint(x: 11, y: 12.5))
            zig.line(to: NSPoint(x: 13, y: 10.5))
            zig.stroke()
            // Aonori dots.
            for p in [NSPoint(x: 6.5, y: 6.5), NSPoint(x: 9.5, y: 5.2), NSPoint(x: 11.8, y: 7.4)] {
                NSBezierPath(ovalIn: NSRect(x: p.x - 0.9, y: p.y - 0.9, width: 1.8, height: 1.8)).fill()
            }
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            if state == .problem {
                let slash = NSBezierPath()
                slash.lineWidth = 1.6
                slash.lineCapStyle = .round
                slash.move(to: NSPoint(x: 2.5, y: 15.5))
                slash.line(to: NSPoint(x: 15.5, y: 2.5))
                slash.stroke()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Takomic"
        return img
    }
}

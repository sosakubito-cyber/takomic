import AppKit

/// The menu bar mark: takoyaki, drawn as a template image so macOS colours it for light and
/// dark menu bars. Three designs were drawn for the owner to choose from (A, B, C).
enum MenuIcon {
    enum State { case idle, receiving, problem }
    enum Style: CaseIterable { case a, b, c }

    static var style: Style = .a

    static func image(_ state: State, style: Style = MenuIcon.style) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            switch style {
            case .a: drawA()
            case .b: drawB()
            case .c: drawC()
            }
            if state == .receiving { drawReceiving() }
            if state == .problem { drawSlash() }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Takomic"
        return img
    }

    // MARK: Designs

    /// A: one ball with mayonnaise and aonori, two bonito flakes dancing on top.
    private static func drawA() {
        let ball = NSBezierPath(ovalIn: NSRect(x: 2, y: 1.5, width: 14, height: 13))
        ball.fill()
        clear {
            mayo(from: 4.2, to: 13.8, y: 9.2, height: 2.2, width: 1.3)
            dots([NSPoint(x: 5.3, y: 6.6), NSPoint(x: 7.6, y: 3.6), NSPoint(x: 10.4, y: 6.2), NSPoint(x: 12.9, y: 4.3)], r: 0.7)
        }
        for (x, h) in [(6.8, 2.6), (10.6, 2.2)] { // katsuobushi
            let f = NSBezierPath()
            f.lineWidth = 1.1
            f.lineCapStyle = .round
            f.move(to: NSPoint(x: x, y: 15.2))
            f.curve(to: NSPoint(x: x + 0.4, y: 15.2 + h), controlPoint1: NSPoint(x: x + 1.3, y: 15.8),
                    controlPoint2: NSPoint(x: x - 0.9, y: 16.6))
            f.stroke()
        }
    }

    /// B: three balls on a boat-shaped tray (funazara), a toothpick in the right one.
    private static func drawB() {
        let tray = NSBezierPath()
        tray.move(to: NSPoint(x: 0.5, y: 6.2))
        tray.line(to: NSPoint(x: 17.5, y: 6.2))
        tray.line(to: NSPoint(x: 15.2, y: 2))
        tray.line(to: NSPoint(x: 2.8, y: 2))
        tray.close()
        tray.fill()
        let centers = [NSPoint(x: 4.4, y: 9.6), NSPoint(x: 13.6, y: 9.6), NSPoint(x: 9, y: 10.4)]
        let r: CGFloat = 3.7
        for c in centers {
            let rect = NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            clear { // a gap around each ball keeps them apart at 18 pt
                NSBezierPath(ovalIn: rect.insetBy(dx: -0.8, dy: -0.8)).fill()
            }
            NSBezierPath(ovalIn: rect).fill()
        }
        clear { mayo(from: 7, to: 11, y: 11, height: 1.4, width: 0.9) }
        stick(from: NSPoint(x: 14.6, y: 12), to: NSPoint(x: 17.2, y: 17.2), width: 1.2)
    }

    /// C: one ball with mayonnaise and aonori, a toothpick stuck in it.
    private static func drawC() {
        let ball = NSRect(x: 1.2, y: 1.2, width: 13.4, height: 13)
        NSBezierPath(ovalIn: ball).fill()
        clear {
            mayo(from: 3.2, to: 12.6, y: 8.6, height: 2.1, width: 1.3)
            dots([NSPoint(x: 4.3, y: 6.1), NSPoint(x: 6.6, y: 3.3), NSPoint(x: 9.4, y: 5.8), NSPoint(x: 11.9, y: 3.9)], r: 0.7)
            let halo = NSBezierPath()
            halo.lineWidth = 3.2
            halo.lineCapStyle = .round
            halo.move(to: NSPoint(x: 11.8, y: 12.6))
            halo.line(to: NSPoint(x: 16.8, y: 17.4))
            halo.stroke()
        }
        stick(from: NSPoint(x: 11.2, y: 12), to: NSPoint(x: 16.8, y: 17.4), width: 1.4)
    }

    // MARK: States

    /// A small dot at the top left: sound is arriving from the phone.
    private static func drawReceiving() {
        clear { NSBezierPath(ovalIn: NSRect(x: -0.6, y: 12.4, width: 6.2, height: 6.2)).fill() }
        NSBezierPath(ovalIn: NSRect(x: 0.4, y: 13.4, width: 4.2, height: 4.2)).fill()
    }

    private static func drawSlash() {
        clear {
            let halo = NSBezierPath()
            halo.lineWidth = 3.6
            halo.move(to: NSPoint(x: 2, y: 16))
            halo.line(to: NSPoint(x: 16, y: 2))
            halo.stroke()
        }
        let slash = NSBezierPath()
        slash.lineWidth = 1.6
        slash.lineCapStyle = .round
        slash.move(to: NSPoint(x: 2.5, y: 15.5))
        slash.line(to: NSPoint(x: 15.5, y: 2.5))
        slash.stroke()
    }

    // MARK: Pieces

    private static func clear(_ draw: () -> Void) {
        let ctx = NSGraphicsContext.current
        ctx?.saveGraphicsState()
        ctx?.compositingOperation = .clear
        draw()
        ctx?.restoreGraphicsState()
    }

    private static func mayo(from x0: CGFloat, to x1: CGFloat, y: CGFloat, height: CGFloat, width: CGFloat) {
        let z = NSBezierPath()
        z.lineWidth = width
        z.lineCapStyle = .round
        z.lineJoinStyle = .round
        let steps = 4
        for i in 0...steps {
            let p = NSPoint(x: x0 + (x1 - x0) * CGFloat(i) / CGFloat(steps), y: y + (i % 2 == 0 ? 0 : height))
            if i == 0 { z.move(to: p) } else { z.line(to: p) }
        }
        z.stroke()
    }

    private static func dots(_ points: [NSPoint], r: CGFloat) {
        for p in points { NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)).fill() }
    }

    private static func stick(from a: NSPoint, to b: NSPoint, width: CGFloat) {
        let s = NSBezierPath()
        s.lineWidth = width
        s.lineCapStyle = .round
        s.move(to: a)
        s.line(to: b)
        s.stroke()
    }
}

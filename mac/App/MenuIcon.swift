import AppKit

/// The menu bar mark: a takoyaki (mayonnaise zigzag and aonori cut out of the ball). While the
/// phone's sound arrives, steam rises from it in a short loop. Template images, so macOS colours
/// them for light and dark menu bars. The owner chose this design on 2026-12-05.
enum MenuIcon {
    enum State { case idle, receiving, problem }

    /// Frames of the steam loop (shown at `framesPerSecond` while receiving).
    static let steamFrames = 8
    static let framesPerSecond = 4.0

    static func image(_ state: State, frame: Int = 0) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            drawBall()
            if state == .receiving { drawSteam(frame: frame % steamFrames) }
            if state == .problem { drawSlash() }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Takomic"
        return img
    }

    // MARK: Pieces

    private static let ball = NSRect(x: 2.5, y: 0.8, width: 13, height: 12)

    private static func drawBall() {
        NSBezierPath(ovalIn: ball).fill()
        clear {
            let z = NSBezierPath()
            z.lineWidth = 1.25
            z.lineCapStyle = .round
            z.lineJoinStyle = .round
            let x0: CGFloat = 4.6, x1: CGFloat = 13.4, y: CGFloat = 7.4, h: CGFloat = 2
            for i in 0...4 {
                let p = NSPoint(x: x0 + (x1 - x0) * CGFloat(i) / 4, y: y + (i % 2 == 0 ? 0 : h))
                if i == 0 { z.move(to: p) } else { z.line(to: p) }
            }
            z.stroke()
            for p in [NSPoint(x: 6, y: 5), NSPoint(x: 8.2, y: 2.8), NSPoint(x: 10.8, y: 4.7), NSPoint(x: 12.9, y: 3.2)] {
                NSBezierPath(ovalIn: NSRect(x: p.x - 0.65, y: p.y - 0.65, width: 1.3, height: 1.3)).fill()
            }
        }
    }

    /// Three wavy wisps that rise from the top of the ball, sway and fade as they go up.
    private static func drawSteam(frame: Int) {
        let t = CGFloat(frame) / CGFloat(steamFrames)
        let base: CGFloat = 12.4, top: CGFloat = 18.2, length: CGFloat = 4.4
        for (i, x) in [CGFloat(5.6), 9, 12.4].enumerated() {
            let p = (t + CGFloat(i) * 0.37).truncatingRemainder(dividingBy: 1)
            let y0 = base + p * 3.2
            let y1 = min(top, y0 + length)
            guard y1 > y0 + 0.5 else { continue }
            let path = NSBezierPath()
            path.lineWidth = 1.35
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            var y = y0
            var first = true
            while y <= y1 {
                let sway = 0.9 * sin((y - base) * 1.25 + (t + CGFloat(i) * 0.3) * 2 * .pi)
                let pt = NSPoint(x: x + sway, y: y)
                if first { path.move(to: pt); first = false } else { path.line(to: pt) }
                y += 0.35
            }
            NSColor.black.withAlphaComponent(1 - p * 0.55).setStroke()
            path.stroke()
        }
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

    private static func clear(_ draw: () -> Void) {
        let ctx = NSGraphicsContext.current
        ctx?.saveGraphicsState()
        ctx?.compositingOperation = .clear
        draw()
        ctx?.restoreGraphicsState()
    }
}

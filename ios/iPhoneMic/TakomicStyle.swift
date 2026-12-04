import SwiftUI
import UIKit

/// Takomic's 和 (Japanese) look: deep 藍 indigo with a faint 青海波 wave pattern, 朱 vermilion and
/// 金 gold accents, 生成り off-white text, Mincho headings, and a hot takoyaki as the mic switch.
enum TakomicColor {
    static let ai = Color(red: 0.055, green: 0.080, blue: 0.160)        // 藍
    static let aiDeep = Color(red: 0.030, green: 0.045, blue: 0.100)
    static let shu = Color(red: 0.91, green: 0.34, blue: 0.22)          // 朱
    static let shuDeep = Color(red: 0.70, green: 0.17, blue: 0.12)
    static let kin = Color(red: 0.88, green: 0.72, blue: 0.44)          // 金
    static let kinari = Color(red: 0.97, green: 0.94, blue: 0.87)       // 生成り
    static let ink = aiDeep
    static let shuGradient = LinearGradient(colors: [shu, shuDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
}

enum TakomicFont {
    /// Hiragino Mincho ships with iOS; falls back to the system serif if it ever is missing.
    static func mincho(_ size: CGFloat, bold: Bool = true) -> Font {
        let name = bold ? "HiraMinProN-W6" : "HiraMinProN-W3"
        return UIFont(name: name, size: size) != nil ? .custom(name, size: size)
                                                     : .system(size: size, weight: bold ? .bold : .regular, design: .serif)
    }
}

/// Full-screen background: indigo, 青海波 waves, and a warm glow where the takoyaki sits.
struct TakomicBackdrop: View {
    var glow: Double = 1          // 0 when the mic is off, 1 when hot

    var body: some View {
        ZStack {
            Seigaiha().ignoresSafeArea()
            LinearGradient(colors: [.clear, TakomicColor.aiDeep.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.95, green: 0.45, blue: 0.15).opacity(0.30 * glow), .clear],
                           center: UnitPoint(x: 0.5, y: 0.32), startRadius: 10, endRadius: 340)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: glow)
    }
}

/// The classic wave pattern: rows of overlapping concentric half-circles.
struct Seigaiha: View {
    var radius: CGFloat = 30

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(TakomicColor.ai))
            let r = radius
            let rows = Int(size.height / (r * 0.5)) + 3
            let cols = Int(size.width / (2 * r)) + 3
            for row in 0..<rows {
                let cy = CGFloat(row) * r * 0.5
                let offset = (row % 2 == 0 ? 0 : r) - r
                for col in 0..<cols {
                    let cx = offset + CGFloat(col) * 2 * r
                    let outer = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
                    ctx.fill(outer, with: .color(TakomicColor.ai))
                    for f in [1.0, 0.76, 0.52, 0.28] as [CGFloat] {
                        let rr = r * f
                        let p = Path(ellipseIn: CGRect(x: cx - rr, y: cy - rr, width: 2 * rr, height: 2 * rr))
                        ctx.stroke(p, with: .color(Color(red: 0.45, green: 0.58, blue: 0.85).opacity(0.10)), lineWidth: 1)
                    }
                }
            }
        }
        .drawingGroup()
    }
}

/// Lacquer-like card: dark translucent with a thin gold hairline.
struct TakomicGlass: ViewModifier {
    var cornerRadius: CGFloat = 20
    func body(content: Content) -> some View {
        content
            .background(TakomicColor.aiDeep.opacity(0.72), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(TakomicColor.kin.opacity(0.22), lineWidth: 1))
    }
}

extension View {
    func takomicGlass(cornerRadius: CGFloat = 20) -> some View { modifier(TakomicGlass(cornerRadius: cornerRadius)) }
}

/// Main call to action: a vermilion capsule with a gold hairline.
struct TakomicPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline).foregroundStyle(TakomicColor.kinari)
            .frame(maxWidth: .infinity).frame(minHeight: 52)
            .padding(.horizontal, 18)
            .background(TakomicColor.shuGradient, in: Capsule())
            .overlay(Capsule().stroke(TakomicColor.kin.opacity(0.45), lineWidth: 1))
            .shadow(color: TakomicColor.shu.opacity(isEnabled ? 0.40 : 0), radius: 14, y: 6)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Second-rank action: a lacquer capsule with white text (the same shape as the primary button).
struct TakomicSecondaryButtonStyle: ButtonStyle {
    var destructive = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(destructive ? Color(red: 1, green: 0.62, blue: 0.6) : TakomicColor.kinari)
            .frame(maxWidth: .infinity).frame(minHeight: 52)
            .padding(.horizontal, 18)
            .background(TakomicColor.aiDeep.opacity(0.85), in: Capsule())
            .overlay(Capsule().stroke(TakomicColor.kin.opacity(0.35), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - The takoyaki switch

/// The takoyaki, drawn live in 3D (TakoyakiScene): sauce, mayonnaise, aonori and dancing
/// katsuobushi when the mic is on, a plain grilled ball when it is off. A soft shadow, the heat
/// glow and the steam are drawn by SwiftUI around it.
struct TakoyakiOrb: View {
    var active: Bool
    var level: Float
    /// Shared with TakoyakiToy, which rolls the ball; a still orb makes its own.
    var controller: TakoyakiController? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var own = TakoyakiController()
    @State private var ready = TakoyakiController.loaded

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                // heat glow under the ball
                Circle()
                    .fill(RadialGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.2).opacity(active ? 0.42 + Double(min(level, 1)) * 0.3 : 0), .clear],
                                         center: .center, startRadius: size * 0.1, endRadius: size * 0.55))
                    .scaleEffect(1.1)
                    .animation(.easeOut(duration: 0.2), value: level)

                // contact shadow (does not turn with the ball)
                Ellipse()
                    .fill(RadialGradient(colors: [.black.opacity(0.45), .clear], center: .center,
                                         startRadius: 0, endRadius: size * 0.30))
                    .frame(width: size * 0.62, height: size * 0.16)
                    .offset(y: size * 0.36)

                if ready, TakoyakiController.shared != nil {
                    TakoyakiSceneView(controller: controller ?? own, active: active, level: level,
                                      reduceMotion: reduceMotion)
                        .frame(width: size, height: size)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                } else if ready {
                    Circle().fill(Color(red: 0.78, green: 0.45, blue: 0.16)).frame(width: size * 0.6)
                }

                if active && !reduceMotion {
                    Steam()
                        .frame(width: size * 0.7, height: size * 0.5)
                        .offset(y: -size * 0.44)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .frame(width: size, height: size)
            .animation(.easeInOut(duration: 0.45), value: active)
            .animation(.easeOut(duration: 0.3), value: ready)
        }
        .aspectRatio(1, contentMode: .fit)
        .task {
            await TakoyakiController.prepare()
            ready = true
        }
    }
}

/// Thin wisps of steam curling up from the hot takoyaki.
struct Steam: View {
    private let wisps: [(x: Double, speed: Double, phase: Double)] = [
        (0.28, 0.20, 0.00), (0.40, 0.17, 0.55), (0.52, 0.22, 0.25),
        (0.63, 0.18, 0.75), (0.74, 0.21, 0.40), (0.46, 0.19, 0.90),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { g, size in
                g.addFilter(.blur(radius: size.width * 0.018))
                for w in wisps {
                    let life = (t * w.speed + w.phase).truncatingRemainder(dividingBy: 1)   // 0 → 1 as it rises
                    // a short curling ribbon: a polyline that sways more the higher it gets
                    var path = Path()
                    let len = 0.42
                    for k in 0...16 {
                        let s = Double(k) / 16
                        let h = life - s * len                       // height of this point, 0 = bottom
                        guard h >= 0 else { break }
                        let y = size.height * (1 - h)
                        let x = size.width * (w.x + 0.07 * h * sin(t * 1.6 + h * 9 + w.phase * 7))
                        if k == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    let alpha = sin(min(1, life) * .pi) * 0.30
                    g.stroke(path, with: .color(.white.opacity(alpha)),
                             style: StrokeStyle(lineWidth: size.width * (0.025 + 0.03 * life), lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

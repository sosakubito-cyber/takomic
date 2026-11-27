import os
import SceneKit
import SwiftUI
import UIKit

// MARK: - Controller: rolls the 3D takoyaki and decides when SceneKit needs to draw

/// Drives one SceneKit view of the shared takoyaki. Touches arrive on the main thread and are
/// queued; SceneKit applies them on its render thread, so rolling never waits on SwiftUI.
/// SceneKit only renders while something moves: the katsuobushi dance (mic on), a spin, or
/// the on/off change. A still, switched-off takoyaki costs nothing.
final class TakoyakiController: NSObject, SCNSceneRendererDelegate {
    /// Loaded once; reading the model and maps takes about a second, so `prepare()` does it off
    /// the main thread (the mic starts at launch and must not wait for the picture).
    static let shared: TakoyakiScene? = TakoyakiScene()
    private static let loadedFlag = OSAllocatedUnfairLock(initialState: false)
    static var loaded: Bool { loadedFlag.withLock { $0 } }

    static func prepare() async {
        if loaded { return }
        await Task.detached(priority: .userInitiated) {
            _ = shared
            loadedFlag.withLock { $0 = true }
        }.value
    }

    private struct Input {
        var drag = SIMD2<Float>(0, 0)          // points moved since the last frame
        var dragging = false
        var release: SIMD2<Float>?             // points per second when the finger lifted
        var twirl: Float?                      // radians per second about the vertical
        var radius: Float = 120                // the ball's radius on screen, points
    }
    private let input = OSAllocatedUnfairLock(initialState: Input())

    private weak var view: SCNView?
    private var active = false
    private var speed: Double = 1
    private var reduceMotion = false
    // render-thread state
    private var omega = SIMD3<Float>(0, 0, 0)  // world angular velocity, radians per second
    private var lastTime: TimeInterval?
    private var busyUntil: TimeInterval = 0
    private var idleReported = false

    func attach(_ v: SCNView) {
        view = v
        Self.shared?.setCooked(active, animated: false)
        wake()
    }

    func update(active a: Bool, level: Float, reduceMotion rm: Bool) {
        let voice = min(1, sqrt(Double(level)) * 1.5)
        speed = 0.45 + 1.9 * voice
        reduceMotion = rm
        if a != active {
            active = a
            Self.shared?.setCooked(a, animated: true)
            busyUntil = CACurrentMediaTime() + 0.6
        }
        wake()
    }

    // MARK: touches (main thread)

    func drag(by d: CGSize, radius: CGFloat) {
        input.withLock {
            $0.dragging = true
            $0.drag += SIMD2(Float(d.width), Float(d.height))
            $0.radius = Float(max(40, radius))
        }
        wake(fast: true)
    }

    func release(velocity v: CGSize) {
        input.withLock {
            $0.dragging = false
            $0.release = reduceMotion ? .zero : SIMD2(Float(v.width), Float(v.height))
        }
        wake(fast: true)
    }

    func twirl() {
        guard !reduceMotion else { return }
        input.withLock { $0.twirl = (Bool.random() ? 1 : -1) * 10 }
        wake(fast: true)
    }

    private func wake(fast: Bool = false) {
        guard let v = view else { return }
        idleReported = false
        let fps = fast || !active ? 60 : 30
        if v.preferredFramesPerSecond != fps { v.preferredFramesPerSecond = fps }
        if !v.isPlaying { v.isPlaying = true }
    }

    // MARK: render thread

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let t = Self.shared else { return }
        let dt = Float(min(0.05, max(0, time - (lastTime ?? time - 1.0 / 60))))
        lastTime = time
        let ins = input.withLock { s -> Input in
            let copy = s
            s.drag = .zero
            s.release = nil
            s.twirl = nil
            return copy
        }
        let cam = t.cameraNode
        func worldAxis(_ d: SIMD2<Float>) -> SIMD3<Float> {
            // Finger moving by d (right, down) rolls the front of the ball along with it.
            cam.simdConvertVector(SIMD3(d.y, d.x, 0), to: nil)
        }
        if ins.dragging || simd_length(ins.drag) > 0 {
            let len = simd_length(ins.drag)
            if len > 0 {
                let axis = simd_normalize(worldAxis(ins.drag))
                t.spinner.simdOrientation = simd_normalize(simd_quatf(angle: len / ins.radius, axis: axis) * t.spinner.simdOrientation)
            }
            omega = .zero
        }
        if let v = ins.release {
            let speed = simd_length(v)
            omega = speed > 1 ? simd_normalize(worldAxis(v)) * min(speed / ins.radius, 25) : .zero
        }
        if let w = ins.twirl { omega += SIMD3(0, w, 0) }

        var moving = ins.dragging
        if !ins.dragging {
            let w = simd_length(omega)
            if w > 1.2 {
                t.spinner.simdOrientation = simd_normalize(simd_quatf(angle: w * dt, axis: omega / w) * t.spinner.simdOrientation)
                omega *= exp(-1.4 * dt)
                moving = true
            } else {
                omega = .zero
                // Come back to face the front, so the katsuobushi sit on top again.
                let q = t.spinner.simdOrientation
                let rest = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                if abs(q.real) < 0.99999 {
                    t.spinner.simdOrientation = simd_slerp(q, rest, min(1, 1 - exp(-5 * dt)))
                    moving = true
                } else {
                    t.spinner.simdOrientation = rest
                }
            }
        }
        if active && !reduceMotion { t.dance(dt: Double(dt), speed: speed) }

        let busy = moving || (active && !reduceMotion) || time < busyUntil || CACurrentMediaTime() < busyUntil
        if !busy && !idleReported {
            idleReported = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.idleReported, let v = self.view else { return }
                v.isPlaying = false
            }
        } else if busy && !moving && active && !idleReported {
            // only the dance is left: 30 frames a second is plenty
            DispatchQueue.main.async { [weak self] in
                if let v = self?.view, v.preferredFramesPerSecond != 30, self?.input.withLock({ !$0.dragging }) == true {
                    v.preferredFramesPerSecond = 30
                }
            }
        }
    }
}

/// The SceneKit view, transparent over the app's background.
struct TakoyakiSceneView: UIViewRepresentable {
    let controller: TakoyakiController
    var active: Bool
    var level: Float
    var reduceMotion: Bool

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero, options: nil)
        v.backgroundColor = .clear
        v.isOpaque = false
        v.antialiasingMode = .multisampling4X
        v.isUserInteractionEnabled = false          // SwiftUI handles the touches
        v.rendersContinuously = false
        if let t = TakoyakiController.shared {
            v.scene = t.scene
            v.pointOfView = t.cameraNode
        }
        v.delegate = controller
        controller.update(active: active, level: level, reduceMotion: reduceMotion)
        controller.attach(v)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        controller.update(active: active, level: level, reduceMotion: reduceMotion)
    }
}

// MARK: - The toy

/// The takoyaki you can play with: drag to roll it any way, flick to send it spinning, tap to
/// make it hop and twirl, and press and hold to switch the microphone, so a stray touch while
/// playing never cuts the call.
struct TakoyakiToy: View {
    var active: Bool
    var level: Float
    var toggle: () -> Void

    static let holdSeconds = 0.6

    @State private var controller = TakoyakiController()
    @State private var hold: CGFloat = 0           // ring around the takoyaki while held, 0…1
    @State private var holdTask: Task<Void, Never>?
    @State private var touching = false
    @State private var dragging = false
    @State private var fired = false
    @State private var lastTranslation = CGSize.zero
    @State private var hops = 0

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            ZStack {
                TakoyakiOrb(active: active, level: level, controller: controller)
                    .keyframeAnimator(initialValue: Hop(), trigger: hops) { content, h in
                        content
                            .scaleEffect(x: h.sx, y: h.sy, anchor: .bottom)
                            .offset(y: h.y)
                    } keyframes: { _ in
                        KeyframeTrack(\.sy) {
                            SpringKeyframe(0.88, duration: 0.08)
                            SpringKeyframe(1.07, duration: 0.14)
                            SpringKeyframe(1.0, duration: 0.32)
                        }
                        KeyframeTrack(\.sx) {
                            SpringKeyframe(1.08, duration: 0.08)
                            SpringKeyframe(0.96, duration: 0.14)
                            SpringKeyframe(1.0, duration: 0.32)
                        }
                        KeyframeTrack(\.y) {
                            CubicKeyframe(0, duration: 0.08)
                            CubicKeyframe(-w * 0.07, duration: 0.15)
                            CubicKeyframe(0, duration: 0.2)
                        }
                    }
                    .scaleEffect(touching && !dragging ? 0.96 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.6), value: touching && !dragging)

                // Fills while the finger is held; at the end the switch flips.
                Circle()
                    .trim(from: 0, to: hold)
                    .stroke(TakomicColor.kin, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(2)
                    .shadow(color: TakomicColor.kin.opacity(0.7), radius: 4)
                    .opacity(hold > 0.01 ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in changed(v, width: w) }
                    .onEnded { v in ended(v) }
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(active ? Text("マイクを停止") : Text("マイクを開始"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
    }

    private struct Hop { var sx: CGFloat = 1; var sy: CGFloat = 1; var y: CGFloat = 0 }

    private func changed(_ v: DragGesture.Value, width: CGFloat) {
        if !touching {
            touching = true
            dragging = false
            fired = false
            lastTranslation = .zero
            startHold()
        }
        if !dragging, !fired, hypot(v.translation.width, v.translation.height) > 10 {
            dragging = true
            cancelHold()
        }
        if dragging {
            let d = CGSize(width: v.translation.width - lastTranslation.width,
                           height: v.translation.height - lastTranslation.height)
            controller.drag(by: d, radius: width * 0.36)
        }
        lastTranslation = v.translation
    }

    private func ended(_ v: DragGesture.Value) {
        if dragging {
            controller.release(velocity: v.velocity)
        } else if !fired {
            cancelHold()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            hops += 1
            controller.twirl()
        }
        touching = false
        dragging = false
    }

    private func startHold() {
        holdTask?.cancel()
        withAnimation(.linear(duration: Self.holdSeconds)) { hold = 1 }
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.holdSeconds))
            guard !Task.isCancelled, touching, !dragging else { return }
            fired = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toggle()
            hops += 1
            withAnimation(.easeOut(duration: 0.35).delay(0.1)) { hold = 0 }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        withAnimation(.easeOut(duration: 0.15)) { hold = 0 }
    }
}

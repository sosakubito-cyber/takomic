import SceneKit
import simd
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The takoyaki drawn live with SceneKit, so it can be turned any way at full frame rate.
/// Model and maps come from Blender (tools/blender_takoyaki.py --only export, then
/// tools/export_takoyaki_model.py). Shared with a macOS preview tool (tools/takoyaki_preview.swift).
final class TakoyakiScene {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    /// The user's turn of the takoyaki; identity faces the front.
    let spinner = SCNNode()

    private let cookedBall: SCNNode
    private let rawBall: SCNNode
    private let toppings = SCNNode()
    private var flakes: [Flake] = []
    private var dancePhase: Double = 0

    private struct Flake {
        let node: SCNNode
        let base: simd_quatf
        let baseY: Float
        let phase: (Float, Float, Float)
        let rate: Float
    }

    init?(bundle: Bundle = .main) {
        guard let url = bundle.url(forResource: "takoyaki", withExtension: "usdc"),
              let model = try? SCNScene(url: url, options: nil) else { return nil }
        // Take nodes out with their full transform, whatever grouping the importer added.
        func named(_ n: String) -> SCNNode? {
            // USD gives each object a transform node with the mesh as a child of the same name.
            guard let top = model.rootNode.childNode(withName: n, recursively: true) else { return nil }
            var o = top
            if o.geometry == nil, let mesh = top.childNodes(passingTest: { c, _ in c.geometry != nil }).first { o = mesh }
            if o.geometry == nil { return nil }
            let c = SCNNode(geometry: o.geometry)
            c.name = n
            c.simdTransform = o.simdWorldTransform
            return c
        }
        guard let ball = named("Ball") else { return nil }

        func tex(_ name: String) -> Any? {
            guard let path = bundle.path(forResource: name, ofType: "jpg") else { return nil }
            #if os(iOS)
            return UIImage(contentsOfFile: path)
            #else
            return NSImage(contentsOfFile: path)
            #endif
        }

        // Ball: crust with the sauce painted in, and its glossy clear coat where the sauce is.
        func ballMaterial(_ prefix: String, coat: CGFloat) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            m.diffuse.contents = tex("tako_\(prefix)_color")
            m.roughness.contents = tex("tako_\(prefix)_rough")
            m.normal.contents = tex("tako_\(prefix)_normal")
            m.normal.intensity = 1
            m.metalness.contents = 0.0
            m.clearCoat.contents = tex("tako_\(prefix)_coat")
            m.clearCoat.intensity = coat
            m.clearCoatRoughness.contents = 0.10
            for p in [m.diffuse, m.roughness, m.normal, m.clearCoat] {
                p.mipFilter = .linear
                p.wrapS = .repeat
            }
            return m
        }
        cookedBall = ball
        cookedBall.geometry = ball.geometry?.copy() as? SCNGeometry
        cookedBall.geometry?.materials = [ballMaterial("cooked", coat: 1)]
        rawBall = ball.clone()
        rawBall.geometry = ball.geometry?.copy() as? SCNGeometry
        rawBall.geometry?.materials = [ballMaterial("raw", coat: 0.4)]
        rawBall.scale = SCNVector3(0.999, 0.999, 0.999)
        rawBall.opacity = 0

        func plain(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, rough: CGFloat, coat: CGFloat = 0, sided: Bool = false) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            #if os(iOS)
            m.diffuse.contents = UIColor(red: r, green: g, blue: b, alpha: 1)
            #else
            m.diffuse.contents = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            #endif
            m.roughness.contents = rough
            m.metalness.contents = 0.0
            m.clearCoat.contents = coat
            m.isDoubleSided = sided
            return m
        }
        if let mayo = named("Mayo") {
            mayo.geometry?.materials = [plain(0.99, 0.94, 0.80, rough: 0.32, coat: 0.3)]
            toppings.addChildNode(mayo)
        }
        if let nori = named("Aonori") {
            nori.geometry?.materials = [plain(0.30, 0.55, 0.16, rough: 0.55, sided: true)]
            toppings.addChildNode(nori)
        }
        let bonito = SCNMaterial()
        bonito.lightingModel = .physicallyBased
        bonito.diffuse.contents = tex("tako_katsuobushi")
        bonito.roughness.contents = 0.6
        bonito.metalness.contents = 0.0
        bonito.emission.contents = tex("tako_katsuobushi")     // light glowing through the thin shavings
        bonito.emission.intensity = 0.18
        bonito.isDoubleSided = true
        var seed: UInt64 = 21
        func rnd() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / Float(1 << 24)
        }
        for i in 0..<32 {
            guard let f = named(String(format: "Flake_%02d", i)) else { break }
            let n = f
            n.geometry?.materials = [bonito]
            toppings.addChildNode(n)
            flakes.append(Flake(node: n, base: n.simdOrientation, baseY: n.simdPosition.y,
                                phase: (rnd() * 6.28, rnd() * 6.28, rnd() * 6.28),
                                rate: rnd() < 0.5 ? 1 : 2))
        }

        spinner.addChildNode(cookedBall)
        spinner.addChildNode(rawBall)
        spinner.addChildNode(toppings)
        scene.rootNode.addChildNode(spinner)

        // Camera: the Blender view (85 mm from the front and above), Y up.
        let cam = SCNCamera()
        cam.fieldOfView = 23.9
        cam.zNear = 0.5
        cam.zFar = 30
        cameraNode.camera = cam
        cameraNode.simdPosition = [0, 5.1, 5.3]
        cameraNode.simdLook(at: [0, 0.16, 0])
        scene.rootNode.addChildNode(cameraNode)

        // Lights, placed like the Blender scene (key upper left, warm rim behind, cool fill).
        func light(_ pos: SIMD3<Float>, intensity: CGFloat, temp: CGFloat) {
            let l = SCNLight()
            l.type = .directional
            l.intensity = intensity
            l.temperature = temp
            let n = SCNNode()
            n.light = l
            n.simdPosition = pos
            n.simdLook(at: .zero)
            scene.rootNode.addChildNode(n)
        }
        light([-3.4, 4.4, 2.2], intensity: 900, temp: 4300)
        light([2.6, 2.4, -3.2], intensity: 600, temp: 3500)
        light([3.4, 1.2, 2.4], intensity: 200, temp: 7000)
        scene.lightingEnvironment.contents = tex("tako_env")
        scene.lightingEnvironment.intensity = 0.8
        scene.background.contents = nil
    }

    /// Mic on: sauce and toppings; off: the plain grilled ball.
    func setCooked(_ on: Bool, animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.45 : 0
        cookedBall.opacity = on ? 1 : 0
        rawBall.opacity = on ? 0 : 1
        toppings.opacity = on ? 1 : 0
        SCNTransaction.commit()
    }

    /// Katsuobushi sway in the heat; `speed` 1 is the resting pace (48 frames at 24 fps).
    func dance(dt: Double, speed: Double) {
        dancePhase += dt * 24 / 48 * speed * 2 * .pi
        let t = Float(dancePhase)
        for f in flakes {
            let a = 0.28 * sin(t * f.rate + f.phase.0)
            let b = 0.18 * sin(t * f.rate + f.phase.1)
            f.node.simdOrientation = f.base * simd_quatf(angle: a, axis: [1, 0, 0]) * simd_quatf(angle: b, axis: [0, 0, 1])
            var p = f.node.simdPosition
            p.y = f.baseY + 0.012 * sin(t + f.phase.2)
            f.node.simdPosition = p
        }
    }
}

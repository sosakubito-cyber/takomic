// Render the live SceneKit takoyaki to PNGs on a Mac, to tune its look without a phone.
//
//   mkdir -p /tmp/tp && cp tools/takoyaki_preview.swift /tmp/tp/main.swift
//   swiftc -O -o /tmp/takoyaki_preview /tmp/tp/main.swift ios/iPhoneMic/TakoyakiScene.swift
//   /tmp/takoyaki_preview ios/iPhoneMic/Takoyaki3D /tmp/tako_preview
//
// Writes front.png, tilt.png (turned towards the viewer), side.png (a quarter turn), raw.png.
import AppKit
import Metal
import SceneKit
import simd

let args = CommandLine.arguments
guard args.count >= 3, let bundle = Bundle(path: args[1]) else {
    print("usage: takoyaki_preview <Takoyaki3D dir> <out dir>"); exit(2)
}
let out = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
guard let t = TakoyakiScene(bundle: bundle) else { print("could not load the model"); exit(1) }
let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
renderer.scene = t.scene
renderer.pointOfView = t.cameraNode
renderer.autoenablesDefaultLighting = false

func shot(_ name: String) {
    let img = renderer.snapshot(atTime: 0, with: CGSize(width: 720, height: 720), antialiasingMode: .multisampling4X)
    guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { return }
    try? png.write(to: out.appendingPathComponent(name + ".png"))
    print("wrote", name)
}

t.dance(dt: 0, speed: 1)
shot("front")
t.spinner.simdOrientation = simd_quatf(angle: 0.7, axis: [1, 0, 0])
shot("tilt")
t.spinner.simdOrientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
shot("side")
t.spinner.simdOrientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
shot("bottom")
t.spinner.simdOrientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
t.setCooked(false, animated: false)
shot("raw")

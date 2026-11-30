import SceneKit
import UIKit

struct Theme {
    let name: String
    let zenith: UIColor, mid: UIColor, horizon: UIColor, below: UIColor
    let fog: UIColor
    let ambient: UIColor, ambientI: CGFloat
    let sun: UIColor, sunI: CGFloat
    let stars: CGFloat
    let ground: UIColor, leaf: UIColor, cloud: UIColor, glow: UIColor
    let fireflies: Bool
}

let themes: [Theme] = [
    Theme(name: "夜",
          zenith: UIColor(hex: 0x05081f), mid: UIColor(hex: 0x121a4c), horizon: UIColor(hex: 0x2d3376), below: UIColor(hex: 0x1d2360),
          fog: UIColor(hex: 0x1d2360), ambient: UIColor(hex: 0x6d79ff), ambientI: 420,
          sun: UIColor(hex: 0xc8d6ff), sunI: 650, stars: 1,
          ground: UIColor(hex: 0x2f9a86), leaf: UIColor(hex: 0x1f6b55), cloud: UIColor(hex: 0x8e95d8),
          glow: UIColor(hex: 0xfff7d6), fireflies: true),
    Theme(name: "夕焼け",
          zenith: UIColor(hex: 0x24164f), mid: UIColor(hex: 0xb9467a), horizon: UIColor(hex: 0xffb066), below: UIColor(hex: 0xd0746e),
          fog: UIColor(hex: 0xd0746e), ambient: UIColor(hex: 0xffc6a0), ambientI: 520,
          sun: UIColor(hex: 0xffc896), sunI: 900, stars: 0.25,
          ground: UIColor(hex: 0x4fa37e), leaf: UIColor(hex: 0x2e7a52), cloud: UIColor(hex: 0xffc2a6),
          glow: UIColor(hex: 0xffd39a), fireflies: true),
    Theme(name: "昼",
          zenith: UIColor(hex: 0x2e7bd6), mid: UIColor(hex: 0x6fb3f0), horizon: UIColor(hex: 0xcfe9ff), below: UIColor(hex: 0xb9dcff),
          fog: UIColor(hex: 0xb9dcff), ambient: UIColor(hex: 0xffffff), ambientI: 650,
          sun: UIColor(hex: 0xfff2d6), sunI: 1100, stars: 0,
          ground: UIColor(hex: 0x5cbf7c), leaf: UIColor(hex: 0x2f8a4e), cloud: UIColor(hex: 0xffffff),
          glow: UIColor(hex: 0xffffff), fireflies: false)
]

/// The floating-island world. `root` is the play space: its origin is the centre of the
/// play area on the floor, -Z is "forward". Recentering moves `root`, not the camera.
final class World {
    let scene = SCNScene()
    let root = SCNNode()
    let boundary = SCNNode()
    private(set) var themeIndex = 0

    private let groundMat = SCNMaterial(), rockMat = SCNMaterial(), leafMat = SCNMaterial()
    private let trunkMat = SCNMaterial(), crystalMat = SCNMaterial(), cloudMat = SCNMaterial(), fireflyMat = SCNMaterial()
    private let ambient = SCNLight(), sun = SCNLight()
    private var crystals: [(SCNNode, Float)] = []
    private var fireflies: [(SCNNode, simd_float3, Float)] = []
    private let fireflyRoot = SCNNode()
    private var cloudScroll: Float = 0
    private var rng = SeededRandom(seed: 42)

    init() {
        scene.rootNode.addChildNode(root)
        scene.fogStartDistance = 30
        scene.fogEndDistance = 190
        scene.fogDensityExponent = 1.2

        for m in [groundMat, rockMat, leafMat, trunkMat] { m.lightingModel = .lambert }
        rockMat.diffuse.contents = UIColor(hex: 0x3b3358)
        trunkMat.diffuse.contents = UIColor(hex: 0x5a3b2e)
        crystalMat.lightingModel = .blinn
        crystalMat.diffuse.contents = UIColor(hex: 0x7ff5dc)
        crystalMat.emission.contents = UIColor(hex: 0x2fd6b0)
        crystalMat.specular.contents = UIColor.white
        fireflyMat.lightingModel = .constant
        fireflyMat.diffuse.contents = UIColor(hex: 0xffd27a)

        // Lights live in the play space so shading turns with it.
        let a = SCNNode(); ambient.type = .ambient; a.light = ambient; root.addChildNode(a)
        let s = SCNNode(); sun.type = .directional; s.light = sun
        s.eulerAngles = SCNVector3(-0.9, -0.6, 0); root.addChildNode(s)

        // Home island: the player stands on its top (y = 0).
        root.addChildNode(island(radius: 15, trees: 0))
        for _ in 0..<28 {
            let ang = rng.range(0, 2 * .pi), d = rng.range(3.5, 13)
            let x = sin(ang) * d, z = -cos(ang) * d
            if z < -1 && abs(x) < 2.6 { continue }   // keep the view to the menu clear
            root.addChildNode(tree(x: x, z: z, size: rng.range(0.8, 1.6)))
        }
        let spots: [(Float, Float)] = [(-2.2, -2.8), (2.8, -3.2), (3.6, 1.8), (-3.4, 2.2), (0.4, 4.2)]
        for (i, p) in spots.enumerated() {
            let c = crystal(size: i % 2 == 0 ? 0.22 : 0.3)
            c.position = SCNVector3(p.0, 0.9, p.1)
            root.addChildNode(c)
            crystals.append((c, Float(i)))
        }

        // Far islands.
        let far: [(Float, Float, Float, CGFloat, Int)] = [(-45, 4, -70, 9, 6), (60, -8, -55, 7, 4), (80, 10, 30, 11, 7),
                                                         (-70, -4, 40, 8, 5), (10, 14, 95, 12, 8), (-20, -14, -120, 14, 9)]
        for f in far {
            let n = island(radius: f.3, trees: f.4)
            n.position = SCNVector3(f.0, f.1, f.2)
            root.addChildNode(n)
        }

        // Sea of clouds.
        cloudMat.lightingModel = .constant
        cloudMat.diffuse.contents = World.cloudImage()
        cloudMat.diffuse.wrapS = .repeat
        cloudMat.diffuse.wrapT = .repeat
        cloudMat.isDoubleSided = true
        cloudMat.writesToDepthBuffer = false
        let cloudPlane = SCNPlane(width: 700, height: 700)
        cloudPlane.materials = [cloudMat]
        let clouds = SCNNode(geometry: cloudPlane)
        clouds.eulerAngles.x = -.pi / 2
        clouds.position = SCNVector3(0, -24, 0)
        root.addChildNode(clouds)

        // Fireflies (plain nodes so both eyes see exactly the same thing).
        let ffGeo = SCNSphere(radius: 0.018)
        ffGeo.segmentCount = 6
        ffGeo.materials = [fireflyMat]
        root.addChildNode(fireflyRoot)
        for _ in 0..<50 {
            let ang = rng.range(0, 2 * .pi), d = rng.range(2, 12)
            let n = SCNNode(geometry: ffGeo)
            let base = simd_float3(cos(ang) * d, rng.range(0.4, 3.2), sin(ang) * d)
            n.simdPosition = base
            fireflyRoot.addChildNode(n)
            fireflies.append((n, base, rng.range(0, 6.28)))
        }

        // Play-area boundary (fades in when you walk near the edge).
        let tube = SCNTube(innerRadius: 1.49, outerRadius: 1.5, height: 2.4)
        tube.radialSegmentCount = 64
        let bm = SCNMaterial()
        bm.lightingModel = .constant
        bm.diffuse.contents = World.gridImage()
        bm.diffuse.wrapS = .repeat
        bm.diffuse.wrapT = .repeat
        bm.diffuse.contentsTransform = SCNMatrix4MakeScale(16, 3, 1)
        bm.isDoubleSided = true
        bm.writesToDepthBuffer = false
        tube.materials = [bm]
        boundary.geometry = tube
        boundary.position = SCNVector3(0, 1.2, 0)
        boundary.opacity = 0
        root.addChildNode(boundary)

        apply(theme: Settings.shared.theme)
    }

    // MARK: building blocks

    private func island(radius r: CGFloat, trees: Int) -> SCNNode {
        let g = SCNNode()
        let top = SCNCone(topRadius: r, bottomRadius: r * 0.82, height: r * 0.1)
        top.radialSegmentCount = 22
        top.materials = [groundMat]
        let topNode = SCNNode(geometry: top)
        topNode.position = SCNVector3(0, Float(-r * 0.05), 0)
        g.addChildNode(topNode)
        let under = SCNCone(topRadius: r * 0.82, bottomRadius: 0, height: r * 0.75)
        under.radialSegmentCount = 11
        under.materials = [rockMat]
        let underNode = SCNNode(geometry: under)
        underNode.position = SCNVector3(0, Float(-r * 0.1 - r * 0.375), 0)
        g.addChildNode(underNode)
        for _ in 0..<trees {
            let ang = rng.range(0, 2 * .pi), d = Float(r) * rng.range(0.35, 0.85)
            g.addChildNode(tree(x: cos(ang) * d, z: sin(ang) * d, size: rng.range(0.7, 1.6)))
        }
        return g
    }

    private func tree(x: Float, z: Float, size s: Float) -> SCNNode {
        let t = SCNNode()
        t.position = SCNVector3(x, 0, z)
        let trunk = SCNCylinder(radius: CGFloat(0.12 * s), height: CGFloat(0.8 * s))
        trunk.radialSegmentCount = 6
        trunk.materials = [trunkMat]
        let tn = SCNNode(geometry: trunk)
        tn.position = SCNVector3(0, 0.4 * s, 0)
        t.addChildNode(tn)
        for k in 0..<2 {
            let w = CGFloat((0.9 - Float(k) * 0.25) * s)
            let cone = SCNCone(topRadius: 0, bottomRadius: w, height: CGFloat(1.3 * s))
            cone.radialSegmentCount = 7
            cone.materials = [leafMat]
            let cn = SCNNode(geometry: cone)
            cn.position = SCNVector3(0, (1.2 + Float(k) * 0.7) * s, 0)
            cn.eulerAngles.y = rng.range(0, 3)
            t.addChildNode(cn)
        }
        return t
    }

    private func crystal(size: CGFloat) -> SCNNode {
        let n = SCNNode()
        let up = SCNPyramid(width: size, height: size * 1.4, length: size)
        up.materials = [crystalMat]
        n.addChildNode(SCNNode(geometry: up))
        let down = SCNNode(geometry: up)
        down.eulerAngles.x = .pi
        n.addChildNode(down)
        return n
    }

    // MARK: textures

    static func skyImage(_ t: Theme) -> UIImage {
        let size = CGSize(width: 2048, height: 1024)
        return renderImage(size, opaque: true) { c in
            let colors = [t.zenith.cgColor, t.mid.cgColor, t.horizon.cgColor, t.below.cgColor, t.below.cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.3, 0.5, 0.56, 1])!
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            if t.stars > 0 {
                var r = SeededRandom(seed: 7)
                for _ in 0..<1400 {
                    let x = CGFloat(r.next()) * size.width, y = CGFloat(r.next()) * size.height * 0.46
                    let d = 1.2 + CGFloat(r.next()) * 2.2
                    c.setFillColor(UIColor(white: 1, alpha: t.stars * (0.35 + CGFloat(r.next()) * 0.65)).cgColor)
                    c.fillEllipse(in: CGRect(x: x, y: y, width: d, height: d))
                }
            }
            // Moon / sun ahead and to the left of "forward" (centre of the image is -Z).
            let ctr = CGPoint(x: size.width * 0.42, y: size.height * 0.24)
            let glow = [t.glow.cgColor, t.glow.withAlphaComponent(0.35).cgColor, t.glow.withAlphaComponent(0).cgColor] as CFArray
            let gg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glow, locations: [0, 0.22, 1])!
            c.drawRadialGradient(gg, startCenter: ctr, startRadius: 0, endCenter: ctr, endRadius: 120, options: [])
            c.setFillColor(t.glow.cgColor)
            c.fillEllipse(in: CGRect(x: ctr.x - 22, y: ctr.y - 22, width: 44, height: 44))
        }
    }

    static func cloudImage() -> UIImage {
        let s: CGFloat = 256
        var r = SeededRandom(seed: 99)
        return renderImage(CGSize(width: s, height: s)) { c in
            for _ in 0..<70 {
                let x = CGFloat(r.next()) * s, y = CGFloat(r.next()) * s, rad = 14 + CGFloat(r.next()) * 34
                let colors = [UIColor(white: 1, alpha: 0.3).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
                for ox in [-s, 0, s] {
                    for oy in [-s, 0, s] {
                        let p = CGPoint(x: x + ox, y: y + oy)
                        c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: rad, options: [])
                    }
                }
            }
        }
    }

    static func gridImage() -> UIImage {
        renderImage(CGSize(width: 64, height: 64)) { c in
            c.setFillColor(UIColor(hex: 0x3fbf9f, alpha: 0.10).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            c.setFillColor(UIColor(hex: 0x7ff5dc, alpha: 0.9).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 3, height: 64))
            c.fill(CGRect(x: 0, y: 0, width: 64, height: 3))
        }
    }

    // MARK: theme & animation

    func apply(theme i: Int) {
        themeIndex = ((i % themes.count) + themes.count) % themes.count
        let t = themes[themeIndex]
        scene.background.contents = World.skyImage(t)
        scene.fogColor = t.fog
        ambient.color = t.ambient
        ambient.intensity = t.ambientI
        sun.color = t.sun
        sun.intensity = t.sunI
        groundMat.diffuse.contents = t.ground
        leafMat.diffuse.contents = t.leaf
        cloudMat.multiply.contents = t.cloud
        fireflyRoot.isHidden = !t.fireflies
    }

    func update(time: Double, dt: Float, headLocal: simd_float3) {
        let tt = Float(time.truncatingRemainder(dividingBy: 10_000))
        for (c, i) in crystals {
            c.eulerAngles.y = tt * 0.6 + i
            c.position.y = 0.9 + Float(Int(i) % 3) * 0.25 + sin(tt * 1.3 + i) * 0.08
        }
        if !fireflyRoot.isHidden {
            for (n, base, ph) in fireflies {
                n.simdPosition = base + simd_float3(sin(tt * 0.4 + ph) * 0.5,
                                                    sin(tt * 0.9 + ph * 1.7) * 0.2,
                                                    cos(tt * 0.35 + ph) * 0.5)
            }
        }
        cloudScroll += dt * 0.004
        cloudMat.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeTranslation(cloudScroll, 0, 0),
                                                            SCNMatrix4MakeScale(7, 7, 1))
        let d = simd_length(simd_float2(headLocal.x, headLocal.z))
        boundary.opacity = CGFloat(max(0, min(1, (d - 0.9) / 0.5)))
    }
}

import SceneKit
import UIKit

final class Orb: Interactable {
    let node: SCNNode
    let gold: Bool
    let radius: Float
    let life: Float
    let base: simd_float3
    let phase: Float
    var age: Float = 0
    var hover = false
    weak var game: Game?

    var hitNode: SCNNode { node }
    var dwell: Float { gold ? 0.35 : 0.6 }

    init(node: SCNNode, gold: Bool, radius: Float, base: simd_float3) {
        self.node = node
        self.gold = gold
        self.radius = radius
        self.base = base
        self.life = gold ? 4 : 6.5
        self.phase = Float.random(in: 0...6.28)
    }

    func setHover(_ on: Bool) { hover = on }
    func activate() { game?.pop(self) }
}

/// "Pop the orbs" mini game. Orbs live in the play space (`root`).
/// Near mode: orbs float within arm's reach for hand tracking. Far mode: pop them by looking.
final class Game {
    static let duration: Float = 45

    private let root: SCNNode
    private(set) var on = false
    private(set) var score = 0
    private(set) var timeLeft: Float = 0
    private(set) var orbs: [Orb] = []
    private var spawnIn: Float = 0
    private var bursts: [(node: SCNNode, vel: [simd_float3], age: Float)] = []

    var near = true
    var headLocal = simd_float3(0, 1.5, 0)
    var headYaw: Float = 0
    var panFor: ((simd_float3) -> Float)?
    var onScore: (() -> Void)?
    var onEnd: ((Int) -> Void)?

    private let normalMat = SCNMaterial(), goldMat = SCNMaterial(), shardMat = SCNMaterial(), goldShardMat = SCNMaterial()
    private let glowMat = SCNMaterial(), goldGlowMat = SCNMaterial()
    private let shardGeo = SCNPyramid(width: 0.02, height: 0.028, length: 0.02)
    private let goldShardGeo = SCNPyramid(width: 0.02, height: 0.028, length: 0.02)
    private let haptic = UIImpactFeedbackGenerator(style: .medium)

    init(root: SCNNode) {
        self.root = root
        normalMat.lightingModel = .blinn
        normalMat.diffuse.contents = Palette.ember
        normalMat.emission.contents = UIColor(hex: 0xa83a10)
        goldMat.lightingModel = .blinn
        goldMat.diffuse.contents = UIColor(hex: 0xffd84a)
        goldMat.emission.contents = UIColor(hex: 0xb88a00)
        for (m, c) in [(shardMat, UIColor(hex: 0xffa060)), (goldShardMat, UIColor(hex: 0xffe066))] {
            m.lightingModel = .constant
            m.diffuse.contents = c
        }
        shardGeo.materials = [shardMat]
        goldShardGeo.materials = [goldShardMat]
        for (m, c) in [(glowMat, UIColor(hex: 0xffa060)), (goldGlowMat, UIColor(hex: 0xffe680))] {
            m.lightingModel = .constant
            m.diffuse.contents = glowImage(c)
            m.blendMode = .add
            m.writesToDepthBuffer = false
        }
    }

    func start() {
        stop()
        on = true
        score = 0
        timeLeft = Game.duration
        spawnIn = 0.6
        haptic.prepare()
    }

    func stop() {
        on = false
        for o in orbs { o.node.removeFromParentNode() }
        orbs.removeAll()
    }

    /// touch: fingertips / palms in play-space coordinates.
    func update(dt: Float, time: Double, touch: [simd_float3]) {
        let tt = Float(time.truncatingRemainder(dividingBy: 10_000))

        for i in stride(from: bursts.count - 1, through: 0, by: -1) {
            bursts[i].age += dt
            let b = bursts[i]
            for (k, s) in b.node.childNodes.enumerated() where k < b.vel.count {
                bursts[i].vel[k].y -= 3 * dt
                s.simdPosition += bursts[i].vel[k] * dt
                s.eulerAngles.x += dt * 8
            }
            b.node.opacity = CGFloat(max(0, 1 - b.age / 0.6))
            if b.age > 0.6 {
                b.node.removeFromParentNode()
                bursts.remove(at: i)
            }
        }

        guard on else { return }
        timeLeft -= dt
        if timeLeft <= 0 {
            stop()
            onEnd?(score)
            return
        }

        spawnIn -= dt
        if spawnIn <= 0 && orbs.count < 4 {
            spawn()
            spawnIn = Float.random(in: 0.7...1.5)
        }

        var toPop: [Orb] = []
        var expired: [Orb] = []
        for o in orbs {
            o.age += dt
            let grow = min(1, o.age * 4) * (o.hover ? 1.15 : 1)
            o.node.scale = SCNVector3(grow, grow, grow)
            o.node.simdPosition = o.base + simd_float3(0, sin(tt * 2 + o.phase) * (near ? 0.02 : 0.12), 0)
            o.node.eulerAngles.y += dt
            o.node.opacity = CGFloat(max(0, min(1, (o.life - o.age) / 0.8)))
            if o.age > o.life { expired.append(o); continue }
            for p in touch where simd_distance(p, o.node.simdPosition) < o.radius + 0.045 {
                toPop.append(o)
                break
            }
        }
        for o in expired {
            o.node.removeFromParentNode()
            orbs.removeAll { $0 === o }
        }
        for o in toPop { pop(o) }
    }

    private func spawn() {
        let gold = Float.random(in: 0...1) < 0.16
        let yaw = headYaw + Float.random(in: -1.1...1.1)
        let pos: simd_float3
        let radius: Float
        if near {
            let d = Float.random(in: 0.38...0.62)
            pos = simd_float3(headLocal.x - sin(yaw) * d, headLocal.y + Float.random(in: -0.35...0.12), headLocal.z - cos(yaw) * d)
            radius = 0.055
        } else {
            let d = Float.random(in: 2.5...5)
            pos = simd_float3(headLocal.x - sin(yaw) * d, headLocal.y + Float.random(in: -0.3...1.4), headLocal.z - cos(yaw) * d)
            radius = 0.28
        }
        let geo = SCNSphere(radius: CGFloat(radius))
        geo.segmentCount = 16
        geo.materials = [gold ? goldMat : normalMat]
        let n = SCNNode(geometry: geo)
        n.categoryBitMask = Mask.interactive
        n.simdPosition = pos
        n.scale = SCNVector3(0.01, 0.01, 0.01)

        let glowSize = CGFloat(radius * 4)
        let glowPlane = SCNPlane(width: glowSize, height: glowSize)
        glowPlane.materials = [gold ? goldGlowMat : glowMat]
        let glow = SCNNode(geometry: glowPlane)
        glow.constraints = [SCNBillboardConstraint()]
        n.addChildNode(glow)

        root.addChildNode(n)
        let o = Orb(node: n, gold: gold, radius: radius, base: pos)
        o.game = self
        orbs.append(o)
        Sound.shared.play("spawn", pan: panFor?(pos) ?? 0)
    }

    func pop(_ o: Orb) {
        guard on, let i = orbs.firstIndex(where: { $0 === o }) else { return }
        orbs.remove(at: i)
        score += o.gold ? 3 : 1
        let p = o.node.simdPosition
        o.node.removeFromParentNode()
        burst(at: p, gold: o.gold)
        Sound.shared.play(o.gold ? "gold" : "pop", pan: panFor?(p) ?? 0)
        haptic.impactOccurred()
        onScore?()
    }

    private func burst(at p: simd_float3, gold: Bool) {
        let g = SCNNode()
        g.simdPosition = p
        var vel: [simd_float3] = []
        let speed: Float = near ? 0.7 : 2.4
        for _ in 0..<12 {
            let s = SCNNode(geometry: gold ? goldShardGeo : shardGeo)
            if !near { s.scale = SCNVector3(3, 3, 3) }
            g.addChildNode(s)
            let v = simd_normalize(simd_float3(Float.random(in: -1...1), Float.random(in: -0.4...1), Float.random(in: -1...1)))
            vel.append(v * speed * Float.random(in: 0.6...1.2))
        }
        root.addChildNode(g)
        bursts.append((node: g, vel: vel, age: 0))
    }
}

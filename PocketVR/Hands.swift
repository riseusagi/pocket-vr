import ARKit
import SceneKit
import Vision

typealias Joint = VNHumanHandPoseObservation.JointName

struct HandPose {
    var joints: [Joint: simd_float3]   // world (ARKit) coordinates, metres
    var pinch: Bool
    var chirality: VNChirality
}

/// Finds hands in the back-camera image with Vision and lifts them into 3D.
/// Depth comes from LiDAR when the phone has it, otherwise from the size of the palm.
final class HandTracker {
    var onResult: (([HandPose]) -> Void)?
    private let queue = DispatchQueue(label: "pocketvr.hands", qos: .userInteractive)
    private var busy = false
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()

    /// Call on the main thread with the newest frame; frames are skipped while one is in flight.
    func process(frame: ARFrame) {
        guard !busy else { return }
        busy = true
        let pixels = frame.capturedImage
        let depth = frame.sceneDepth?.depthMap
        let K = frame.camera.intrinsics
        let T = frame.camera.transform
        let res = frame.camera.imageResolution
        queue.async { [weak self] in
            guard let self = self else { return }
            var poses: [HandPose] = []
            let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:])
            do {
                try handler.perform([self.request])
                for obs in self.request.results ?? [] {
                    if let p = HandTracker.lift(obs, depth: depth, K: K, T: T, res: res) { poses.append(p) }
                }
            } catch {}
            DispatchQueue.main.async {
                self.busy = false
                self.onResult?(poses)
            }
        }
    }

    private static func lift(_ obs: VNHumanHandPoseObservation, depth: CVPixelBuffer?,
                             K: simd_float3x3, T: simd_float4x4, res: CGSize) -> HandPose? {
        guard let all = try? obs.recognizedPoints(.all) else { return nil }
        let pts = all.filter { $0.value.confidence > 0.3 }
        guard let wrist = pts[.wrist], let midMCP = pts[.middleMCP] else { return nil }

        let W = Float(res.width), H = Float(res.height)
        func px(_ p: VNRecognizedPoint) -> simd_float2 {
            simd_float2(Float(p.location.x) * W, (1 - Float(p.location.y)) * H)
        }
        let palmPx = simd_length(px(wrist) - px(midMCP))
        guard palmPx > 6 else { return nil }

        let fx = K[0][0], fy = K[1][1], cx = K[2][0], cy = K[2][1]
        var palmDepth = fx * 0.09 / palmPx          // adult palm ≈ 9 cm wrist→knuckle
        var lidar = false

        if let dm = depth {
            CVPixelBufferLockBaseAddress(dm, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(dm, .readOnly) }
            let ids: [Joint] = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]
            var ds: [Float] = []
            for id in ids {
                if let p = pts[id], let d = sample(dm, Float(p.location.x), 1 - Float(p.location.y)) { ds.append(d) }
            }
            if ds.count >= 2 {
                ds.sort()
                palmDepth = ds[ds.count / 2]
                lidar = true
            }
            if lidar {
                var joints: [Joint: simd_float3] = [:]
                for (id, p) in pts {
                    var d = palmDepth
                    if let s = sample(dm, Float(p.location.x), 1 - Float(p.location.y)) {
                        d = min(max(s, palmDepth - 0.1), palmDepth + 0.1)
                    }
                    joints[id] = unproject(px(p), d, fx, fy, cx, cy, T)
                }
                return finish(joints, pts, palmPx, px, obs)
            }
        }

        guard palmDepth > 0.12, palmDepth < 1.2 else { return nil }
        var joints: [Joint: simd_float3] = [:]
        for (id, p) in pts { joints[id] = unproject(px(p), palmDepth, fx, fy, cx, cy, T) }
        return finish(joints, pts, palmPx, px, obs)
    }

    private static func finish(_ joints: [Joint: simd_float3], _ pts: [Joint: VNRecognizedPoint], _ palmPx: Float,
                               _ px: (VNRecognizedPoint) -> simd_float2, _ obs: VNHumanHandPoseObservation) -> HandPose {
        var pinch = false
        if let t = pts[.thumbTip], let i = pts[.indexTip] {
            pinch = simd_length(px(t) - px(i)) < palmPx * 0.3
        }
        return HandPose(joints: joints, pinch: pinch, chirality: obs.chirality)
    }

    private static func unproject(_ q: simd_float2, _ d: Float, _ fx: Float, _ fy: Float,
                                  _ cx: Float, _ cy: Float, _ T: simd_float4x4) -> simd_float3 {
        let local = simd_float4((q.x - cx) / fx * d, -(q.y - cy) / fy * d, -d, 1)
        let w = T * local
        return simd_float3(w.x, w.y, w.z)
    }

    /// u, v: 0…1 from the top-left. The caller must hold the base-address lock.
    private static func sample(_ dm: CVPixelBuffer, _ u: Float, _ v: Float) -> Float? {
        guard let base = CVPixelBufferGetBaseAddress(dm) else { return nil }
        let w = CVPixelBufferGetWidth(dm), h = CVPixelBufferGetHeight(dm)
        let row = CVPixelBufferGetBytesPerRow(dm)
        let x = min(w - 1, max(0, Int(u * Float(w))))
        let y = min(h - 1, max(0, Int(v * Float(h))))
        let d = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)[x]
        return (d.isFinite && d > 0.1 && d < 1.5) ? d : nil
    }
}

/// Draws one tracked hand as joints and bones.
final class HandView {
    static let joints: [Joint] = [.wrist,
                                  .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
                                  .indexMCP, .indexPIP, .indexDIP, .indexTip,
                                  .middleMCP, .middlePIP, .middleDIP, .middleTip,
                                  .ringMCP, .ringPIP, .ringDIP, .ringTip,
                                  .littleMCP, .littlePIP, .littleDIP, .littleTip]
    static let bones: [(Joint, Joint)] = [
        (.wrist, .thumbCMC), (.thumbCMC, .thumbMP), (.thumbMP, .thumbIP), (.thumbIP, .thumbTip),
        (.wrist, .indexMCP), (.indexMCP, .indexPIP), (.indexPIP, .indexDIP), (.indexDIP, .indexTip),
        (.wrist, .middleMCP), (.middleMCP, .middlePIP), (.middlePIP, .middleDIP), (.middleDIP, .middleTip),
        (.wrist, .ringMCP), (.ringMCP, .ringPIP), (.ringPIP, .ringDIP), (.ringDIP, .ringTip),
        (.wrist, .littleMCP), (.littleMCP, .littlePIP), (.littlePIP, .littleDIP), (.littleDIP, .littleTip),
        (.indexMCP, .middleMCP), (.middleMCP, .ringMCP), (.ringMCP, .littleMCP)
    ]

    let node = SCNNode()
    private var jointNodes: [Joint: SCNNode] = [:]
    private var boneNodes: [SCNNode] = []
    private var targets: [Joint: simd_float3] = [:]
    private(set) var positions: [Joint: simd_float3] = [:]
    private var lastSeen: CFTimeInterval = -10
    private(set) var pinching = false
    private(set) var isTracked = false

    init(tint: UIColor) {
        let jm = SCNMaterial()
        jm.lightingModel = .constant
        jm.diffuse.contents = tint
        let tm = SCNMaterial()
        tm.lightingModel = .constant
        tm.diffuse.contents = Palette.ember
        let bm = SCNMaterial()
        bm.lightingModel = .constant
        bm.diffuse.contents = tint.withAlphaComponent(0.6)
        let jointGeo = SCNSphere(radius: 0.0075)
        jointGeo.segmentCount = 10
        jointGeo.materials = [jm]
        let tipGeo = SCNSphere(radius: 0.011)
        tipGeo.segmentCount = 12
        tipGeo.materials = [tm]
        let boneGeo = SCNCylinder(radius: 0.0035, height: 1)
        boneGeo.radialSegmentCount = 6
        boneGeo.materials = [bm]
        for j in HandView.joints {
            let n = SCNNode(geometry: j == .indexTip ? tipGeo : jointGeo)
            n.isHidden = true
            node.addChildNode(n)
            jointNodes[j] = n
        }
        for _ in HandView.bones {
            let n = SCNNode(geometry: boneGeo)
            n.isHidden = true
            node.addChildNode(n)
            boneNodes.append(n)
        }
        node.isHidden = true
    }

    func set(_ pose: HandPose, time: CFTimeInterval) {
        targets = pose.joints
        pinching = pose.pinch
        lastSeen = time
    }

    func clear() {
        lastSeen = -10
        targets = [:]
        positions = [:]
        pinching = false
        isTracked = false
        node.isHidden = true
    }

    /// Smooths toward the latest detection. `node` must sit at the scene root (world space).
    func update(time: CFTimeInterval) {
        isTracked = time - lastSeen < 0.3
        node.isHidden = !isTracked
        guard isTracked else {
            positions = [:]
            pinching = false
            return
        }
        for j in HandView.joints {
            guard let n = jointNodes[j] else { continue }
            guard let t = targets[j] else {
                n.isHidden = true
                positions[j] = nil
                continue
            }
            let p: simd_float3
            if let old = positions[j] { p = old + (t - old) * 0.5 } else { p = t }
            positions[j] = p
            n.simdPosition = p
            n.isHidden = false
        }
        for (i, b) in HandView.bones.enumerated() {
            let n = boneNodes[i]
            guard let a = positions[b.0], let c = positions[b.1] else { n.isHidden = true; continue }
            let len = simd_distance(a, c)
            guard len > 0.002 else { n.isHidden = true; continue }
            n.isHidden = false
            n.simdPosition = (a + c) / 2
            n.simdScale = simd_float3(1, len, 1)
            n.simdLook(at: c, up: simd_float3(0, 1, 0), localFront: simd_float3(0, 1, 0))
        }
    }

    /// Fingertips plus the palm centre, in world space.
    var touchPoints: [simd_float3] {
        guard isTracked else { return [] }
        var r: [simd_float3] = []
        for j in [Joint.indexTip, .middleTip, .thumbTip, .ringTip, .littleTip] {
            if let p = positions[j] { r.append(p) }
        }
        if let w = positions[.wrist], let m = positions[.middleMCP] { r.append((w + m) / 2) }
        return r
    }

    var indexTip: simd_float3? { isTracked ? positions[.indexTip] : nil }
}

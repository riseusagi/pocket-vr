import ARKit
import SceneKit
import UIKit

/// The VR screen: ARKit gives the head pose (6DoF), two SceneKit views draw the left and right eye,
/// Vision tracks the hands. Everything is updated from one display-link tick on the main thread.
final class VRViewController: UIViewController {
    private let session = ARSession()
    private let world = World()
    private let settings = Settings.shared

    private let leftClip = UIView(), rightClip = UIView()
    private let leftView = SCNView(), rightView = SCNView()
    private let head = SCNNode(), eyeL = SCNNode(), eyeR = SCNNode()

    private let tracker = HandTracker()
    private let hands = [HandView(tint: Palette.mint), HandView(tint: UIColor(hex: 0x9fd8ff))]
    private var game: Game!

    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var centered = false

    // 3D interface
    private let menu = SCNNode()
    private var titlePanel: Panel!
    private var buttons: [Button3D] = []
    private var startButton: Button3D!, themeButton: Button3D!, handsButton: Button3D!
    private var hud: Panel!, toast: Panel!
    private var reticle: SCNNode!
    private var reticleImages: [UIImage] = []
    private var reticleStep = -1
    private var toastText = ""
    private var toastUntil: CFTimeInterval = 0
    private var resultText = ""
    private var hudSecond = -1

    // input state
    private var gazeTarget: Interactable?
    private var gazeTime: Float = 0
    private var gazeLock: Interactable?
    private var buttonCooldown: CFTimeInterval = 0
    private var wasPinching = false
    private var trackingHint = ""
    private var boundaryWarned = false
    private let closeButton = UIButton(type: .system)

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscapeRight }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    // MARK: setup

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        for c in [leftClip, rightClip] {
            c.clipsToBounds = true
            c.backgroundColor = .black
            view.addSubview(c)
        }
        leftClip.addSubview(leftView)
        rightClip.addSubview(rightView)

        world.scene.rootNode.addChildNode(head)
        for eye in [eyeL, eyeR] {
            let cam = SCNCamera()
            cam.zNear = 0.01
            cam.zFar = 900
            cam.projectionDirection = .vertical
            cam.fieldOfView = CGFloat(settings.fov)
            eye.camera = cam
            head.addChildNode(eye)
        }
        let halfIPD = settings.ipd / 2000
        eyeL.position = SCNVector3(-halfIPD, 0, 0)
        eyeR.position = SCNVector3(halfIPD, 0, 0)

        for (v, eye) in [(leftView, eyeL), (rightView, eyeR)] {
            v.scene = world.scene
            v.pointOfView = eye
            v.isPlaying = true
            v.rendersContinuously = true
            v.preferredFramesPerSecond = 60
            v.antialiasingMode = .multisampling2X
            v.backgroundColor = .black
            v.isUserInteractionEnabled = false
        }

        for h in hands { world.scene.rootNode.addChildNode(h.node) }

        game = Game(root: world.root)
        game.panFor = { [weak self] p in self?.pan(forLocal: p) ?? 0 }
        game.onScore = { [weak self] in self?.refreshHUD(force: true) }
        game.onEnd = { [weak self] s in self?.gameEnded(score: s) }

        buildMenu()
        buildHeadUI()

        tracker.onResult = { [weak self] poses in self?.receive(poses) }

        closeButton.setTitle("×", for: .normal)
        closeButton.titleLabel?.font = roundedFont(26, .bold)
        closeButton.tintColor = .white
        closeButton.backgroundColor = UIColor(white: 0, alpha: 0.4)
        closeButton.layer.cornerRadius = 12
        closeButton.alpha = 0.6
        closeButton.accessibilityLabel = "スタート画面にもどる"
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(closeButton)

        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap))
        view.addGestureRecognizer(tap)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(onHold(_:)))
        hold.minimumPressDuration = 0.7
        view.addGestureRecognizer(hold)
    }

    private func buildMenu() {
        menu.position = SCNVector3(0, settings.eyeHeight - 0.18, -0.62)
        menu.eulerAngles.x = -0.28
        world.root.addChildNode(menu)

        let bg = Panel(0.56, 0.62, pxPerM: 900) { r in
            fillRound(r.insetBy(dx: 4, dy: 4), radius: 44, color: Palette.panel)
        }
        bg.node.position = SCNVector3(0, 0, -0.004)
        menu.addChildNode(bg.node)

        titlePanel = Panel(0.5, 0.13) { [weak self] r in
            guard let self = self else { return }
            drawCentered("ポケットVR", in: CGRect(x: 0, y: 0, width: r.width, height: r.height * 0.62),
                         font: roundedFont(r.height * 0.42, .heavy), color: Palette.ink)
            let sub = self.resultText.isEmpty ? "ベスト \(self.settings.best)点" : self.resultText
            drawCentered(sub, in: CGRect(x: 0, y: r.height * 0.58, width: r.width, height: r.height * 0.42),
                         font: roundedFont(r.height * 0.22, .bold),
                         color: self.resultText.isEmpty ? Palette.mute : Palette.peach)
        }
        titlePanel.node.position = SCNVector3(0, 0.21, 0)
        menu.addChildNode(titlePanel.node)

        startButton = addButton("ゲームスタート", y: 0.085) { [weak self] in self?.startGame() }
        themeButton = addButton("景色: \(themes[world.themeIndex].name)", y: 0) { [weak self] in self?.nextTheme() }
        _ = addButton("正面をリセット", y: -0.085) { [weak self] in self?.recenter(silent: false) }
        handsButton = addButton(handsLabel(), y: -0.17) { [weak self] in self?.toggleHands() }

        let help = Panel(0.52, 0.06) { r in
            drawCentered("指でタッチ ・ つまむ ・ 見つめる で選択\n画面を長押しで正面をリセット", in: r,
                         font: roundedFont(r.height * 0.3, .medium), color: Palette.mute)
        }
        help.node.position = SCNVector3(0, -0.255, 0)
        menu.addChildNode(help.node)
    }

    private func addButton(_ label: String, y: Float, action: @escaping () -> Void) -> Button3D {
        let b = Button3D(label: label, width: 0.48, height: 0.07, action: action)
        b.panel.node.position = SCNVector3(0, y, 0)
        menu.addChildNode(b.panel.node)
        buttons.append(b)
        return b
    }

    private func buildHeadUI() {
        hud = Panel(0.28, 0.045, overlay: true) { [weak self] r in
            guard let self = self, let g = self.game else { return }
            fillRound(r.insetBy(dx: 2, dy: 2), radius: r.height * 0.4, color: UIColor(hex: 0x0c1034, alpha: 0.75))
            let font = roundedFont(r.height * 0.46, .heavy)
            drawCentered("のこり \(Int(ceil(max(0, g.timeLeft))))秒", in: CGRect(x: 0, y: 0, width: r.width / 2, height: r.height),
                         font: font, color: Palette.ink)
            drawCentered("スコア \(g.score)", in: CGRect(x: r.width / 2, y: 0, width: r.width / 2, height: r.height),
                         font: font, color: Palette.peach)
        }
        hud.node.position = SCNVector3(0, 0.1, -0.5)
        hud.node.isHidden = true
        head.addChildNode(hud.node)

        toast = Panel(0.44, 0.045, overlay: true) { [weak self] r in
            guard let self = self, !self.toastText.isEmpty else { return }
            fillRound(r.insetBy(dx: 2, dy: 2), radius: r.height * 0.4, color: UIColor(white: 0, alpha: 0.62))
            drawCentered(self.toastText, in: r.insetBy(dx: 12, dy: 0), font: roundedFont(r.height * 0.38, .bold), color: Palette.ink)
        }
        toast.node.position = SCNVector3(0, -0.11, -0.5)
        toast.node.isHidden = true
        head.addChildNode(toast.node)

        reticleImages = (0...20).map { VRViewController.ringImage(progress: CGFloat($0) / 20) }
        let plane = SCNPlane(width: 0.03, height: 0.03)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        m.diffuse.contents = reticleImages[0]
        plane.materials = [m]
        reticle = SCNNode(geometry: plane)
        reticle.renderingOrder = 1001
        reticle.position = SCNVector3(0, 0, -1)
        head.addChildNode(reticle)
    }

    static func ringImage(progress p: CGFloat) -> UIImage {
        let s: CGFloat = 96
        return renderImage(CGSize(width: s, height: s)) { c in
            c.setFillColor(UIColor(white: 1, alpha: 0.95).cgColor)
            c.fillEllipse(in: CGRect(x: s / 2 - 7, y: s / 2 - 7, width: 14, height: 14))
            c.setStrokeColor(UIColor(white: 1, alpha: 0.35).cgColor)
            c.setLineWidth(6)
            c.strokeEllipse(in: CGRect(x: 14, y: 14, width: s - 28, height: s - 28))
            if p > 0 {
                c.setStrokeColor(Palette.ember.cgColor)
                c.setLineWidth(10)
                c.setLineCap(.round)
                c.addArc(center: CGPoint(x: s / 2, y: s / 2), radius: (s - 28) / 2,
                         startAngle: -.pi / 2, endAngle: -.pi / 2 + p * 2 * .pi, clockwise: false)
                c.strokePath()
            }
        }
    }

    // MARK: layout & lifecycle

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let W = view.bounds.width, H = view.bounds.height, half = W / 2
        leftClip.frame = CGRect(x: 0, y: 0, width: half, height: H)
        rightClip.frame = CGRect(x: half, y: 0, width: half, height: H)
        // Put each eye's image centre under its lens: points per millimetre on iPhone screens.
        let ptsPerMM: CGFloat = traitCollection.displayScale > 2.5 ? 6.04 : 6.42
        let sep = min(half * 1.2, CGFloat(settings.ipd) * ptsPerMM)
        leftView.frame = CGRect(x: half / 2 - sep / 2, y: 0, width: half, height: H)
        rightView.frame = CGRect(x: sep / 2 - half / 2, y: 0, width: half, height: H)
        let inset = view.safeAreaInsets
        closeButton.frame = CGRect(x: max(10, inset.left), y: 10, width: 44, height: 44)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        Sound.shared.start()
        runSession()
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        link?.invalidate()
        link = nil
        session.pause()
        game.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func runSession() {
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravity
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            c.frameSemantics.insert(.sceneDepth)
        }
        session.run(c, options: [.resetTracking, .removeExistingAnchors])
        centered = false
    }

    @objc private func close() { dismiss(animated: true) }

    // MARK: frame loop

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = Float(lastTick == 0 ? 1.0 / 60 : min(0.05, now - lastTick))
        lastTick = now
        guard let frame = session.currentFrame else { return }

        head.simdTransform = frame.camera.transform
        handleTracking(frame.camera.trackingState)
        if settings.handsOn { tracker.process(frame: frame) }
        for h in hands { h.update(time: now) }

        let headLocal = world.root.simdConvertPosition(head.simdWorldPosition, from: nil)
        let fwd = world.root.simdConvertVector(head.simdWorldFront, from: nil)
        game.headLocal = headLocal
        game.headYaw = atan2(-fwd.x, -fwd.z)
        world.update(time: now, dt: dt, headLocal: headLocal)

        let touchWorld = hands.flatMap { $0.touchPoints }
        let touchLocal = touchWorld.map { world.root.simdConvertPosition($0, from: nil) }
        game.update(dt: dt, time: now, touch: touchLocal)

        updateGaze(dt: dt, now: now)
        updatePokes(now: now)
        updatePinch(now: now)
        updateBoundary(headLocal)
        refreshHUD(force: false)
        if !toastText.isEmpty && now > toastUntil {
            toastText = ""
            toast.node.isHidden = true
        }
    }

    private func handleTracking(_ state: ARCamera.TrackingState) {
        var hint = ""
        switch state {
        case .normal:
            if !centered {
                centered = true
                recenter(silent: true)
                say(settings.handsOn ? "ようこそ！ ボタンに指でさわってみてね" : "ようこそ！ ボタンを見つめて選んでね", 3)
            }
        case .notAvailable:
            hint = "トラッキングを準備中…"
        case .limited(let reason):
            switch reason {
            case .excessiveMotion: hint = "ゆっくり動いてね"
            case .insufficientFeatures: hint = "明るい場所で、物がある方を向いてね"
            case .initializing, .relocalizing: hint = "まわりを確認中…"
            @unknown default: hint = "まわりを確認中…"
            }
        }
        if hint != trackingHint {
            trackingHint = hint
            if !hint.isEmpty { say(hint, 2.5) }
        }
    }

    /// Puts the play-space origin under the player's feet, facing where they look.
    private func recenter(silent: Bool) {
        let p = head.simdWorldPosition
        let f = head.simdWorldFront
        let yaw = atan2(-f.x, -f.z)
        world.root.simdPosition = simd_float3(p.x, p.y - settings.eyeHeight, p.z)
        world.root.simdOrientation = simd_quatf(angle: yaw, axis: simd_float3(0, 1, 0))
        menu.position = SCNVector3(0, settings.eyeHeight - 0.18, -0.62)
        if !silent {
            Sound.shared.play("click")
            say("正面をリセットしました", 1.5)
        }
    }

    // MARK: input

    private func interactable(for node: SCNNode) -> Interactable? {
        if let b = buttons.first(where: { $0.hitNode === node }) { return b }
        if let o = game.orbs.first(where: { $0.hitNode === node }) { return o }
        return nil
    }

    private func updateGaze(dt: Float, now: CFTimeInterval) {
        let from = head.simdWorldPosition
        let dir = head.simdWorldFront
        let options: [String: Any] = [
            SCNHitTestOption.categoryBitMask.rawValue: Mask.interactive,
            SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue,
            SCNHitTestOption.ignoreHiddenNodes.rawValue: true,
            SCNHitTestOption.backFaceCulling.rawValue: false
        ]
        let hits = world.scene.rootNode.hitTestWithSegment(from: SCNVector3(from), to: SCNVector3(from + dir * 30), options: options)
        let hit = hits.first
        let target = hit.flatMap { interactable(for: $0.node) }

        let dist = hit.map { simd_distance(from, simd_float3($0.worldCoordinates)) } ?? 2
        let d = max(0.3, min(dist - 0.01, 8))
        reticle.position = SCNVector3(0, 0, -d)
        reticle.scale = SCNVector3(d, d, 1)

        if target !== gazeTarget {
            gazeTarget?.setHover(false)
            gazeTarget = target
            target?.setHover(true)
            gazeTime = 0
            if target !== gazeLock { gazeLock = nil }
        }
        var progress: Float = 0
        if let t = gazeTarget, t !== gazeLock {
            gazeTime += dt
            progress = gazeTime / t.dwell
            if progress >= 1 {
                activate(t, now: now)
                progress = 0
            }
        }
        let step = Int((min(1, progress) * 20).rounded())
        if step != reticleStep {
            reticleStep = step
            reticle.geometry?.firstMaterial?.diffuse.contents = reticleImages[step]
        }
    }

    private func activate(_ t: Interactable, now: CFTimeInterval) {
        if t is Button3D {
            guard now > buttonCooldown else { return }
            buttonCooldown = now + 0.6
            Sound.shared.play("click")
        }
        gazeLock = t
        gazeTime = 0
        t.activate()
    }

    /// Pressing a menu button with a fingertip.
    private func updatePokes(now: CFTimeInterval) {
        guard !menu.isHidden, now > buttonCooldown else { return }
        let tips = hands.compactMap { $0.indexTip }
        guard !tips.isEmpty else { return }
        for b in buttons {
            for t in tips {
                let lp = b.hitNode.simdConvertPosition(t, from: nil)
                if abs(lp.x) < 0.24 && abs(lp.y) < 0.038 && lp.z < 0.02 && lp.z > -0.09 {
                    b.setHover(true)
                    activate(b, now: now)
                    return
                }
            }
        }
    }

    /// Pinching thumb and index selects whatever you are looking at.
    private func updatePinch(now: CFTimeInterval) {
        let pinching = hands.contains { $0.isTracked && $0.pinching }
        if pinching && !wasPinching, let t = gazeTarget { activate(t, now: now) }
        wasPinching = pinching
    }

    @objc private func onTap() {
        if let t = gazeTarget { activate(t, now: CACurrentMediaTime()) }
    }

    @objc private func onHold(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { recenter(silent: false) }
    }

    private func receive(_ poses: [HandPose]) {
        guard settings.handsOn else { return }
        let now = CACurrentMediaTime()
        var left: HandPose?, right: HandPose?
        for p in poses {
            if p.chirality == .left && left == nil { left = p }
            else if right == nil { right = p }
            else if left == nil { left = p }
        }
        if let l = left { hands[0].set(l, time: now) }
        if let r = right { hands[1].set(r, time: now) }
    }

    private func updateBoundary(_ h: simd_float3) {
        let d = simd_length(simd_float2(h.x, h.z))
        if d > 1.35 && !boundaryWarned {
            boundaryWarned = true
            Sound.shared.play("warn")
            say("プレイエリアの端です。真ん中にもどってね", 2.5)
        }
        if d < 1.1 { boundaryWarned = false }
    }

    // MARK: game & menu actions

    private func startGame() {
        resultText = ""
        titlePanel.redraw()
        game.near = settings.handsOn
        game.start()
        menu.isHidden = true
        hud.node.isHidden = false
        hudSecond = -1
        refreshHUD(force: true)
        Sound.shared.play("start")
        say(settings.handsOn ? "玉を指でさわって割ろう！ 金色は3点" : "玉を見つめて割ろう！ 金色は3点", 2.5)
    }

    private func gameEnded(score: Int) {
        let isBest = score > settings.best
        if isBest { settings.best = score }
        resultText = isBest ? "\(score)点！ ベスト更新！" : "\(score)点！（ベスト \(settings.best)点）"
        titlePanel.redraw()
        startButton.label = "もう一回"
        menu.isHidden = false
        hud.node.isHidden = true
        Sound.shared.play("end")
    }

    private func refreshHUD(force: Bool) {
        guard game.on else { return }
        let s = Int(ceil(max(0, game.timeLeft)))
        if force || s != hudSecond {
            hudSecond = s
            hud.redraw()
        }
    }

    private func nextTheme() {
        world.apply(theme: world.themeIndex + 1)
        settings.theme = world.themeIndex
        themeButton.label = "景色: \(themes[world.themeIndex].name)"
    }

    private func handsLabel() -> String { settings.handsOn ? "手の追跡: ON" : "手の追跡: OFF" }

    private func toggleHands() {
        settings.handsOn.toggle()
        handsButton.label = handsLabel()
        if !settings.handsOn { hands.forEach { $0.clear() } }
        say(settings.handsOn ? "手の追跡をONにしました" : "手の追跡をOFFにしました（見つめて選択）", 2)
    }

    private func say(_ s: String, _ seconds: Double = 1.8) {
        toastText = s
        toastUntil = CACurrentMediaTime() + seconds
        toast.redraw()
        toast.node.isHidden = false
    }

    /// Stereo pan (-1…1) for a sound at a play-space position.
    private func pan(forLocal p: simd_float3) -> Float {
        let w = world.root.simdConvertPosition(p, from: nil)
        let local = head.simdConvertPosition(w, from: nil)
        let l = simd_length(local)
        return l > 0.001 ? local.x / l : 0
    }
}

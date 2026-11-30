import ARKit
import AVFoundation
import UIKit

/// The first screen: how to set up, settings, and the start button.
final class StartViewController: UIViewController {
    private let settings = Settings.shared
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let bestLabel = UILabel()
    private let note = UILabel()
    private let ipdValue = UILabel(), fovValue = UILabel()
    private let backdrop = CAGradientLayer()

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscapeRight }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.night
        backdrop.colors = [UIColor(hex: 0x05081f).cgColor, UIColor(hex: 0x1d2360).cgColor]
        view.layer.insertSublayer(backdrop, at: 0)

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let width = stack.widthAnchor.constraint(equalToConstant: 560)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            width
        ])

        let title = makeLabel("ポケットVR", 36, .heavy)
        let lead = makeLabel("iPhoneをVRゴーグルに入れて遊ぶ、夜空に浮かぶ小さな島。歩くと本当に動けて（6DoF）、自分の手で玉をさわって割れます。",
                             16, .medium, Palette.mute)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(lead)

        var cfg = UIButton.Configuration.filled()
        cfg.title = "VRで始める"
        cfg.baseBackgroundColor = Palette.ember
        cfg.baseForegroundColor = UIColor(hex: 0x2a1100)
        cfg.cornerStyle = .large
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var b = a
            b.font = roundedFont(19, .heavy)
            return b
        }
        let start = UIButton(configuration: cfg)
        start.heightAnchor.constraint(equalToConstant: 56).isActive = true
        start.addAction(UIAction { [weak self] _ in self?.startVR() }, for: .touchUpInside)
        stack.addArrangedSubview(start)

        note.font = roundedFont(14, .medium)
        note.textColor = Palette.peach
        note.numberOfLines = 0
        note.isHidden = true
        stack.addArrangedSubview(note)

        stack.addArrangedSubview(makeLabel("準備", 18, .heavy))
        stack.addArrangedSubview(makeLabel("""
        ・前にカメラ用の穴があるゴーグルを使う（背面カメラで位置と手を読み取ります）
        ・明るくて、まわりに物がない場所で。目安は半径1.5mです
        ・iPhoneは横向き、ホームバーが右になる向きでセット
        ・画面を長押しすると、いま見ている方向が正面になります
        """, 15, .medium, Palette.ink))

        stack.addArrangedSubview(makeLabel("設定", 18, .heavy))

        let handsSwitch = UISwitch()
        handsSwitch.isOn = settings.handsOn
        handsSwitch.onTintColor = Palette.mint
        handsSwitch.addAction(UIAction { [weak self] a in
            self?.settings.handsOn = (a.sender as? UISwitch)?.isOn ?? true
        }, for: .valueChanged)
        stack.addArrangedSubview(row(makeLabel("手の追跡（カメラで指を認識）", 15, .bold), handsSwitch, nil))

        let height = UISegmentedControl(items: ["立って遊ぶ", "座って遊ぶ"])
        height.selectedSegmentIndex = settings.eyeHeight > 1.35 ? 0 : 1
        height.selectedSegmentTintColor = Palette.mint
        height.addAction(UIAction { [weak self] a in
            let i = (a.sender as? UISegmentedControl)?.selectedSegmentIndex ?? 0
            self?.settings.eyeHeight = i == 0 ? 1.55 : 1.15
        }, for: .valueChanged)
        stack.addArrangedSubview(row(makeLabel("遊び方", 15, .bold), height, nil))

        let ipd = makeSlider(min: 50, max: 76, value: settings.ipd)
        ipd.addAction(UIAction { [weak self] a in
            guard let self = self, let s = a.sender as? UISlider else { return }
            let v = s.value.rounded()
            self.settings.ipd = v
            self.ipdValue.text = "\(Int(v))mm"
        }, for: .valueChanged)
        ipdValue.text = "\(Int(settings.ipd))mm"
        stack.addArrangedSubview(row(makeLabel("レンズの間隔", 15, .bold), ipd, ipdValue))

        let fov = makeSlider(min: 60, max: 110, value: settings.fov)
        fov.addAction(UIAction { [weak self] a in
            guard let self = self, let s = a.sender as? UISlider else { return }
            let v = s.value.rounded()
            self.settings.fov = v
            self.fovValue.text = "\(Int(v))°"
        }, for: .valueChanged)
        fovValue.text = "\(Int(settings.fov))°"
        stack.addArrangedSubview(row(makeLabel("視野の広さ", 15, .bold), fov, fovValue))

        stack.addArrangedSubview(makeLabel("左右の絵が二重に見えるときは「レンズの間隔」を、ゆがむ・狭いときは「視野の広さ」を動かしてください。",
                                           13, .medium, Palette.mute))

        var info: [String] = []
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            info.append("このiPhoneはLiDAR対応：手の奥行きを正確に測れます。")
        } else {
            info.append("LiDARなしの機種では、手の大きさから距離を推定します。")
        }
        stack.addArrangedSubview(makeLabel(info.joined(separator: "\n"), 13, .medium, Palette.mute))

        bestLabel.font = roundedFont(15, .bold)
        bestLabel.textColor = Palette.peach
        stack.addArrangedSubview(bestLabel)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        bestLabel.text = "ベストスコア \(settings.best)点"
    }

    private func startVR() {
        guard ARWorldTrackingConfiguration.isSupported else {
            show("このiPhoneはARKitの位置トラッキングに対応していません。")
            return
        }
        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
            show("カメラが許可されていません。設定アプリ → ポケットVR → カメラ をオンにしてください。")
            return
        }
        note.isHidden = true
        let vr = VRViewController()
        vr.modalPresentationStyle = .fullScreen
        present(vr, animated: true)
    }

    private func show(_ s: String) {
        note.text = s
        note.isHidden = false
    }

    private func makeLabel(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor = Palette.ink) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = roundedFont(size, weight)
        l.textColor = color
        l.numberOfLines = 0
        return l
    }

    private func makeSlider(min: Float, max: Float, value: Float) -> UISlider {
        let s = UISlider()
        s.minimumValue = min
        s.maximumValue = max
        s.value = value
        s.minimumTrackTintColor = Palette.ember
        return s
    }

    private func row(_ name: UILabel, _ control: UIView, _ value: UILabel?) -> UIStackView {
        let r = UIStackView()
        r.axis = .horizontal
        r.alignment = .center
        r.spacing = 12
        name.setContentHuggingPriority(.required, for: .horizontal)
        name.widthAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true
        r.addArrangedSubview(name)
        r.addArrangedSubview(control)
        if let v = value {
            v.font = roundedFont(15, .bold)
            v.textColor = Palette.ink
            v.textAlignment = .right
            v.widthAnchor.constraint(equalToConstant: 56).isActive = true
            r.addArrangedSubview(v)
        }
        r.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return r
    }
}

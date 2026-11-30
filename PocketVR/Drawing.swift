import UIKit
import SceneKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255,
                  green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255,
                  alpha: alpha)
    }
}

enum Palette {
    static let night = UIColor(hex: 0x0b1030)
    static let ink = UIColor(hex: 0xf4f1ff)
    static let mute = UIColor(hex: 0xb9b6e0)
    static let mint = UIColor(hex: 0x3fbf9f)
    static let ember = UIColor(hex: 0xff8a3d)
    static let peach = UIColor(hex: 0xffb27a)
    static let panel = UIColor(hex: 0x0c1034, alpha: 0.86)
}

/// Bit used for everything the gaze ray and fingers can select.
enum Mask {
    static let interactive = 2
}

func roundedFont(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
    let f = UIFont.systemFont(ofSize: size, weight: weight)
    if let d = f.fontDescriptor.withDesign(.rounded) {
        return UIFont(descriptor: d, size: size)
    }
    return f
}

/// Draws text centred (both ways) inside a rect. Call inside an image renderer.
func drawCentered(_ s: String, in r: CGRect, font: UIFont, color: UIColor) {
    let p = NSMutableParagraphStyle()
    p.alignment = .center
    p.lineBreakMode = .byWordWrapping
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: p]
    let str = NSAttributedString(string: s, attributes: attrs)
    let h = str.boundingRect(with: CGSize(width: r.width, height: .greatestFiniteMagnitude),
                             options: [.usesLineFragmentOrigin], context: nil).height
    str.draw(with: CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h),
             options: [.usesLineFragmentOrigin], context: nil)
}

func fillRound(_ r: CGRect, radius: CGFloat, color: UIColor) {
    color.setFill()
    UIBezierPath(roundedRect: r, cornerRadius: radius).fill()
}

func renderImage(_ size: CGSize, opaque: Bool = false, _ draw: (CGContext) -> Void) -> UIImage {
    let fmt = UIGraphicsImageRendererFormat()
    fmt.scale = 1
    fmt.opaque = opaque
    return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in draw(ctx.cgContext) }
}

/// Soft round glow, used for orbs and the sun / moon.
func glowImage(_ color: UIColor, size: CGFloat = 128) -> UIImage {
    renderImage(CGSize(width: size, height: size)) { c in
        let colors = [color.cgColor, color.withAlphaComponent(0.3).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.3, 1])!
        let ctr = CGPoint(x: size / 2, y: size / 2)
        c.drawRadialGradient(g, startCenter: ctr, startRadius: 0, endCenter: ctr, endRadius: size / 2, options: [])
    }
}

/// Small deterministic random generator so the world looks the same every launch.
struct SeededRandom {
    private var s: UInt64
    init(seed: UInt64) { s = seed }
    mutating func next() -> Float {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return Float(Double(s >> 11) / Double(UInt64(1) << 53))
    }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * next() }
}

/// A flat picture in the 3D world, drawn with UIKit.
final class Panel {
    let node: SCNNode
    let plane: SCNPlane
    private let pxPerM: CGFloat
    private let painter: (CGRect) -> Void

    /// overlay: always drawn on top (for head-locked UI).
    init(_ width: CGFloat, _ height: CGFloat, pxPerM: CGFloat = 1400, overlay: Bool = false,
         painter: @escaping (CGRect) -> Void) {
        self.pxPerM = pxPerM
        self.painter = painter
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.writesToDepthBuffer = false
        if overlay { m.readsFromDepthBuffer = false }
        let p = SCNPlane(width: width, height: height)
        p.materials = [m]
        let n = SCNNode(geometry: p)
        if overlay { n.renderingOrder = 1000 }
        plane = p
        node = n
        redraw()
    }

    func redraw() {
        let size = CGSize(width: (plane.width * pxPerM).rounded(), height: (plane.height * pxPerM).rounded())
        let p = painter
        plane.firstMaterial?.diffuse.contents = renderImage(size) { _ in p(CGRect(origin: .zero, size: size)) }
    }
}

/// Anything the player can select by looking, pinching, tapping or touching.
protocol Interactable: AnyObject {
    var hitNode: SCNNode { get }
    var dwell: Float { get }
    func setHover(_ on: Bool)
    func activate()
}

final class Button3D: Interactable {
    private(set) var panel: Panel!
    var label: String { didSet { if label != oldValue { panel.redraw() } } }
    private var hover = false
    private let action: () -> Void
    let dwell: Float = 1.0
    var hitNode: SCNNode { panel.node }

    init(label: String, width: CGFloat, height: CGFloat, action: @escaping () -> Void) {
        self.label = label
        self.action = action
        panel = Panel(width, height) { [unowned self] r in self.paint(r) }
        panel.node.categoryBitMask = Mask.interactive
    }

    private func paint(_ r: CGRect) {
        let box = r.insetBy(dx: 6, dy: 6)
        fillRound(box, radius: box.height / 2, color: hover ? Palette.ember : UIColor(white: 1, alpha: 0.13))
        drawCentered(label, in: r, font: roundedFont(r.height * 0.42, .heavy),
                     color: hover ? UIColor(hex: 0x2a1100) : Palette.ink)
    }

    func setHover(_ on: Bool) {
        guard on != hover else { return }
        hover = on
        panel.redraw()
        let s: Float = on ? 1.04 : 1
        panel.node.scale = SCNVector3(s, s, 1)
    }

    func activate() { action() }
}

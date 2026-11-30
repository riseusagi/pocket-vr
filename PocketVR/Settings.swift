import Foundation

/// User settings, kept in UserDefaults.
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private func float(_ key: String, _ fallback: Float) -> Float {
        d.object(forKey: key) == nil ? fallback : d.float(forKey: key)
    }
    private func bool(_ key: String, _ fallback: Bool) -> Bool {
        d.object(forKey: key) == nil ? fallback : d.bool(forKey: key)
    }

    /// Distance between the goggle lenses / eyes, in millimetres.
    var ipd: Float {
        get { float("ipd", 63) }
        set { d.set(newValue, forKey: "ipd") }
    }
    /// Vertical field of view per eye, in degrees.
    var fov: Float {
        get { float("fov", 85) }
        set { d.set(newValue, forKey: "fov") }
    }
    /// Eye height above the virtual floor, in metres (standing ≈ 1.55, sitting ≈ 1.15).
    var eyeHeight: Float {
        get { float("eyeHeight", 1.55) }
        set { d.set(newValue, forKey: "eyeHeight") }
    }
    var handsOn: Bool {
        get { bool("handsOn", true) }
        set { d.set(newValue, forKey: "handsOn") }
    }
    var theme: Int {
        get { d.integer(forKey: "theme") }
        set { d.set(newValue, forKey: "theme") }
    }
    var best: Int {
        get { d.integer(forKey: "best") }
        set { d.set(newValue, forKey: "best") }
    }
}

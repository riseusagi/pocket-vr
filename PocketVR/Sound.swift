import AVFoundation

/// Tiny synthesizer: short tones generated in code, panned left/right.
final class Sound {
    static let shared = Sound()

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var next = 0
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var started = false

    private init() {
        for _ in 0..<6 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        buffers["pop"] = tone(740, sweep: 1.7, dur: 0.18, vol: 0.45)
        buffers["gold"] = tone(990, sweep: 2.0, dur: 0.28, vol: 0.45)
        buffers["spawn"] = tone(660, sweep: 1.3, dur: 0.12, vol: 0.18, triangle: true)
        buffers["click"] = tone(520, sweep: 1.4, dur: 0.1, vol: 0.35)
        buffers["start"] = tone(440, sweep: 2.0, dur: 0.35, vol: 0.4)
        buffers["end"] = tone(523, sweep: 2.0, dur: 0.6, vol: 0.4)
        buffers["warn"] = tone(330, sweep: 0.6, dur: 0.3, vol: 0.4, triangle: true)
    }

    func start() {
        guard !started else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            players.forEach { $0.play() }
            started = true
        } catch {
            started = false
        }
    }

    /// pan: -1 (left) … 1 (right)
    func play(_ name: String, pan: Float = 0) {
        if !started { start() }
        guard started, let b = buffers[name] else { return }
        let p = players[next]
        next = (next + 1) % players.count
        p.pan = max(-1, min(1, pan))
        p.scheduleBuffer(b, at: nil, options: [.interrupts], completionHandler: nil)
        if !p.isPlaying { p.play() }
    }

    private func tone(_ f: Double, sweep: Double, dur: Double, vol: Float, triangle: Bool = false) -> AVAudioPCMBuffer {
        let rate = 44_100.0
        let n = AVAudioFrameCount(rate * dur)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        b.frameLength = n
        let data = b.floatChannelData![0]
        var phase = 0.0
        for i in 0..<Int(n) {
            let t = Double(i) / rate
            let k = t / dur
            phase += 2 * Double.pi * f * pow(sweep, k) / rate
            let s = triangle ? (2 / Double.pi) * asin(sin(phase)) : sin(phase)
            let env = exp(-4.5 * k) * min(1, t * 300)
            data[i] = Float(s * env) * vol
        }
        return b
    }
}

import AppKit

/// The pet's own little sounds, made in code (no sound files). Very quiet on
/// purpose: Leo's snore should be something you notice only when the room
/// around you is quiet. Off with the "Pet sounds" setting, and silent when
/// the Mac is muted (it plays through the normal output).
@MainActor
enum PetSounds {
    /// How loud, 0 … 1 (system volume still applies on top).
    static let volume: Float = 0.12

    /// A soft snore: a low, breathy rasp that swells and fades over a breath in.
    static func snore() {
        variant = (variant + 1) % snores.count
        guard let s = snores[variant] else { return }
        s.stop()
        s.volume = volume
        s.play()
    }

    private static var variant = 0
    private static let snores: [NSSound?] = [snoreSound(seed: 1, pitch: 1), snoreSound(seed: 2, pitch: 0.93), snoreSound(seed: 3, pitch: 1.06)]

    /// Noise through a low-pass filter, flapping at about 30 Hz (the soft
    /// palate), under a slow swell: about a second long.
    static func snoreWAV(seed: UInt64, pitch: Double, rate: Int = 22_050) -> Data {
        let duration = 1.15
        let n = Int(duration * Double(rate))
        var state = seed &* 6_364_136_223_846_793_005 &+ 1
        func noise() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(Int64(bitPattern: state >> 11) % 2_000_001) / 1_000_000 - 1
        }
        var samples = [Int16](repeating: 0, count: n)
        var low = 0.0, low2 = 0.0
        let flutter = 31.0 * pitch
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            let u = t / duration
            // Swell in, a longer fade out.
            let env = u < 0.35 ? pow(sin(.pi / 2 * u / 0.35), 2) : pow(cos(.pi / 2 * (u - 0.35) / 0.65), 1.6)
            // Two one-pole low-passes: a dark, breathy noise.
            low += 0.08 * (noise() - low)
            low2 += 0.12 * (low - low2)
            let flap = 0.55 + 0.45 * sin(2 * .pi * flutter * t) * sin(2 * .pi * flutter * 0.5 * t + 0.7)
            let hum = 0.25 * sin(2 * .pi * 92 * pitch * t) * flap
            let v = env * (low2 * 3.2 * flap + hum * 0.4)
            samples[i] = Int16(max(-1, min(1, v)) * 32_000)
        }
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + n * 2))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); put(UInt32(n * 2))
        samples.withUnsafeBufferPointer { b in
            for s in b { put(s) }
        }
        return d
    }

    private static func snoreSound(seed: UInt64, pitch: Double) -> NSSound? {
        NSSound(data: snoreWAV(seed: seed, pitch: pitch))
    }
}

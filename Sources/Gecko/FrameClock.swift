import AppKit
import GeckoCore
import QuartzCore

/// Drives the simulation from the display's refresh (CADisplayLink, macOS 14+).
///
/// - Bound to the display the gecko is on, so it follows that display's
///   refresh rate (60 Hz, ProMotion 120 Hz, external monitors).
/// - When the gecko is calm (resting: only breathing and blinking) or only
///   moving its head, the frame
///   rate is lowered to save CPU and battery; it goes back up when it moves.
/// - Stopped entirely while the gecko is hidden or the displays sleep.
@MainActor
final class FrameClock: NSObject {
    var onFrame: ((Double) -> Void)?

    private var link: CADisplayLink?
    private weak var screen: NSScreen?
    private var lastTimestamp: CFTimeInterval?
    private var activity: GeckoSimulation.Activity?

    var isRunning: Bool { link != nil }

    func start(on screen: NSScreen) {
        guard link == nil || self.screen !== screen else { return }
        stop()
        self.screen = screen
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
        activity = nil
        setActivity(.active)
    }

    func stop() {
        link?.invalidate()
        link = nil
        lastTimestamp = nil
    }

    /// Calm: 20 fps is plenty for breathing. Gentle (head turns): 30 fps.
    /// Active: 60 fps. Not 120 on ProMotion displays: for a small creature
    /// the difference is barely visible and it would double the CPU cost.
    func setActivity(_ level: GeckoSimulation.Activity) {
        guard level != activity, let link else { return }
        activity = level
        switch level {
        case .calm: link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 24, preferred: 20)
        case .gentle: link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        case .active: link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTimestamp.map { now - $0 } ?? (1.0 / 60.0)
        lastTimestamp = now
        // After sleep or a stall, don't let the gecko jump.
        onFrame?(min(max(dt, 0), 1.0 / 15.0))
    }
}

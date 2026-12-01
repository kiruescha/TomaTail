import AppKit
import GeckoCore

/// `Gecko --selftest <seconds>`: runs normally, then prints frame timing,
/// CPU, memory and how the WindowServer sees our overlay windows, and quits.
/// Used to check Phase 1 without eyeballing everything.
@MainActor
final class SelfTest {
    static func requestedDuration() -> Double? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest") else { return nil }
        return i + 1 < args.count ? Double(args[i + 1]) ?? 15 : 15
    }

    /// `--seed N` makes runs comparable.
    static func requestedSeed() -> UInt64? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--seed"), i + 1 < args.count else { return nil }
        return UInt64(args[i + 1])
    }

    private let duration: Double
    private let overlay: OverlayController
    private let simulation: GeckoSimulation
    private let start = Date()
    private let cpuStart = SelfTest.cpuSeconds()
    private var dts: [Double] = []
    private var calmFrames = 0
    private var gentleFrames = 0
    private var stateFrames: [BehaviourState: Int] = [:]
    private var lastHead: Vec2?
    private var distance = 0.0
    private var maxStep = 0.0

    // `--synthetic-cursor`: a scripted pointer (wander, park near the gecko,
    // flick past it) so cursor behaviour and its CPU cost can be measured
    // without touching the real mouse.
    private let synthetic = CommandLine.arguments.contains("--synthetic-cursor")
    private var synthTime = 0.0
    private var synthLast: Vec2?
    private var synthVelocity = Vec2.zero
    private var synthStill = 0.0
    private var synthAnchor: Vec2?
    var windowReport: (() -> String)?
    private var surfaceFrames: [String: Int] = [:]
    private var hiddenFrames = 0

    func syntheticCursor(dt: Double, screens: [DesktopScreen]) -> CursorInput? {
        guard synthetic else { return nil }
        let head = simulation.locomotion.position
        guard let s = screens.first(where: { $0.frame.contains(head) }) ?? screens.first else { return nil }
        synthTime += dt
        let t = synthTime, L = simulation.settings.length
        let cycle = t.truncatingRemainder(dividingBy: 15)
        let w = s.walkable
        var p: Vec2
        if cycle < 6 {          // wander around the display
            synthAnchor = nil
            p = w.center + Vec2(0.3 * w.width * sin(0.45 * t), 0.25 * w.height * sin(0.33 * t + 1))
        } else if cycle < 11 {  // park in front of the gecko
            if synthAnchor == nil { synthAnchor = head + simulation.locomotion.forward * (1.5 * L) }
            p = synthAnchor!
        } else if cycle < 11.3 { // flick past it
            if synthAnchor == nil || cycle - dt < 11 { synthAnchor = head }
            p = synthAnchor! + Vec2(-4 * L + 8 * L * (cycle - 11) / 0.3, 0.5 * L)
        } else {
            p = synthLast ?? w.center
        }
        if let last = synthLast, dt > 0 {
            synthStill = p.distance(to: last) > 0.25 ? 0 : synthStill + dt
            synthVelocity = GMath.damp(synthVelocity, (p - last) / dt, rate: 25, dt: dt)
            if synthStill > 0.1 { synthVelocity = .zero }
            // Phase changes jump the pointer: a warp, not a flick.
            if p.distance(to: last) > 3 * L { synthVelocity = .zero; synthStill = 1 }
        }
        synthLast = p
        return CursorInput(position: p, velocity: synthVelocity, stillTime: synthStill,
                           onSameDisplay: DesktopGeometry.screen(containing: p, in: screens)?.id == s.id)
    }

    init(duration: Double, overlay: OverlayController, simulation: GeckoSimulation) {
        self.duration = duration
        self.overlay = overlay
        self.simulation = simulation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    func recordFrame(dt: Double, activity: GeckoSimulation.Activity, state: BehaviourState) {
        dts.append(dt)
        if activity == .calm { calmFrames += 1 }
        if activity == .gentle { gentleFrames += 1 }
        stateFrames[state, default: 0] += 1
        if case .window = simulation.surface { surfaceFrames["window", default: 0] += 1 } else { surfaceFrames["desktop", default: 0] += 1 }
        if !simulation.occluders.isEmpty { hiddenFrames += 1 }
        let head = simulation.locomotion.position
        if let last = lastHead {
            let d = head.distance(to: last)
            distance += d
            maxStep = max(maxStep, d)
        }
        lastHead = head
    }

    private func finish() {
        let wall = Date().timeIntervalSince(start)
        let cpu = Self.cpuSeconds() - cpuStart
        let sorted = dts.sorted()
        func pct(_ p: Double) -> Double { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        var lines: [String] = []
        lines.append("GECKO SELFTEST (\(String(format: "%.1f", wall)) s)")
        lines.append(String(format: "frames: %d  avg fps: %.1f  dt p50: %.1f ms  p95: %.1f ms  max: %.1f ms",
                            dts.count, Double(dts.count) / wall, pct(0.5) * 1000, pct(0.95) * 1000, (sorted.last ?? 0) * 1000))
        let n = Double(max(1, dts.count))
        lines.append(String(format: "calm frames: %.0f%%  gentle (head only): %.0f%%", Double(calmFrames) / n * 100, Double(gentleFrames) / n * 100))
        lines.append("states (frames): " + stateFrames.sorted { $0.value > $1.value }.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", "))
        lines.append(String(format: "cpu: %.1f%% of one core  resident memory: %.1f MB", cpu / wall * 100, Self.residentMB()))
        let entries = simulation.behaviour.entries
        lines.append("cursor: " + (synthetic ? "synthetic" : "real") + ", entries: "
                     + BehaviourState.cursorDriven.map { "\($0.rawValue) \(entries[$0] ?? 0)" }.sorted().joined(separator: ", "))
        if let w = windowReport?() { lines.append(w) }
        lines.append("surface (frames): " + surfaceFrames.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", ")
                     + ", partly behind windows: \(hiddenFrames)")
        lines.append(String(format: "head travelled: %.0f pt  largest single-frame move: %.1f pt", distance, maxStep))

        for w in overlay.windowList {
            lines.append("window #\(w.windowNumber): visible=\(w.isVisible) ignoresMouseEvents=\(w.ignoresMouseEvents) "
                         + "opaque=\(w.isOpaque) level=\(w.level.rawValue) bg-alpha=\(w.backgroundColor.alphaComponent) "
                         + "frame=\(NSStringFromRect(w.frame)) canBecomeKey=\(w.canBecomeKey)")
        }
        // What the WindowServer reports for our process.
        let pid = ProcessInfo.processInfo.processIdentifier
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        for w in info where (w[kCGWindowOwnerPID as String] as? Int32) == pid {
            lines.append("quartz: layer=\(w[kCGWindowLayer as String] ?? "?") alpha=\(w[kCGWindowAlpha as String] ?? "?") "
                         + "bounds=\(w[kCGWindowBounds as String] ?? "?")")
        }
        print(lines.joined(separator: "\n"))
        fflush(stdout)
        NSApp.terminate(nil)
    }

    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    private static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }
}

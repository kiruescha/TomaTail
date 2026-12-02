import AppKit
import GeckoCore
import GeckoRender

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

    /// `--pet gecko|chameleon|spider` runs the self-test with that pet (not saved).
    static func requestedPet() -> PetKind? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--pet"), i + 1 < args.count else { return nil }
        return PetKind(rawValue: args[i + 1])
    }

    /// `--fast-build [N]`: the spider builds its web N times faster (default 8).
    static func buildSpeed() -> Double {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--fast-build") else { return 1 }
        return i + 1 < args.count ? Double(args[i + 1]) ?? 8 : 8
    }

    /// `--seed N` makes runs comparable.
    static func requestedSeed() -> UInt64? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--seed"), i + 1 < args.count else { return nil }
        return UInt64(args[i + 1])
    }

    private let duration: Double
    private let overlay: OverlayController
    private let pet: Pet
    /// The gecko's simulation (nil for other pets: gecko-only checks are skipped).
    private let simulation: GeckoSimulation!
    private var spider: SpiderPet? { pet as? SpiderPet }
    private let start = Date()
    private let cpuStart = SelfTest.cpuSeconds()
    private var dts: [Double] = []
    private var calmFrames = 0
    private var gentleFrames = 0
    private var stateFrames: [String: Int] = [:]
    /// Per pet state: frames, wall time and CPU time (spider: building / idle / tearing).
    private var byState = PhaseMeter()
    /// Spider: building / idle (finished web, pointer away) / cursor loop.
    private var bySegment = PhaseMeter()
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
    private let windowTracker: WindowTracker

    // `--synthetic-windows`: a real test window of our own (the tracker is told
    // to treat it as an app window) that opens under the gecko, carries it
    // around, closes under it, and reopens over it, on a 14 s loop. Measures
    // riding accuracy and checks that the overlay sits at the right place in
    // the window stack.
    private let syntheticWindowsOn = CommandLine.arguments.contains("--synthetic-windows")
    private var testWindow: NSWindow?
    private var winTime = 0.0
    private var winBase = Rect(x: 0, y: 0, width: 1, height: 1)
    private var winFrame: Rect?
    private var seated = false
    private var rideOffset: Vec2?
    private var rideErrors: [Double] = []
    private var orderChecks = 0
    private var orderOK = 0
    private var orderFailures: [String] = []
    private var sinceOrderCheck = 0.0
    /// The synthetic window is "being dragged": the app treats the mouse as held.
    private(set) var dragging = false

    func syntheticWindows(dt: Double, screens: [DesktopScreen]) {
        guard syntheticWindowsOn, simulation != nil else { return }
        let L = simulation.settings.length
        let head = simulation.locomotion.position
        guard let s = screens.first(where: { $0.frame.contains(head) }) ?? screens.first else { return }
        let w = testWindow ?? makeTestWindow()
        let id = UInt32(w.windowNumber)
        winTime += dt
        let t = winTime.truncatingRemainder(dividingBy: 14)
        let area = s.walkable
        func fit(_ r: Rect) -> Rect {
            Rect(x: GMath.clamp(r.minX, area.minX + 10, area.maxX - r.width - 10),
                 y: GMath.clamp(r.minY, area.minY + 10, area.maxY - r.height - 10), width: r.width, height: r.height)
        }
        var frame: Rect?
        dragging = (t > 1.3 && t < 5.6) || (t > 6 && t < 8.6)
        if t < 9 {
            if winFrame == nil || t < dt * 1.5 {
                // Opens under the gecko, its head in the upper middle.
                winBase = fit(Rect(x: head.x - 2.5 * L, y: head.y - 2.2 * L, width: 5 * L, height: 3.2 * L))
                seated = false
                rideOffset = nil
            }
            var f = winBase
            if t > 1.5 && t < 5.5 {
                let u = t - 1.5
                let amp = Vec2(min(3 * L, (area.width - f.width) / 2 - 20), min(1.2 * L, (area.height - f.height) / 2 - 20))
                let w = 2 * Double.pi * u / 4  // one loop, back where it started
                f.origin += Vec2(amp.x * sin(w), amp.y * (1 - cos(w)) / 2)
                f = fit(f)
            } else if t > 6.2 && t < 8.6 {
                // Dragged off the right edge of the screen: it must let go and stay on screen.
                f.origin.x += 700 * (t - 6.2)
            }
            frame = f
        } else if t >= 11 && t < 13.9 {
            if winFrame == nil {  // reopens over the gecko
                winBase = fit(Rect(x: head.x - 1.5 * L, y: head.y - 1.2 * L, width: 3.6 * L, height: 2.6 * L))
            }
            frame = winBase
        }
        if let f = frame {
            if winFrame != f { w.setFrame(f.cg, display: false) }
            if !w.isVisible { w.orderFrontRegardless() }
        } else if w.isVisible {
            w.orderOut(nil)
        }
        winFrame = frame

        // Seat the gecko on the window once the tracker has seen it.
        if t < 9, !seated, let f = frame, let seen = simulation.surfaces.scene.window(id)?.frame,
           seen.origin.distance(to: f.origin) < 2, abs(seen.width - f.width) < 2 {
            simulation.seat(on: .window(id))
            seated = true
        }
        // Riding accuracy: the head keeps its offset to the window while it moves.
        if t > 1.5 && t < 5.5, simulation.surface == .window(id), let f = frame {
            let off = simulation.locomotion.position - f.origin
            if let r = rideOffset { rideErrors.append(off.distance(to: r)) } else { rideOffset = off }
        } else if t > 5.5 && t < 6 {
            rideOffset = nil
        }
        sinceOrderCheck += dt
        if sinceOrderCheck > 0.25 {
            sinceOrderCheck = 0
            checkOrder(testID: id)
        }
    }

    private func makeTestWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.backgroundColor = NSColor(white: 0.82, alpha: 1)
        w.hasShadow = true
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.ignoresCycle]
        testWindow = w
        windowTracker.includeOwnWindow = UInt32(w.windowNumber)
        return w
    }

    /// Is the overlay where the gecko's layer says, in the real window stack?
    private func checkOrder(testID: UInt32) {
        guard overlay.windowList.contains(where: \.isVisible) else { return }
        let layer = simulation.drawLayer
        orderChecks += 1
        if let problem = overlay.stackProblem(for: layer, scene: simulation.surfaces.scene, layerID: "gecko") {
            if orderFailures.count < 5 { orderFailures.append("\(layer): \(problem)") }
        } else {
            orderOK += 1
        }
    }
    private var surfaceFrames: [String: Int] = [:]
    private var hiddenFrames = 0

    func syntheticCursor(dt: Double, screens: [DesktopScreen]) -> CursorInput? {
        guard synthetic else { return nil }
        if let spider { return spiderCursor(dt: dt, spider: spider, screens: screens) }
        if let snake = pet as? SnakePet { return snakeCursor(dt: dt, snake: snake, screens: screens) }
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

    /// Snake: wander, then park in front of it long enough for a whole hunt
    /// (notice, stalk, strike, wrap, squeeze), then move off (release).
    private func snakeCursor(dt: Double, snake: SnakePet, screens: [DesktopScreen]) -> CursorInput? {
        guard let s = screens.first(where: { $0.frame.contains(snake.head) }) ?? screens.first else { return nil }
        synthTime += dt
        let t = synthTime, L = snake.length
        let cycle = t.truncatingRemainder(dividingBy: 26)
        let w = s.walkable
        var p: Vec2
        if cycle < 4 || cycle >= 20 {
            synthAnchor = nil
            p = w.center + Vec2(0.3 * w.width * sin(0.45 * t), 0.25 * w.height * sin(0.33 * t + 1))
        } else {
            if synthAnchor == nil {
                let fwd = (snake.body.points[0] - snake.body.points[4]).normalized()
                synthAnchor = w.insetBy(0.3 * L).clamp(snake.head + fwd * (1.2 * L))
            }
            p = synthAnchor!
        }
        if let last = synthLast, dt > 0 {
            synthStill = p.distance(to: last) > 0.25 ? 0 : synthStill + dt
            synthVelocity = GMath.damp(synthVelocity, (p - last) / dt, rate: 25, dt: dt)
            if synthStill > 0.1 { synthVelocity = .zero }
            if p.distance(to: last) > 3 * L { synthVelocity = .zero; synthStill = 1 }
        }
        synthLast = p
        return CursorInput(position: p, velocity: synthVelocity, stillTime: synthStill, onSameDisplay: true)
    }

    init(duration: Double, overlay: OverlayController, pet: Pet, windowTracker: WindowTracker) {
        self.duration = duration
        self.windowTracker = windowTracker
        self.overlay = overlay
        self.pet = pet
        self.simulation = (pet as? SimulatedPet)?.simulation
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            MainActor.assumeIsolated { self?.finish() }
        }
    }

    private var offScreenFrames = 0
    private var maxOffScreen = 0.0

    /// `--finished-web`: the spider starts with its web already built (to measure idle).
    private var finishedWeb = CommandLine.arguments.contains("--finished-web")

    // Spider smoothness: largest per-frame jumps.
    private var lastSpiderPose: SpiderPose?
    private var spiderJumps = (body: 0.0, heading: 0.0, foot: 0.0)

    func recordFrame(dt: Double, activity: PetActivity, label: String) {
        if let spider {
            let p = spider.currentPose
            if let q = lastSpiderPose {
                spiderJumps.body = max(spiderJumps.body, p.position.distance(to: q.position))
                spiderJumps.heading = max(spiderJumps.heading, abs(GMath.wrapAngle(p.heading.angle - q.heading.angle)))
                for (a, b) in zip(p.legs, q.legs) { spiderJumps.foot = max(spiderJumps.foot, a.foot.distance(to: b.foot)) }
            }
            if lastSpiderPose != nil || dts.count > 3 { lastSpiderPose = p }
        }
        if finishedWeb, let spider, dts.count == 2 {
            spider.finishWebInstantly()
            finishedWeb = false
            lastSpiderPose = nil
        }
        let now = (wall: Date().timeIntervalSince(start), cpu: Self.cpuSeconds())
        byState.record(label, now: now)
        if let spider {
            let segment = spiderClock > 0 ? "cursor loop" : (spider.webComplete ? "idle (web done)" : "walk + build")
            bySegment.record(segment, now: now)
        }
        dts.append(dt)
        if activity == .calm { calmFrames += 1 }
        if activity == .gentle { gentleFrames += 1 }
        stateFrames[label, default: 0] += 1
        guard let simulation else { return }
        if !simulation.isArriving,
           let push = simulation.world.pushInside(simulation.spine.points + simulation.gait.legs.map(\.foot), radius: 0) {
            offScreenFrames += 1
            maxOffScreen = max(maxOffScreen, push.length)
        }
        if case .window = simulation.surface { surfaceFrames["window", default: 0] += 1 } else { surfaceFrames["desktop", default: 0] += 1 }
        if !simulation.occluders.isEmpty { hiddenFrames += 1 }
        let head = simulation.locomotion.position
        if let last = lastHead {
            let d = head.distance(to: last)
            distance += d
            maxStep = max(maxStep, d)
            if d > 40, ProcessInfo.processInfo.environment["GECKO_DEBUG_JUMPS"] != nil {
                print(String(format: "jump %.0f pt at %.2f s in %@ on %@ (window time %.2f)", d, Date().timeIntervalSince(start),
                             label, "\(simulation.surface)", winTime.truncatingRemainder(dividingBy: 14)))
            }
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
        lines.append("pet: \(pet.displayName)")
        lines.append("states (frames): " + stateFrames.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        lines.append(String(format: "cpu: %.1f%% of one core  resident memory: %.1f MB", cpu / wall * 100, Self.residentMB()))
        let now = (wall: Date().timeIntervalSince(start), cpu: Self.cpuSeconds())
        byState.record(nil, now: now)
        bySegment.record(nil, now: now)
        lines += byState.lines(prefix: "  state")
        lines += bySegment.lines(prefix: "  segment")
        if let spider {
            lines.append(spider.selfTestReport)
            let L = spider.bodyLength
            lines.append(String(format: "spider largest per-frame moves: body %.2f L, heading %.2f rad, foot %.2f L", spiderJumps.body / L,
                                spiderJumps.heading, spiderJumps.foot / L))
        }
        lines.append("overlay windows: created \(overlay.created), resized \(overlay.resized) \(overlay.resizedByLayer), moved \(overlay.moved), placed in the stack \(overlay.placements) times")
        guard let simulation else { finishCommon(&lines); return }
        let entries = simulation.behaviour.entries
        lines.append("cursor: " + (synthetic ? "synthetic" : "real") + ", entries: "
                     + BehaviourState.cursorDriven.map { "\($0.rawValue) \(entries[$0] ?? 0)" }.sorted().joined(separator: ", "))
        if let w = windowReport?() { lines.append(w) }
        if syntheticWindowsOn {
            let e = rideErrors.sorted()
            lines.append(String(format: "synthetic windows: ride samples %d, offset error median %.1f pt, p95 %.1f pt, max %.1f pt; "
                                + "stack order checks %d/%d ok", e.count, e.isEmpty ? 0 : e[e.count / 2],
                                e.isEmpty ? 0 : e[min(e.count - 1, Int(Double(e.count) * 0.95))], e.last ?? 0, orderOK, orderChecks)
                         + (orderFailures.isEmpty ? "" : " (wrong at: \(orderFailures.joined(separator: ", ")))"))
            lines.append("window entries: " + BehaviourState.windowDriven.map { "\($0.rawValue) \(entries[$0] ?? 0)" }.sorted().joined(separator: ", ")
                         + ", fall \(entries[.fall] ?? 0)")
        }
        lines.append("surface (frames): " + surfaceFrames.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", ")
                     + ", partly behind windows: \(hiddenFrames)")
        lines.append(String(format: "head travelled: %.0f pt  largest single-frame move: %.1f pt", distance, maxStep))
        lines.append(String(format: "off screen (not walking in): %d frames, at most %.1f pt", offScreenFrames, maxOffScreen))
        finishCommon(&lines)
    }

    private func finishCommon(_ lines: inout [String]) {

        for w in overlay.windowList {
            lines.append("window #\(w.windowNumber): visible=\(w.isVisible) ignoresMouseEvents=\(w.ignoresMouseEvents) "
                         + "opaque=\(w.isOpaque) level=\(w.level.rawValue) bg-alpha=\(w.backgroundColor.alphaComponent) "
                         + "frame=\(NSStringFromRect(w.frame)) canBecomeKey=\(w.canBecomeKey)")
        }
        // `--snapshot DIR`: what each of our overlay windows shows, as PNGs
        // (our own windows can be read without Screen Recording permission).
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1], isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for w in overlay.windowList where w.isVisible {
                if let img = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming]) {
                    ImageExport.writePNG(img, to: dir.appendingPathComponent("overlay-\(w.windowNumber).png"))
                }
            }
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

    // `--synthetic-cursor` with the spider: 15 s after its web is finished
    // (or 90 s in), a 30 s loop: the pointer rests far away, glides in and
    // hovers next to the hub (threat), makes a slow pass through the web
    // (stretches, no tear), then flicks fast through it (tears) and glides off.
    // Apart from the flick it never moves faster than 3 body lengths/s.
    private var spiderClock = 0.0
    private var doneAt: Double?
    private func spiderCursor(dt: Double, spider: SpiderPet, screens: [DesktopScreen]) -> CursorInput? {
        let far = (screens.first?.walkable.center ?? .zero)
        synthTime += dt
        if spider.webComplete, doneAt == nil { doneAt = synthTime }
        var target = far
        var fast = false
        let L = spider.bodyLength
        if let web = spider.webBounds, spiderClock > 0 || synthTime > 90 || (doneAt.map { synthTime - $0 > 15 } ?? false) {
            spiderClock += dt
            let t = spiderClock.truncatingRemainder(dividingBy: 30)
            let hub = spider.hubPosition ?? web.center
            if t < 4 {
                target = far
            } else if t < 12 {
                target = hub + Vec2(0.8 * L, 0.3 * L) + Vec2(sin(3 * t), cos(2 * t)) * 2
            } else if t < 19 {
                let u = (t - 12) / 7
                target = Vec2(web.maxX - u * web.width, hub.y + 0.6 * L * sin(u * 6))
            } else if t < 19.15 {
                let u = (t - 19) / 0.15
                target = Vec2(web.minX - 20 + u * (web.width + 40), web.maxY - u * web.height)
                fast = true
            }
        }
        var p = synthLast ?? far
        let d = target - p
        let maxStep = fast ? Double.infinity : 3 * L * dt
        p = d.length <= maxStep ? target : p + d.normalized() * maxStep
        if let last = synthLast, dt > 0 {
            synthStill = p.distance(to: last) > 0.25 ? 0 : synthStill + dt
            synthVelocity = GMath.damp(synthVelocity, (p - last) / dt, rate: 25, dt: dt)
            if synthStill > 0.1 { synthVelocity = .zero }
        }
        synthLast = p
        return CursorInput(position: p, velocity: synthVelocity, stillTime: synthStill, onSameDisplay: true)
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

/// Frames, wall time and CPU time per label.
struct PhaseMeter {
    private var totals: [String: (frames: Int, wall: Double, cpu: Double)] = [:]
    private var label: String?
    private var start = (wall: 0.0, cpu: 0.0)
    private var frames = 0

    mutating func record(_ new: String?, now: (wall: Double, cpu: Double)) {
        if new == label, new != nil { frames += 1; return }
        if let old = label {
            var p = totals[old] ?? (0, 0, 0)
            p.frames += frames
            p.wall += now.wall - start.wall
            p.cpu += now.cpu - start.cpu
            totals[old] = p
        }
        label = new
        start = now
        frames = 1
    }

    func lines(prefix: String) -> [String] {
        totals.sorted { $0.value.wall > $1.value.wall }.filter { $0.value.wall > 0.5 }.map { label, p in
            String(format: "%@ %@: %.1f s, %.1f fps, cpu %.1f%%", prefix, label, p.wall, Double(p.frames) / p.wall, p.cpu / p.wall * 100)
        }
    }
}

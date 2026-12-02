import AppKit
import GeckoCore
import ScreenCaptureKit

/// Finds the average colour around the chameleon, a couple of times a second.
///
/// - With the Screen Recording permission: a tiny ScreenCaptureKit screenshot
///   of the area around it (our own windows left out, so it never sees
///   itself). Exact, over any content.
/// - Without it: the desktop picture under it when it is on the desktop, or
///   the average colour of the app's icon when it is on a window (Safari blue,
///   Spotify green). No permission needed.
@MainActor
final class ColourSampler {
    /// Latest colour around the pet (nil until the first sample).
    private(set) var colour: RGBA?
    /// Where the latest colour came from (self-test, log).
    private(set) var source = "none"
    private(set) var samples = 0
    private(set) var failures = 0

    var hasScreenAccess: Bool { screenAccess }
    private var screenAccess = CGPreflightScreenCaptureAccess()
    private var sinceSample = 10.0
    private var sincePermissionCheck = 0.0
    private var inFlight = false
    private var content: SCShareableContent?
    private var contentAge = 100.0
    private var wallpapers: [URL: CGImage] = [:]
    private var iconColours: [pid_t: RGBA] = [:]
    private let interval = 0.4

    /// Asks macOS for Screen Recording once (the system prompt); afterwards
    /// it opens the Privacy settings instead.
    static func requestAccess(force: Bool = false) {
        let key = "askedScreenRecording"
        if CGPreflightScreenCaptureAccess() { return }
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            _ = CGRequestScreenCaptureAccess()
        } else if force,
                  let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Call every frame. `centre` and `radius` describe the area to sample
    /// (world space); `surface` is what the pet stands on.
    func update(dt: Double, centre: Vec2, radius: Double, surface: Surface, screens: [DesktopScreen]) {
        sinceSample += dt
        contentAge += dt
        sincePermissionCheck += dt
        if sincePermissionCheck > 3 {
            sincePermissionCheck = 0
            // Granted in System Settings while running (macOS may want a relaunch first).
            let now = CGPreflightScreenCaptureAccess()
            if now != screenAccess { screenAccess = now; content = nil }
        }
        guard sinceSample >= interval, !inFlight,
              let screen = DesktopGeometry.screen(containing: centre, in: screens) else { return }
        sinceSample = 0
        if screenAccess {
            captureScreen(around: centre, radius: radius, on: screen)
        } else {
            fallback(around: centre, radius: radius, surface: surface, on: screen)
        }
    }

    // MARK: ScreenCaptureKit

    private func captureScreen(around centre: Vec2, radius: Double, on screen: DesktopScreen) {
        inFlight = true
        let needContent = content == nil || contentAge > 5
        // Display-local points, top-left origin, clipped to the display.
        let f = screen.frame
        let r = Rect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius).intersection(f)
        guard let r else { inFlight = false; return }
        let source = CGRect(x: r.minX - f.minX, y: f.maxY - r.maxY, width: r.width, height: r.height)
        let displayID = screen.id
        Task { @MainActor in
            defer { self.inFlight = false }
            do {
                if needContent || self.content == nil {
                    self.content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    self.contentAge = 0
                }
                guard let content = self.content,
                      let display = content.displays.first(where: { $0.displayID == displayID }) else { return }
                let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
                let config = SCStreamConfiguration()
                config.sourceRect = source
                config.width = 12
                config.height = 12
                config.showsCursor = false
                config.capturesAudio = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                if let c = Self.average(image) {
                    self.colour = c
                    self.source = "screen"
                    self.samples += 1
                }
            } catch {
                self.failures += 1
                self.content = nil
                // Lost the permission (or never really had it): use the fallback.
                if self.failures % 5 == 0 { self.screenAccess = CGPreflightScreenCaptureAccess() }
            }
        }
    }

    // MARK: Without permission

    private func fallback(around centre: Vec2, radius: Double, surface: Surface, on screen: DesktopScreen) {
        switch surface {
        case .window(let id):
            if let pid = Self.owner(of: id), let c = iconColour(pid) {
                colour = c; source = "app icon"; samples += 1
            }
        case .desktop:
            if let c = wallpaperColour(around: centre, radius: radius, on: screen) {
                colour = c; source = "wallpaper"; samples += 1
            }
        }
    }

    private static func owner(of window: UInt32) -> pid_t? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window)) as? [[String: Any]],
              let pid = list.first?[kCGWindowOwnerPID as String] as? Int else { return nil }
        return pid_t(pid)
    }

    private func iconColour(_ pid: pid_t) -> RGBA? {
        if let c = iconColours[pid] { return c }
        guard let icon = NSRunningApplication(processIdentifier: pid)?.icon,
              let cg = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // Only the clearly coloured, opaque parts: an icon's white or black frame isn't its colour.
        let c = Self.average(cg, skipNeutral: true) ?? Self.average(cg)
        iconColours[pid] = c
        return c
    }

    private func wallpaperColour(around centre: Vec2, radius: Double, on screen: DesktopScreen) -> RGBA? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen.screen) else { return nil }
        if wallpapers[url] == nil {
            let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320,
                        kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return nil }
            wallpapers[url] = img
        }
        guard let img = wallpapers[url] else { return nil }
        // "Fill screen": scaled to cover the display, centred.
        let f = screen.frame
        let iw = Double(img.width), ih = Double(img.height)
        let s = max(f.width / iw, f.height / ih)
        let ox = (f.width - iw * s) / 2, oy = (f.height - ih * s) / 2
        let px = (centre.x - f.minX - ox) / s
        let py = (f.maxY - centre.y - oy) / s  // image rows from the top
        let pr = max(2, radius / s)
        let rect = CGRect(x: px - pr, y: py - pr, width: 2 * pr, height: 2 * pr)
            .intersection(CGRect(x: 0, y: 0, width: iw, height: ih))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1, let crop = img.cropping(to: rect) else { return nil }
        return Self.average(crop)
    }

    // MARK: Pixels

    /// Average sRGB colour of an image (drawn down to 8×8).
    static func average(_ image: CGImage, skipNeutral: Bool = false) -> RGBA? {
        let n = 8
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        var r = 0.0, g = 0.0, b = 0.0, w = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            guard a > 0.5 else { continue }
            let cr = Double(px[i]) / 255 / a, cg = Double(px[i + 1]) / 255 / a, cb = Double(px[i + 2]) / 255 / a
            if skipNeutral {
                let hi = max(cr, cg, cb), lo = min(cr, cg, cb)
                if hi - lo < 0.15 { continue }
            }
            r += cr; g += cg; b += cb; w += 1
        }
        guard w > 0 else { return nil }
        return RGBA(min(1, r / w), min(1, g / w), min(1, b / w))
    }
}

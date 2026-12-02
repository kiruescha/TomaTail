import Foundation

/// A colour in OKLab: perceptual lightness `L` (0 black … 1 white) and two
/// opponent axes. Mixing and distances here look natural, unlike in RGB.
public struct OKLab: Equatable, Sendable {
    public var L, a, b: Double
    public init(_ L: Double, _ a: Double, _ b: Double) { self.L = L; self.a = a; self.b = b }

    public init(_ c: RGBA) {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = lin(c.r), g = lin(c.g), bl = lin(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)
        L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    }

    /// Back to sRGB, clipped into the displayable range.
    public var rgba: RGBA {
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let bl = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        func enc(_ v: Double) -> Double {
            let v = GMath.clamp(v, 0, 1)
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        return RGBA(enc(r), enc(g), enc(bl))
    }

    /// Linear sRGB of this colour (may be outside 0…1).
    private var linear: (Double, Double, Double) {
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    public var isDisplayable: Bool {
        let (r, g, b) = linear
        let e = 1e-4
        return r >= -e && r <= 1 + e && g >= -e && g <= 1 + e && b >= -e && b <= 1 + e
    }

    /// The same lightness and hue with chroma reduced until sRGB can show it,
    /// so clipping never changes how far it is from another colour.
    public var displayable: OKLab {
        if isDisplayable { return self }
        var lo = 0.0, hi = 1.0
        for _ in 0..<18 {
            let mid = (lo + hi) / 2
            if scaledChroma(mid).isDisplayable { lo = mid } else { hi = mid }
        }
        return scaledChroma(lo)
    }

    public var chroma: Double { (a * a + b * b).squareRoot() }
    public func distance(to o: OKLab) -> Double {
        let dL = L - o.L, da = a - o.a, db = b - o.b
        return (dL * dL + da * da + db * db).squareRoot()
    }
    public static func mix(_ x: OKLab, _ y: OKLab, _ t: Double) -> OKLab {
        OKLab(GMath.lerp(x.L, y.L, t), GMath.lerp(x.a, y.a, t), GMath.lerp(x.b, y.b, t))
    }
    public func scaledChroma(_ k: Double) -> OKLab { OKLab(L, a * k, b * k) }

    /// Mixes lightness, chroma and hue separately (OKLCh), so two vivid
    /// colours mix into a vivid one instead of a muddy grey-brown.
    public static func mixPolar(_ x: OKLab, _ y: OKLab, _ t: Double) -> OKLab {
        let cx = x.chroma, cy = y.chroma
        // A nearly grey side has no meaningful hue: keep the other one's.
        let hx = cx > 0.02 ? atan2(x.b, x.a) : atan2(y.b, y.a)
        let hy = cy > 0.02 ? atan2(y.b, y.a) : hx
        // Hue moves a bit ahead of lightness, so it reads as "a yellow
        // chameleon", and it never gets duller than the duller of the two.
        let h = hx + GMath.wrapAngle(hy - hx) * min(1, t * 1.3)
        let c = max(GMath.lerp(cx, cy, t), min(cx, cy))
        return OKLab(GMath.lerp(x.L, y.L, t), c * cos(h), c * sin(h))
    }
}

/// The chameleon's four flat tones, in the gecko's recipe: body, a darker
/// (or lighter) tone for markings, a light tone for pads and toe tips, and a
/// ring around the eye turrets. The amber eyes never change.
public struct ChameleonPalette: Equatable, Sendable {
    public var body, markings, light, ring: RGBA
    public init(body: RGBA, markings: RGBA, light: RGBA, ring: RGBA) {
        self.body = body; self.markings = markings; self.light = light; self.ring = ring
    }

    /// The chameleon's own colours, on nothing in particular.
    public static let base = ChameleonColour.palette(background: nil)

    public static func mix(_ x: ChameleonPalette, _ y: ChameleonPalette, _ t: Double) -> ChameleonPalette {
        func m(_ p: RGBA, _ q: RGBA) -> RGBA { OKLab.mix(OKLab(p), OKLab(q), t).rgba }
        return .init(body: m(x.body, y.body), markings: m(x.markings, y.markings), light: m(x.light, y.light), ring: m(x.ring, y.ring))
    }
}

/// How the chameleon adapts: it **blends, but never disappears**. The body
/// moves only part of the way toward the background, and whatever the
/// background, it keeps a minimum perceptual distance from it.
public enum ChameleonColour {
    public struct Tuning: Sendable {
        /// Its own leafy green.
        public var base = RGBA(0.50, 0.78, 0.30)
        /// How far the body moves toward the background (0 … 1).
        public var blend = 0.55
        /// Blend while it stares at the pointer and tries to hide (still clamped).
        public var hidingBlend = 0.7
        /// Minimum OKLab distance between body and background (about ΔE 15).
        public var minContrast = 0.15
        /// It keeps a little of its own hue, even on grey.
        public var minChroma = 0.035
        public init() {}
    }

    public static var tuning = Tuning()

    /// - Parameters:
    ///   - background: the colour around it (nil: unknown, its own colours).
    ///   - blend: 0 … 1, how far toward the background.
    ///   - stress: 0 … 1, startled: darker, high contrast (real stress colouring).
    ///   - pale: 0 … 1, asleep: paler (real chameleons fade at night).
    public static func palette(background: RGBA?, blend: Double = tuning.blend, stress: Double = 0, pale: Double = 0) -> ChameleonPalette {
        let t = tuning
        let base = OKLab(t.base)
        var body = base
        let bg = background.map(OKLab.init)
        if let bg { body = OKLab.mixPolar(base, bg, blend) }
        // Keep a hint of green: a fully grey chameleon looks like a hole.
        if body.chroma < t.minChroma {
            let dir = base.chroma > 0 ? (base.a / base.chroma, base.b / base.chroma) : (0, 0)
            let need = t.minChroma - body.chroma
            body.a += dir.0 * need; body.b += dir.1 * need
        }
        if pale > 0 {
            body.L = GMath.lerp(body.L, min(0.93, body.L + 0.1), pale)
            body = body.scaledChroma(1 - 0.35 * pale)
        }
        if stress > 0 {
            body.L -= 0.22 * stress
            body = body.scaledChroma(1 + 0.6 * stress)
        }
        body.L = GMath.clamp(body.L, 0.2, 0.95)
        body = body.displayable
        if let bg {
            let before = body.L
            body = separated(body, from: bg, by: t.minContrast)
            // Pushed darker or lighter for contrast: keep the colour rich, not
            // muddy (and check the contrast again afterwards).
            if abs(body.L - before) > 0.02 {
                let richer = body.scaledChroma(1.15).displayable
                if richer.distance(to: bg) >= t.minContrast { body = richer }
            }
        }

        // Markings keep their contrast: darker on light backgrounds, lighter on dark ones.
        let bgL = bg?.L ?? 1
        body = body.displayable
        if let bg, body.distance(to: bg) < t.minContrast { body = separated(body, from: bg, by: t.minContrast).displayable }
        var markings = body
        if bgL > 0.45 || body.L > 0.75 {
            markings.L -= 0.12 + 0.16 * stress
        } else {
            markings.L += 0.11 + 0.06 * stress
        }
        markings = markings.scaledChroma(1.1)
        var light = body
        light.L = min(0.97, body.L + 0.09)
        light = light.scaledChroma(0.85)
        var ring = body
        ring.L = max(0.12, body.L - 0.2 - 0.08 * stress)
        return ChameleonPalette(body: body.rgba, markings: markings.rgba, light: light.rgba, ring: ring.rgba)
    }

    /// Pushes `c` away from `bg` in lightness until they are at least `minimum` apart.
    static func separated(_ c: OKLab, from bg: OKLab, by minimum: Double) -> OKLab {
        guard c.distance(to: bg) < minimum else { return c }
        let da = c.a - bg.a, db = c.b - bg.b
        let dL = (max(0, minimum * minimum - da * da - db * db)).squareRoot()
        // Go darker on light backgrounds, lighter on dark ones (whichever has room).
        let darker = bg.L - dL, lighter = bg.L + dL
        var out = c
        if bg.L > 0.5 { out.L = darker >= 0.2 ? darker : lighter } else { out.L = lighter <= 0.95 ? lighter : darker }
        return out
    }
}

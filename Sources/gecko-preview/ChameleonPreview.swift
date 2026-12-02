import CoreGraphics
import Foundation
import GeckoCore
import GeckoRender

// gecko-preview [output-dir] --chameleon
//   chameleon/closeup.png   – one big frame at rest, its own colours
//   chameleon/colours.png   – adapted to white, dark, blue, orange, green and
//                             wallpaper-like backgrounds (blends, stays visible)
//   chameleon/moments.png   – walking (rocking, tail unrolled), the colour wave,
//                             the tongue, startle colours, asleep (pale), eyes apart, a fly

private struct Moved: GeckoCanvas {
    let base: GeckoCanvas
    let by: Vec2
    func fill(_ path: GPath, color: RGBA) { base.fill(path.translated(by: by), color: color) }
    func stroke(_ path: GPath, color: RGBA, width: Double) { base.stroke(path.translated(by: by), color: color, width: width) }
    func group(opacity: Double, _ content: () -> Void) { base.group(opacity: opacity, content) }
    func clip(_ path: GPath, _ content: () -> Void) { base.clip(path.translated(by: by), content) }
    func fillBlurred(_ path: GPath, color: RGBA, radius: Double) {
        base.fillBlurred(path.translated(by: by), color: color, radius: radius)
    }
    func shadowed(offset: Vec2, blur: Double, color: RGBA, _ content: () -> Void) {
        base.shadowed(offset: offset, blur: blur, color: color, content)
    }
    func fill(_ path: GPath, center: Vec2, radius: Double, inner: RGBA, outer: RGBA) {
        base.fill(path.translated(by: by), center: center + by, radius: radius, inner: inner, outer: outer)
    }
}

private struct Tile {
    var title: String
    var background: RGBA
    var layer: PetLayer
    var centre: Vec2
}

private func makeChameleon(seed: UInt64 = 7) -> ChameleonPet {
    let world = World(areas: [Rect(x: 0, y: 0, width: 1200, height: 800)])
    let sim = GeckoSimulation(settings: .init(length: 110), world: world, start: Vec2(600, 400), heading: 0.5, seed: seed)
    return ChameleonPet(simulation: sim, seed: seed)
}

private func run(_ pet: ChameleonPet, seconds: Double, background: RGBA?, until: ((ChameleonPet) -> Bool)? = nil) {
    var t = 0.0
    while t < seconds {
        pet.update(dt: 1.0 / 60, context: PetContext(background: background))
        t += 1.0 / 60
        if let until, until(pet) { return }
    }
}

private func tile(_ title: String, _ bg: RGBA, _ pet: ChameleonPet) -> Tile {
    let l = pet.layers[0]
    return Tile(title: title, background: bg, layer: l, centre: l.bounds.center)
}

private func writeSheet(_ tiles: [Tile], columns: Int, size: Double, scale: Double, to url: URL) {
    let rows = (tiles.count + columns - 1) / columns
    let area = Rect(x: 0, y: 0, width: Double(columns) * size, height: Double(rows) * size)
    let img = ImageExport.render(area: area, scale: scale, background: RGBA(1, 1, 1)) { canvas in
        for (i, t) in tiles.enumerated() {
            let col = Double(i % columns), row = Double(rows - 1 - i / columns)
            let origin = Vec2(col * size, row * size)
            var bg = GPath()
            bg.move(origin + Vec2(2, 2)); bg.line(origin + Vec2(size - 2, 2))
            bg.line(origin + Vec2(size - 2, size - 2)); bg.line(origin + Vec2(2, size - 2)); bg.close()
            canvas.fill(bg, color: t.background)
            t.layer.paint(Moved(base: canvas, by: origin + Vec2(size / 2, size / 2) - t.centre))
        }
    }
    if let img { ImageExport.writePNG(img, to: url) }
    print("wrote \(url.path): " + tiles.map(\.title).joined(separator: " | "))
}

/// A sheet laid out like Kirill's reference: one row per colour, one column per pose.
private func renderStyleSheet(to url: URL) {
    let cream = RGBA(0.99, 0.97, 0.95)
    let colours: [(String, RGBA?)] = [("green", nil), ("yellow", RGBA(0.93, 0.76, 0.36)),
                                      ("blue", RGBA(0.36, 0.66, 0.78)), ("orange", RGBA(0.96, 0.55, 0.36))]
    var tiles: [Tile] = []
    for (row, (_, bg)) in colours.enumerated() {
        func pet(_ seed: UInt64) -> ChameleonPet {
            let p = makeChameleon(seed: seed)
            if let bg { p.adapt(to: bg, instantly: true) }
            return p
        }
        let seed = UInt64(20 + row)
        // Walking (tail out).
        let walker = pet(seed); walker.simulation.force(.walk)
        run(walker, seconds: 1.4, background: bg)
        tiles.append(tile("walk", cream, walker))
        // Resting, tail rolled up.
        let rest = pet(seed); rest.simulation.force(.idle)
        run(rest, seconds: 12, background: bg, until: { $0.look.tailCurl > 0.97 && $0.simulation.locomotion.speed < 1 })
        tiles.append(tile("rest", cream, rest))
        // Tongue.
        let tongue = pet(seed); tongue.simulation.force(.idle)
        run(tongue, seconds: 12, background: bg, until: { $0.look.tailCurl > 0.9 && $0.simulation.locomotion.speed < 1 })
        tongue.shootTongue(at: tongue.head + Vec2.fromAngle(tongue.simulation.locomotion.heading) * 75)
        run(tongue, seconds: 0.15, background: bg)
        tiles.append(tile("tongue", cream, tongue))
        // Asleep.
        let sleeper = pet(seed); sleeper.simulation.force(.sleep)
        run(sleeper, seconds: 6, background: bg)
        tiles.append(tile("sleep", cream, sleeper))
    }
    writeSheet(tiles, columns: 4, size: 190, scale: 3, to: url)
}

func renderChameleonPreviews(to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let neutral = RGBA(0.93, 0.93, 0.91)

    // Close-up at rest.
    let rest = makeChameleon()
    rest.simulation.force(.idle)
    run(rest, seconds: 1.0, background: nil)
    rest.isPaused = true  // hold still while the tail rolls up
    rest.isPaused = false
    run(rest, seconds: 12, background: nil, until: { $0.look.tailCurl > 0.97 && $0.simulation.locomotion.speed < 1 })
    renderStyleSheet(to: dir.appendingPathComponent("style.png"))
    writeSheet([tile("rest", neutral, rest)], columns: 1, size: 170, scale: 5, to: dir.appendingPathComponent("closeup.png"))

    // Adapted colours.
    let backgrounds: [(String, RGBA)] = [
        ("own colours", neutral), ("white window", RGBA(1, 1, 1)), ("dark mode", RGBA(0.15, 0.16, 0.18)),
        ("blue", RGBA(0.20, 0.45, 0.85)), ("orange", RGBA(0.95, 0.58, 0.28)), ("leaf green", RGBA(0.50, 0.70, 0.38)),
        ("pink wallpaper", RGBA(0.86, 0.62, 0.74)), ("deep purple", RGBA(0.26, 0.17, 0.40)), ("light grey", RGBA(0.80, 0.80, 0.80)),
    ]
    var tiles: [Tile] = []
    for (i, (name, bg)) in backgrounds.enumerated() {
        let pet = makeChameleon(seed: UInt64(11 + i))
        pet.simulation.force(.idle)
        if i > 0 { pet.adapt(to: bg, instantly: true) }
        run(pet, seconds: 1.5, background: i > 0 ? bg : nil)
        tiles.append(tile(name, bg, pet))
    }
    writeSheet(tiles, columns: 3, size: 240, scale: 2, to: dir.appendingPathComponent("colours.png"))

    // Moments.
    var moments: [Tile] = []
    let walker = makeChameleon(seed: 3)
    walker.simulation.force(.walk)
    run(walker, seconds: 1.6, background: nil)
    moments.append(tile("walking", neutral, walker))

    let wave = makeChameleon(seed: 4)
    wave.simulation.force(.idle)
    let white = RGBA(1, 1, 1), blue = RGBA(0.20, 0.45, 0.85)
    wave.adapt(to: white, instantly: true)
    run(wave, seconds: 1.0, background: white)
    wave.adapt(to: blue)
    run(wave, seconds: 0.9, background: blue)
    moments.append(tile("colour wave", blue, wave))

    let tongue = makeChameleon(seed: 5)
    tongue.simulation.force(.idle)
    run(tongue, seconds: 1.0, background: nil)
    tongue.shootTongue(at: tongue.head + Vec2.fromAngle(tongue.simulation.locomotion.heading) * 170)
    run(tongue, seconds: 0.15, background: nil)
    moments.append(tile("tongue", neutral, tongue))

    let startle = makeChameleon(seed: 6)
    startle.adapt(to: white, instantly: true)
    run(startle, seconds: 0.5, background: white)
    startle.simulation.force(.startle)
    run(startle, seconds: 0.3, background: white)
    moments.append(tile("startled", white, startle))

    let sleeper = makeChameleon(seed: 8)
    sleeper.simulation.force(.sleep)
    run(sleeper, seconds: 8, background: nil)
    moments.append(tile("asleep (pale)", RGBA(0.15, 0.16, 0.18), sleeper))

    let looker = makeChameleon(seed: 9)
    looker.simulation.force(.idle)
    run(looker, seconds: 3.3, background: nil)
    moments.append(tile("eyes apart", neutral, looker))
    let hunter = makeChameleon(seed: 12)
    run(hunter, seconds: 120, background: nil, until: { $0.look.fly != nil && $0.look.tongueOut > 0.6 })
    moments.append(tile("fly caught", neutral, hunter))
    writeSheet(moments, columns: 3, size: 300, scale: 2, to: dir.appendingPathComponent("moments.png"))
}

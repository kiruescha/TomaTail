import AppKit
import SwiftUI
import GeckoCore
import GeckoRender

/// The pets' room inside the notch: every pet that is at home lives here as
/// a small copy of itself, running on the same simulation as on the desktop
/// (it wanders, looks around, sleeps, blinks), only in a box the size of the
/// room. It is stepped and drawn only while the notch is open.
@MainActor
final class PetRoom: ObservableObject {
    enum Mood: Equatable {
        /// Their own life: wandering, resting, looking about.
        case awake
        /// Focus: everyone is home, getting on with their own things
        /// quietly (the lamp is low, they move slower, naps come easier).
        case quiet
    }

    struct Resident: Identifiable {
        let kind: PetKind
        let pet: Pet
        var id: PetKind { kind }
        var name: String { PetRoom.name(of: kind) }
    }

    nonisolated static func name(of kind: PetKind) -> String {
        switch kind {
        case .gecko: "Геккон"
        case .chameleon: "Хамелеон"
        case .spider: "Паук"
        }
    }

    /// Room size in points.
    let size: CGSize
    private(set) var residents: [Resident] = []
    /// The pet out on the desktop (not drawn in the room).
    @Published var outside: PetKind?
    @Published var mood: Mood = .awake { didSet { if mood != oldValue { settleMood() } } }
    /// Pets asleep right now (a "z" floats over them).
    @Published private(set) var sleeping: Set<PetKind> = []
    /// The latest drawing of the room, and where each pet's head is (SwiftUI
    /// coordinates, y down) for the sleeping "z".
    @Published private(set) var image: CGImage?
    @Published private(set) var heads: [PetKind: CGPoint] = [:]

    /// The room's own colour, which the chameleon takes on (a little).
    static let floor = RGBA(0.16, 0.12, 0.08)

    /// Pet size in the room (body length, points).
    static let petLength = 60.0

    init(size: CGSize, kinds: [PetKind] = PetKind.available, seed: UInt64 = 1) {
        self.size = size
        let area = Rect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        let world = World(areas: [area.insetBy(4)])
        for (i, kind) in kinds.enumerated() {
            let start = Vec2(area.width * (0.3 + 0.4 * Double(i % 2)), area.height * (0.45 + 0.1 * Double(i % 3)))
            let sim = GeckoSimulation(settings: .init(length: Self.petLength, speedMultiplier: 0.7), world: world,
                                      start: start, heading: i % 2 == 0 ? 0.4 : 2.6, seed: seed &+ UInt64(i * 97))
            let pet: Pet = kind == .chameleon ? ChameleonPet(simulation: sim, seed: seed &+ UInt64(i * 31)) : GeckoPet(simulation: sim)
            pet.followsCursor = false
            residents.append(Resident(kind: kind, pet: pet))
        }
    }

    var inside: [Resident] { residents.filter { $0.kind != outside } }

    /// Advances everyone at home by `dt` and redraws the room.
    func step(dt: Double) {
        let area = Rect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        for r in inside {
            r.pet.update(dt: dt, context: PetContext(displays: [area.insetBy(4)], background: Self.floor))
        }
        render()
    }

    /// Runs the room for a while without drawing (so a still looks settled).
    func settle(seconds: Double) {
        var t = 0.0
        while t < seconds {
            for r in inside {
                r.pet.update(dt: 1.0 / 30, context: PetContext(displays: [Rect(x: 4, y: 4, width: Double(size.width) - 8, height: Double(size.height) - 8)],
                                                               background: Self.floor))
            }
            t += 1.0 / 30
        }
        render()
    }

    private func settleMood() {
        for r in residents {
            r.pet.configure(length: Self.petLength, speedMultiplier: mood == .quiet ? 0.45 : 0.7)
        }
    }

    /// Puts a pet to sleep now (previews, and the odd nap during focus).
    func nap(_ kind: PetKind) {
        (residents.first { $0.kind == kind }?.pet as? SimulatedPet)?.simulation.force(.sleep)
    }

    private func render() {
        let scale = 2.0
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setShouldAntialias(true)
        var heads: [PetKind: CGPoint] = [:]
        var sleeping: Set<PetKind> = []
        // Lower pets first, so the one nearer the bottom is in front.
        for r in inside.sorted(by: { $0.pet.focus.y > $1.pet.focus.y }) {
            for layer in r.pet.layers.reversed() { layer.paint(CGCanvas(context: ctx)) }
            let head = (r.pet as? SimulatedPet)?.head ?? r.pet.focus
            heads[r.kind] = CGPoint(x: head.x, y: Double(size.height) - head.y)
            if (r.pet as? SimulatedPet)?.simulation.state == .sleep { sleeping.insert(r.kind) }
        }
        image = ctx.makeImage()
        self.heads = heads
        if sleeping != self.sleeping { self.sleeping = sleeping }
    }
}

/// The room as shown in the open notch: a softly lit alcove with the pets in
/// it, a "z" over the sleepers, and a chip for each pet (tap one to send it
/// out; the one outside shows where it is).
struct PetRoomView: View {
    @ObservedObject var room: PetRoom
    var tint: Color
    var onChoose: (PetKind) -> Void = { _ in }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.035)],
                                     startPoint: .top, endPoint: .bottom))
            // A warm lamp in the room; dimmer while they sleep.
            RadialGradient(colors: [tint.opacity(room.mood == .quiet ? 0.09 : 0.16), .clear],
                           center: UnitPoint(x: 0.5, y: 0.2), startRadius: 4, endRadius: 150)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            // The way out: a little opening in the ceiling, up to the notch.
            Capsule()
                .fill(Color.black)
                .frame(width: 34, height: 7)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
                .shadow(color: tint.opacity(0.25), radius: 4, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, -2)
            if let image = room.image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .frame(width: room.size.width, height: room.size.height)
            }
            ForEach(room.inside) { r in
                if room.sleeping.contains(r.kind), let p = room.heads[r.kind] {
                    SleepZ().position(x: p.x + 14, y: p.y - 14)
                }
            }
            HStack(spacing: 6) {
                ForEach(room.residents) { r in
                    ResidentChip(name: r.name, isOutside: r.kind == room.outside, tint: tint)
                        .onTapGesture { onChoose(r.kind) }
                }
            }
            .padding(8)
            if room.inside.isEmpty {
                Text("Все гуляют")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: room.size.width, height: room.size.height)
        // Soft shade along the walls, so the room has some depth.
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .center), lineWidth: 6)
            .blur(radius: 4))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct ResidentChip: View {
    let name: String
    let isOutside: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            if isOutside {
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(isOutside ? "\(name) гуляет" : name)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(isOutside ? 0.9 : 0.6))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(isOutside ? tint.opacity(0.45) : Color.white.opacity(0.08), lineWidth: 1))
    }
}

/// Three small z's drifting up from a sleeping pet.
struct SleepZ: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let u = (t / 2.4 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Text("z")
                        .font(.system(size: 7 + 3 * u, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55 * sin(.pi * u)))
                        .offset(x: 6 * u + 2 * sin(6 * u), y: -16 * u)
                }
            }
        }
    }
}

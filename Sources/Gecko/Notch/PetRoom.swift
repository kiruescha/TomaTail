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
        /// Its own life: wandering, resting, looking about.
        case awake
        /// Focus: home, getting on with its own things quietly (the lamp is
        /// low, it moves slower, naps come easier).
        case quiet
    }

    nonisolated static func name(of kind: PetKind) -> String {
        PetText.name(kind)
    }

    /// Room size in points.
    let size: CGSize
    /// The pet you chose: the only one shown, as it looks on the desktop.
    @Published private(set) var active: PetKind
    /// True while it is out on the desktop (the room is empty then).
    @Published var isOut = false
    /// On its way in or out (the room says so).
    @Published var trip: HomeTrip = .none
    @Published var mood: Mood = .awake { didSet { if mood != oldValue { applySpeed() } } }
    /// The latest drawing of the room, and where the pet's head is (SwiftUI
    /// coordinates, y down) for the sleeping "z".
    @Published private(set) var image: CGImage?
    @Published private(set) var head: CGPoint?
    @Published private(set) var isSleeping = false

    /// The pet is simulated at its real size (the same body, legs and
    /// markings as on the desktop) and drawn scaled down to this length.
    static let shownLength = 64.0
    private let realLength: Double
    private var pet: Pet
    private let seed: UInt64

    init(size: CGSize, active: PetKind = .gecko, realLength: Double = 110, seed: UInt64 = 1) {
        self.size = size
        self.active = active
        self.realLength = realLength
        self.seed = seed
        pet = Self.makePet(active, size: size, realLength: realLength, seed: seed)
    }

    var name: String { Self.name(of: active) }
    private var scale: Double { Self.shownLength / realLength }

    /// The room in the pet's own (real-size) coordinates.
    private static func world(_ size: CGSize, realLength: Double) -> Rect {
        let k = shownLength / realLength
        return Rect(x: 0, y: 0, width: Double(size.width) / k, height: Double(size.height) / k)
    }

    private static func makePet(_ kind: PetKind, size: CGSize, realLength: Double, seed: UInt64) -> Pet {
        let area = world(size, realLength: realLength)
        let sim = GeckoSimulation(settings: .init(length: realLength, speedMultiplier: 0.7),
                                  world: World(areas: [area.insetBy(6)]), start: area.center, heading: 0.5, seed: seed)
        let pet: Pet
        switch kind {
        case .chameleon: pet = ChameleonPet(simulation: sim, seed: seed)
        case .corgi:
            // Leo's den: a water bowl in the corner, his rope toy on the floor.
            let corgi = CorgiPet(simulation: sim, seed: seed)
            let L = corgi.simulation.settings.length
            corgi.furnishDen(bowl: Vec2(area.maxX - 0.62 * L, area.minY + 0.5 * L),
                             toy: Vec2(area.minX + 0.9 * L, area.minY + 0.75 * L), water: Water.level())
            pet = corgi
        default: pet = GeckoPet(simulation: sim)
        }
        pet.followsCursor = false
        return pet
    }

    /// The user switched pets: the room now holds the new one.
    func setActive(_ kind: PetKind) {
        guard kind != active else { return }
        active = kind
        pet = Self.makePet(kind, size: size, realLength: realLength, seed: seed)
        applySpeed()
        render()
    }

    /// Plays the pet's own little sounds (Leo snoring in his den): the
    /// "Pet sounds" setting.
    var soundsOn = true
    private var heardSnores = 0

    /// The pet just came home from the desktop: Leo is thirsty after his
    /// time out and goes for the water bowl the next time the room is open.
    func cameHome() {
        (pet as? CorgiPet)?.thirsty = true
    }

    /// Advances the pet (when it is home) by `dt` and redraws the room.
    func step(dt: Double) {
        if !isOut { update(dt) }
        if let corgi = pet as? CorgiPet {
            if corgi.snores != heardSnores {
                heardSnores = corgi.snores
                if soundsOn, dt > 0 { PetSounds.snore() }
            }
            if let w = corgi.den?.water { Water.save(w) }
        }
        render()
    }

    /// Runs the room for a while without drawing (so a still looks settled).
    func settle(seconds: Double) {
        var t = 0.0
        while t < seconds { update(1.0 / 30); t += 1.0 / 30 }
        render()
    }

    /// Puts the pet to sleep now (previews, and the odd nap during focus).
    func nap() {
        if let corgi = pet as? CorgiPet { corgi.sleepNow() } else { (pet as? SimulatedPet)?.simulation.force(.sleep) }
    }

    /// The pet in the room (previews).
    var resident: Pet { pet }

    /// Leo's water bowl: how full it is, kept across launches. It slowly
    /// fills up again (someone tops it up: full after about two hours).
    enum Water {
        private static let levelKey = "corgiWater", timeKey = "corgiWaterTime"
        static let refillPerHour = 0.5
        static func level(now: Date = Date()) -> Double {
            let d = UserDefaults.standard
            guard d.object(forKey: levelKey) != nil else { return 1 }
            let hours = max(0, now.timeIntervalSince(Date(timeIntervalSince1970: d.double(forKey: timeKey))) / 3600)
            return min(1, d.double(forKey: levelKey) + hours * refillPerHour)
        }
        private static var saved = -1.0
        static func save(_ w: Double) {
            guard abs(w - saved) > 0.01 else { return }
            saved = w
            UserDefaults.standard.set(w, forKey: levelKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: timeKey)
        }
    }

    /// The colour of the room around the pet: dark, warmed by the lamp in
    /// the phase's colour. The chameleon blends with it exactly as it does
    /// with whatever is under it on the desktop (same colour wave, same
    /// contrast rule), so it turns warm in focus and green on a break.
    var lamp = RGBA(1.0, 0.62, 0.04)

    var roomColour: RGBA {
        let base = RGBA(0.09, 0.08, 0.07), k = mood == .quiet ? 0.12 : 0.2
        return RGBA(base.r + (lamp.r - base.r) * k, base.g + (lamp.g - base.g) * k, base.b + (lamp.b - base.b) * k)
    }

    private func update(_ dt: Double) {
        pet.update(dt: dt, context: PetContext(displays: [Self.world(size, realLength: realLength).insetBy(6)],
                                               background: roomColour))
    }

    private func applySpeed() {
        pet.configure(length: realLength, speedMultiplier: mood == .quiet ? 0.45 : 0.7)
    }

    private func render() {
        let px = 2.0
        let w = Int(size.width * px), h = Int(size.height * px)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        guard !isOut else {
            image = nil
            head = nil
            isSleeping = false
            return
        }
        ctx.scaleBy(x: px * scale, y: px * scale)
        for layer in pet.layers.reversed() { layer.paint(CGCanvas(context: ctx)) }
        image = ctx.makeImage()
        let p = (pet as? SimulatedPet)?.head ?? pet.focus
        head = CGPoint(x: p.x * scale, y: Double(size.height) - p.y * scale)
        let sleeping = (pet as? SimulatedPet)?.simulation.state == .sleep
        if sleeping != isSleeping { isSleeping = sleeping }
    }
}

/// The room as shown in the open notch: a softly lit alcove with the pets in
/// it, a "z" over the sleepers, and a chip for each pet (tap one to send it
/// out; the one outside shows where it is).
struct PetRoomView: View {
    @ObservedObject var room: PetRoom
    var tint: Color
    var shelf: [ShelfItem] = []
    var dropTargeted = false
    var dragItem: (UUID) -> NSItemProvider? = { _ in nil }
    var onRemove: (UUID) -> Void = { _ in }
    /// The door button: lets the pet out, or calls it home.
    var onDoor: () -> Void = {}

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.035)],
                                     startPoint: .top, endPoint: .bottom))
            // A warm lamp in the room; lower during focus.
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
            if room.isSleeping, let p = room.head {
                SleepZ().position(x: p.x + 16, y: p.y - 16)
            }
            // The files it brought home, lying in the room beside it.
            if !room.isOut, !shelf.isEmpty {
                ShelfRow(items: shelf, tint: tint, dragItem: dragItem, onRemove: onRemove)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if dropTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(tint, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            // One caption at a time: a drop beats a walk, a walk beats "out".
            if let caption {
                VStack(spacing: 5) {
                    Image(systemName: caption.symbol)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(tint)
                    Text(caption.text)
                        .font(NotchStyle.rounded(12, .semibold))
                        .foregroundStyle(.white.opacity(dropTargeted ? 0.95 : 0.7))
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(Color.black.opacity(dropTargeted ? 0.6 : 0)))
                .transition(.opacity)
                .id(caption.text)
            }
            DoorButton(isOut: room.isOut || room.trip == .leaving, busy: [.toDoor, .entering].contains(room.trip),
                       name: room.name, tint: tint, action: onDoor)
                .help(room.isOut ? PetText.clickToCallHome(room.active) : PetText.clickToLetOut(room.active))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(7)
        }
        .frame(width: room.size.width, height: room.size.height)
        // Soft shade along the walls, so the room has some depth.
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .center), lineWidth: 6)
            .blur(radius: 4))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: room.isOut)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: shelf.count)
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        .animation(.easeInOut(duration: 0.2), value: room.trip)
    }

    private var caption: (symbol: String, text: String)? {
        let pet = room.active
        if dropTargeted {
            return ("tray.and.arrow.down.fill", room.isOut ? PetText.dropToPassOn(pet) : PetText.dropToTake(pet))
        }
        switch room.trip {
        case .toDoor, .entering: return ("house.fill", PetText.goingHome(pet))
        case .leaving: return ("arrow.up.forward", PetText.goingOut(pet))
        default: break
        }
        return room.isOut ? ("arrow.up.forward", PetText.isOut(pet)) : nil
    }
}

/// The little button in the room's corner: call the pet home, or let it out.
/// Pressing it is the only way the open notch lets the pet out.
private struct DoorButton: View {
    let isOut: Bool
    let busy: Bool
    let name: String
    let tint: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.plain)
            .disabled(busy)
    }

    private var label: some View {
        HStack(spacing: 4) {
            Image(systemName: isOut ? "house.fill" : "arrow.up.forward")
                .font(.system(size: 9.5, weight: .bold))
            if hover {
                Text(isOut ? "Call Home" : "Let Out", comment: "Door button in the pet's room in the notch")
                    .font(NotchStyle.rounded(10.5, .semibold))
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .foregroundStyle(busy ? .white.opacity(0.35) : .white.opacity(0.9))
        .padding(.horizontal, hover ? 8 : 6).frame(height: 20)
        .background(Capsule().fill(hover ? tint.opacity(0.3) : Color.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .contentShape(Capsule())
        .onHover { h in withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { hover = h } }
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
                    Text(verbatim: "z")
                        .font(.system(size: 7 + 3 * u, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55 * sin(.pi * u)))
                        .offset(x: 6 * u + 2 * sin(6 * u), y: -16 * u)
                }
            }
        }
    }
}

/// The tray's items lying in the room: small cards, the newest in front;
/// drag one out to use it, the cross on hover takes it off the tray.
private struct ShelfRow: View {
    let items: [ShelfItem]
    let tint: Color
    let dragItem: (UUID) -> NSItemProvider?
    let onRemove: (UUID) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(items.suffix(4).reversed()) { item in
                ShelfCard(item: item, dragItem: dragItem, onRemove: onRemove)
            }
            if items.count > 4 {
                Text(verbatim: "+\(items.count - 4)")
                    .font(NotchStyle.rounded(11, .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
            }
        }
    }
}

private struct ShelfCard: View {
    let item: ShelfItem
    let dragItem: (UUID) -> NSItemProvider?
    let onRemove: (UUID) -> Void
    @State private var hover = false

    var body: some View {
        Image(nsImage: item.image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            .overlay(alignment: .topTrailing) {
                if hover {
                    Button { onRemove(item.id) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white, Color.black.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                    .offset(x: 5, y: -5)
                }
            }
            .scaleEffect(hover ? 1.08 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
            .onHover { hover = $0 }
            .help(item.name)
            .onDrag { dragItem(item.id) ?? NSItemProvider() }
    }
}

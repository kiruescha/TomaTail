import Foundation
import GeckoCore

/// User preferences, persisted in UserDefaults.
struct AppSettings: Equatable {
    enum Size: String, CaseIterable { case small, medium, large
        var length: Double { switch self { case .small: 80; case .medium: 110; case .large: 150 } }
        var title: String { rawValue.capitalized }
    }

    enum Speed: String, CaseIterable { case calm, normal, lively
        var multiplier: Double { switch self { case .calm: 0.65; case .normal: 1; case .lively: 1.4 } }
        var title: String { rawValue.capitalized }
    }

    var size: Size = .medium
    var speed: Speed = .normal
    var isVisible = true
    /// Phase 3: the gecko notices, watches, follows and pounces at the pointer.
    var followsCursor = true
    /// Phase 4: the gecko climbs onto, rides, hides behind and peeks around windows.
    var interactsWithWindows = true
    /// Which creature lives on the desktop (one at a time).
    var pet: PetKind = .gecko
    /// Which painted character the chameleon is (Art/PaintedPets/<id>), or "drawn".
    var paintedLook = "chameleon"
    /// Which painted character the gecko is (Art/PaintedPets/<id>), or "drawn".
    var geckoLook = "gecko"
    /// Which painted character the corgi is (Art/PaintedPets/<id>), or "drawn".
    var corgiLook = "leo"
    /// Little sounds of the pet's own (Leo's soft snoring in his den). Very quiet.
    var petSounds = true

    /// The look setting of a pet that can wear a painting.
    func look(for kind: PetKind) -> String {
        switch kind {
        case .gecko: geckoLook
        case .corgi: corgiLook
        default: paintedLook
        }
    }
    mutating func setLook(_ look: String, for kind: PetKind) {
        switch kind {
        case .gecko: geckoLook = look
        case .corgi: corgiLook = look
        default: paintedLook = look
        }
    }

    private static let defaults = UserDefaults.standard

    static func load() -> AppSettings {
        var s = AppSettings()
        if let v = defaults.string(forKey: "size").flatMap(Size.init(rawValue:)) { s.size = v }
        if let v = defaults.string(forKey: "speed").flatMap(Speed.init(rawValue:)) { s.speed = v }
        if defaults.object(forKey: "visible") != nil { s.isVisible = defaults.bool(forKey: "visible") }
        if defaults.object(forKey: "followCursor") != nil { s.followsCursor = defaults.bool(forKey: "followCursor") }
        if defaults.object(forKey: "windowAware") != nil { s.interactsWithWindows = defaults.bool(forKey: "windowAware") }
        if let v = defaults.string(forKey: "pet").flatMap(PetKind.init(rawValue:)) {
            // The spider is on hold: whoever had it gets the chameleon.
            s.pet = PetKind.available.contains(v) ? v : .chameleon
        }
        if let v = defaults.string(forKey: "paintedLook") { s.paintedLook = v }
        if let v = defaults.string(forKey: "geckoLook") { s.geckoLook = v }
        if let v = defaults.string(forKey: "corgiLook") { s.corgiLook = v }
        if defaults.object(forKey: "petSounds") != nil { s.petSounds = defaults.bool(forKey: "petSounds") }
        return s
    }

    func save() {
        Self.defaults.set(size.rawValue, forKey: "size")
        Self.defaults.set(speed.rawValue, forKey: "speed")
        Self.defaults.set(isVisible, forKey: "visible")
        Self.defaults.set(followsCursor, forKey: "followCursor")
        Self.defaults.set(interactsWithWindows, forKey: "windowAware")
        Self.defaults.set(pet.rawValue, forKey: "pet")
        Self.defaults.set(paintedLook, forKey: "paintedLook")
        Self.defaults.set(geckoLook, forKey: "geckoLook")
        Self.defaults.set(corgiLook, forKey: "corgiLook")
        Self.defaults.set(petSounds, forKey: "petSounds")
    }
}

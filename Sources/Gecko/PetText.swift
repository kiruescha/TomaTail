import Foundation
import GeckoCore

/// Every sentence that names the pet.
///
/// Languages bend a name differently: German puts an article in front that
/// follows the pet's gender and case (den Gecko, die Spinne, dem Chamäleon),
/// Russian changes the ending (геккона, пауку). So no sentence is glued
/// together from a name: each pet gets its own whole sentences, and the
/// translations live in Localization/Localizable.xcstrings.
///
/// The corgi is called by his name, Leo, in sentences (no articles or
/// endings to worry about: "Лео" doesn't decline).
///
/// Adding a pet: add its case to each switch below, run
/// `scripts/sync-strings.sh`, and translate the new lines.
enum PetText {
    /// The pet's name on its own, as in the picker: "Gecko".
    static func name(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Gecko", comment: "Pet name, on its own (picker, notch room)")
        case .chameleon: String(localized: "Chameleon", comment: "Pet name, on its own (picker, notch room)")
        case .spider: String(localized: "Spider", comment: "Pet name, on its own (picker, notch room)")
        case .corgi: String(localized: "Corgi", comment: "Pet name, on its own (picker, notch room)")
        }
    }

    // MARK: Menu bar menu

    static func show(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Show Gecko", comment: "Menu item")
        case .chameleon: String(localized: "Show Chameleon", comment: "Menu item")
        case .spider: String(localized: "Show Spider", comment: "Menu item")
        case .corgi: String(localized: "Show Leo", comment: "Menu item")
        }
    }

    static func hide(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Hide Gecko", comment: "Menu item")
        case .chameleon: String(localized: "Hide Chameleon", comment: "Menu item")
        case .spider: String(localized: "Hide Spider", comment: "Menu item")
        case .corgi: String(localized: "Hide Leo", comment: "Menu item")
        }
    }

    static func putClipboard(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Put Clipboard on Gecko", comment: "Menu item: the clipboard's content goes on the pet's tray")
        case .chameleon: String(localized: "Put Clipboard on Chameleon", comment: "Menu item: the clipboard's content goes on the pet's tray")
        case .spider: String(localized: "Put Clipboard on Spider", comment: "Menu item: the clipboard's content goes on the pet's tray")
        case .corgi: String(localized: "Put Clipboard on Leo", comment: "Menu item: the clipboard's content goes on the pet's tray")
        }
    }

    // MARK: The pet's room in the notch

    /// Tooltip on the room while the pet is out on the desktop.
    static func clickToCallHome(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Click to call the gecko home", comment: "Tooltip on the pet's room in the notch")
        case .chameleon: String(localized: "Click to call the chameleon home", comment: "Tooltip on the pet's room in the notch")
        case .spider: String(localized: "Click to call the spider home", comment: "Tooltip on the pet's room in the notch")
        case .corgi: String(localized: "Click to call Leo home", comment: "Tooltip on the pet's room in the notch")
        }
    }

    /// Tooltip on the room while the pet is at home.
    static func clickToLetOut(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Click to let the gecko out", comment: "Tooltip on the pet's room in the notch")
        case .chameleon: String(localized: "Click to let the chameleon out", comment: "Tooltip on the pet's room in the notch")
        case .spider: String(localized: "Click to let the spider out", comment: "Tooltip on the pet's room in the notch")
        case .corgi: String(localized: "Click to let Leo out", comment: "Tooltip on the pet's room in the notch")
        }
    }

    /// Dragging a file over the room while the pet is out: it will be passed on.
    static func dropToPassOn(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Let go — I’ll pass it to the gecko", comment: "Caption while a file is dragged over the notch and the pet is out")
        case .chameleon: String(localized: "Let go — I’ll pass it to the chameleon", comment: "Caption while a file is dragged over the notch and the pet is out")
        case .spider: String(localized: "Let go — I’ll pass it to the spider", comment: "Caption while a file is dragged over the notch and the pet is out")
        case .corgi: String(localized: "Let go — I’ll pass it to Leo", comment: "Caption while a file is dragged over the notch and the pet is out")
        }
    }

    /// Dragging a file over the room while the pet is at home.
    static func dropToTake(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Let go: the gecko will take it", comment: "Caption while a file is dragged over the notch and the pet is home")
        case .chameleon: String(localized: "Let go: the chameleon will take it", comment: "Caption while a file is dragged over the notch and the pet is home")
        case .spider: String(localized: "Let go: the spider will take it", comment: "Caption while a file is dragged over the notch and the pet is home")
        case .corgi: String(localized: "Let go: Leo will take it", comment: "Caption while a file is dragged over the notch and the pet is home")
        }
    }

    static func goingHome(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Gecko is heading home", comment: "Caption in the notch")
        case .chameleon: String(localized: "Chameleon is heading home", comment: "Caption in the notch")
        case .spider: String(localized: "Spider is heading home", comment: "Caption in the notch")
        case .corgi: String(localized: "Leo is heading home", comment: "Caption in the notch")
        }
    }

    static func goingOut(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Gecko is heading out", comment: "Caption in the notch")
        case .chameleon: String(localized: "Chameleon is heading out", comment: "Caption in the notch")
        case .spider: String(localized: "Spider is heading out", comment: "Caption in the notch")
        case .corgi: String(localized: "Leo is heading out", comment: "Caption in the notch")
        }
    }

    static func isOut(_ pet: PetKind) -> String {
        switch pet {
        case .gecko: String(localized: "Gecko is exploring your screen", comment: "Caption in the notch while the pet walks the desktop")
        case .chameleon: String(localized: "Chameleon is exploring your screen", comment: "Caption in the notch while the pet walks the desktop")
        case .spider: String(localized: "Spider is exploring your screen", comment: "Caption in the notch while the pet walks the desktop")
        case .corgi: String(localized: "Leo is exploring your screen", comment: "Caption in the notch while the pet walks the desktop")
        }
    }
}

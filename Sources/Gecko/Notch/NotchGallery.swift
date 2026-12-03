import AppKit
import SwiftUI
import GeckoCore
import GeckoRender
import UniformTypeIdentifiers

/// `Gecko --notch-gallery <dir>`: draws every look of the notch into PNGs
/// (offscreen, nothing appears on screen) over the top of the desktop
/// picture with a stand-in menu bar, and quits. For reviewing the design.
@MainActor
enum NotchGallery {
    static func requestedDirectory() -> URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--notch-gallery"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1])
    }

    struct Shot {
        var name: String
        var phase: NotchPhase
        var setup: (NotchModel) -> Void
    }

    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let layout = NotchController.currentLayout() else { return }
        let now = Date()
        let shots: [Shot] = [
            Shot(name: "1-open-ready", phase: .open) { m in
            },
            Shot(name: "2-open-focus", phase: .open) { m in
                playRounds(m, 1, now: now)
                _ = m.timer.start(at: now.addingTimeInterval(-(6 * 60 + 18)))
                m.room.mood = .quiet
                m.room.nap()
            },
            Shot(name: "3-open-break", phase: .open) { m in
                playRounds(m, 1, now: now)
                breakRunning(m, ago: 108, now: now)
                m.room.isOut = true
            },
            Shot(name: "9-chameleon-break", phase: .open) { m in
                playRounds(m, 1, now: now)
                breakRunning(m, ago: 108, now: now)
                m.room.setActive(.chameleon)
            },
            Shot(name: "10-chameleon-focus", phase: .open) { m in
                _ = m.timer.start(at: now.addingTimeInterval(-(6 * 60 + 18)))
                m.room.mood = .quiet
                m.room.setActive(.chameleon)
            },
            Shot(name: "4-open-paused", phase: .open) { m in
                _ = m.timer.start(at: now.addingTimeInterval(-(11 * 60 + 5)))
                m.timer.pause(at: now)
                m.room.setActive(.chameleon)
            },
            Shot(name: "5-settings", phase: .open) { m in
                m.showsSettings = true
                m.app.pet = .chameleon
            },
            Shot(name: "5b-settings-timer", phase: .open) { m in
                m.showsSettings = true
                m.settingsTab = .timer
            },
            Shot(name: "5c-settings-tray", phase: .open) { m in
                m.showsSettings = true
                m.settingsTab = .tray
                m.shelf = sampleShelf()
            },
            Shot(name: "6-compact-focus", phase: .compact) { m in
                playRounds(m, 1, now: now)
                _ = m.timer.start(at: now.addingTimeInterval(-(6 * 60 + 18)))
            },
            Shot(name: "7-compact-break", phase: .compact) { m in
                breakRunning(m, ago: 108, now: now)
            },
            Shot(name: "8-peek", phase: .peek) { _ in },
            Shot(name: "11-shelf", phase: .open) { m in
                m.shelf = sampleShelf()
            },
            Shot(name: "12-drop", phase: .open) { m in
                m.shelf = Array(sampleShelf().prefix(2))
                m.dropTargeted = true
            },
        ]
        for shot in shots {
            let room = PetRoom(size: NotchModel.roomSize, seed: 7)
            let model = NotchModel(layout: layout, room: room)
            model.now = now
            model.isPreview = true
            shot.setup(model)
            room.lamp = NotchStyle.lampColour(model.timer.phase)
            room.settle(seconds: 6)
            model.phase = shot.phase
            let view = GalleryFrame(model: model, layout: layout)
            let r = ImageRenderer(content: view)
            r.scale = 2
            guard let cg = r.cgImage else { continue }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(shot.name + ".png"))
            print("wrote \(shot.name)")
        }
    }

    /// A few things on the tray, with their real icons.
    private static func sampleShelf() -> [ShelfItem] {
        let icon = { (t: UTType) in NSWorkspace.shared.icon(for: t) }
        return [
            ShelfItem(id: UUID(), name: "Отчёт.pdf", image: icon(.pdf)),
            ShelfItem(id: UUID(), name: "Скриншот.png", image: icon(.png)),
            ShelfItem(id: UUID(), name: "Проект", image: icon(.folder)),
            ShelfItem(id: UUID(), name: "Заметки.txt", image: icon(.plainText)),
            ShelfItem(id: UUID(), name: "Видео.mov", image: icon(.quickTimeMovie)),
        ]
    }

    /// Plays `count` whole rounds (focus and its break) in the past, so the
    /// timer waits at the start of the next focus round.
    private static func playRounds(_ m: NotchModel, _ count: Int, now: Date) {
        var t = now.addingTimeInterval(-Double(count + 1) * 3600)
        for _ in 0..<count {
            _ = m.timer.start(at: t)
            t = t.addingTimeInterval(m.timer.duration + 1)
            _ = m.timer.tick(at: t)  // focus done; the break starts by itself
            t = t.addingTimeInterval(m.timer.duration + 1)
            _ = m.timer.tick(at: t)  // break done
        }
    }

    /// A focus round that ended `ago` seconds before `now` (its break runs).
    private static func breakRunning(_ m: NotchModel, ago: Double, now: Date) {
        let f = m.timer.duration
        _ = m.timer.start(at: now.addingTimeInterval(-(f + ago)))
        _ = m.timer.tick(at: now.addingTimeInterval(-ago))
    }
}

/// The top of the screen as it looks on a Mac: the desktop picture, a
/// transparent menu bar with white text, the camera notch, and our notch.
private struct GalleryFrame: View {
    let model: NotchModel
    let layout: NotchLayout
    static let size = CGSize(width: 900, height: 270)

    var body: some View {
        let bar = max(layout.menuBarHeight, layout.notch.height)
        ZStack(alignment: .top) {
            wallpaper
            menuBar(height: bar)
            if layout.isHardware {
                // The camera cutout itself.
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                    .fill(.black)
                    .frame(width: layout.notch.width, height: layout.notch.height)
            }
            NotchView(model: model)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }

    private var wallpaper: some View {
        let area = Rect(x: layout.notch.center.x - Double(Self.size.width) / 2, y: layout.screen.maxY - Double(Self.size.height),
                        width: Double(Self.size.width), height: Double(Self.size.height))
        return Group {
            if let img = wallpaperCrop(area) {
                Image(nsImage: img).resizable()
            } else {
                LinearGradient(colors: [Color(red: 0.12, green: 0.2, blue: 0.4), Color(red: 0.3, green: 0.45, blue: 0.7)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func wallpaperCrop(_ area: Rect) -> NSImage? {
        guard let s = NSScreen.screens.first(where: { Rect($0.frame) == layout.screen }),
              let url = NSWorkspace.shared.desktopImageURL(for: s), let img = NSImage(contentsOf: url) else { return nil }
        let screen = layout.screen
        let k = max(screen.width / img.size.width, screen.height / img.size.height)
        let ox = (img.size.width * k - screen.width) / 2, oy = (img.size.height * k - screen.height) / 2
        let src = NSRect(x: (area.minX - screen.minX + ox) / k, y: (area.minY - screen.minY + oy) / k,
                         width: area.width / k, height: area.height / k)
        let out = NSImage(size: area.cg.size)
        out.lockFocus()
        img.draw(in: NSRect(origin: .zero, size: area.cg.size), from: src, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }

    private func menuBar(height: Double) -> some View {
        // A stand-in, so it is written out per language rather than localized.
        let words: [String]
        switch Bundle.main.preferredLocalizations.first {
        case "ru": words = ["Файл", "Правка", "Вид", "Ср 2 дек.  19:40"]
        case "de": words = ["Ablage", "Bearbeiten", "Darstellung", "Mi. 2. Dez.  19:40"]
        default: words = ["File", "Edit", "View", "Wed 2 Dec  19:40"]
        }
        return HStack(spacing: 18) {
            Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium))
            Text(verbatim: "Finder").fontWeight(.bold)
            Text(verbatim: words[0])
            Text(verbatim: words[1])
            Text(verbatim: words[2])
            Spacer()
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Text(verbatim: words[3])
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 2)
        .padding(.horizontal, 16)
        .frame(height: height)
    }
}

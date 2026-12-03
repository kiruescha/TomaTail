import AppKit
import UniformTypeIdentifiers

/// One thing the pet holds.
struct TrayItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        /// A file or folder that lives somewhere else: kept as a bookmark, so
        /// it is still found after being moved or renamed.
        case file
        /// A file the tray owns (a picture dragged from a browser, a photo
        /// from Photos, a Mail attachment): saved in the tray folder.
        case stored
        /// A web link.
        case link
        /// A bit of text.
        case text
    }

    var id = UUID()
    var kind: Kind
    var name: String
    var bookmark: Data?
    /// Path inside the tray folder (`.stored`).
    var stored: String?
    /// The link or the text (`.link`, `.text`).
    var text: String?
    var added = Date()
}

/// The pet's copy tray: what was dropped on it, kept across restarts in
/// ~/Library/Application Support/<bundle id>/Tray.
///
/// Like Yoink and Dropover, files are held by reference (a bookmark), not
/// copied: nothing is duplicated, and dragging a file out hands over the
/// original. Only things that don't exist as a file yet (image data, file
/// promises) are written into the tray folder.
@MainActor
final class TrayStore {
    static let maxItems = 20

    private(set) var items: [TrayItem] = []
    /// Called after every change.
    var onChange: (() -> Void)?

    let folder: URL
    private var index: URL { folder.appendingPathComponent("index.json") }
    private var thumbnails: [UUID: NSImage] = [:]
    private let promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        return q
    }()

    init(folder: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.folder = folder ?? base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Gecko")
            .appendingPathComponent("Tray")
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        load()
    }

    var isEmpty: Bool { items.isEmpty }
    var count: Int { items.count }

    // MARK: Adding

    /// The pasteboard types a drop or the clipboard can bring.
    /// Marks a drag that starts on the tray itself (the pet's stack, the fan,
    /// the notch's shelf): dropping it back on the tray must change nothing.
    static let internalType = NSPasteboard.PasteboardType("dev.gecko.tray-internal")

    static func isInternal(_ pb: NSPasteboard) -> Bool { pb.types?.contains(internalType) ?? false }

    static var readableTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .URL, .png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier),
         NSPasteboard.PasteboardType(UTType.heic.identifier), .string]
            + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    /// True when the pasteboard holds anything the tray can take.
    static func canRead(_ pb: NSPasteboard) -> Bool {
        pb.availableType(from: readableTypes) != nil
            || pb.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
    }

    /// Takes everything useful from `pb` (a drop, or the clipboard), in order
    /// of preference: files, promised files, image data, a link, text.
    /// Returns how many items were added (promised files arrive a moment later).
    @discardableResult
    func add(from pb: NSPasteboard) -> Int {
        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty {
            files.forEach(addFile)
            return files.count
        }
        if let promises = pb.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !promises.isEmpty {
            for promise in promises { receive(promise) }
            return promises.count
        }
        if let image = Self.imageData(pb) {
            addStored(data: image.data, name: "Picture", ext: image.ext)
            return 1
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let url = urls.first(where: { !$0.isFileURL }) {
            append(TrayItem(kind: .link, name: url.host ?? url.absoluteString, text: url.absoluteString))
            return 1
        }
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            let first = s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
            append(TrayItem(kind: .text, name: String(first.prefix(40)), text: s))
            return 1
        }
        return 0
    }

    private static func imageData(_ pb: NSPasteboard) -> (data: Data, ext: String)? {
        // Keep the original encoding when there is one; otherwise make a PNG.
        for (type, ext) in [(UTType.png, "png"), (.jpeg, "jpg"), (.heic, "heic"), (.gif, "gif")] {
            if let d = pb.data(forType: NSPasteboard.PasteboardType(type.identifier)) { return (d, ext) }
        }
        if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return (png, "png")
        }
        return nil
    }

    func addFile(_ url: URL) {
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        // The same file twice moves it to the top instead.
        if let i = items.firstIndex(where: { $0.kind == .file && resolve($0)?.standardizedFileURL == url.standardizedFileURL }) {
            let item = items.remove(at: i)
            append(item)
            return
        }
        append(TrayItem(kind: .file, name: FileManager.default.displayName(atPath: url.path), bookmark: bookmark))
    }

    private func addStored(data: Data, name: String, ext: String) {
        let id = UUID()
        let dir = folder.appendingPathComponent(id.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Self.stampFormatter.string(from: Date())
        let file = dir.appendingPathComponent("\(name) \(stamp).\(ext)")
        guard (try? data.write(to: file)) != nil else { return }
        append(TrayItem(id: id, kind: .stored, name: file.lastPathComponent,
                        stored: "\(id.uuidString)/\(file.lastPathComponent)"))
    }

    /// A file promise (Photos, Mail, Safari images): the source app writes the
    /// file into its own folder inside the tray.
    private func receive(_ promise: NSFilePromiseReceiver) {
        let id = UUID()
        let dir = folder.appendingPathComponent(id.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        promise.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: promiseQueue) { url, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard error == nil else { return }
                    self.append(TrayItem(kind: .stored, name: url.lastPathComponent,
                                         stored: "\(id.uuidString)/\(url.lastPathComponent)"))
                }
            }
        }
    }

    private func append(_ item: TrayItem) {
        items.append(item)
        while items.count > Self.maxItems { delete(items.removeFirst()) }
        save()
        onChange?()
    }

    // MARK: Removing

    func remove(_ ids: Set<UUID>, reason: String = "") {
        let gone = items.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        // Every removal is logged with why, so a surprise can be traced.
        DebugLog.write("Tray: removed \(gone.count) of \(items.count) (\(reason.isEmpty ? "unspecified" : reason)): \(gone.map(\.name))")
        items.removeAll { ids.contains($0.id) }
        gone.forEach(delete)
        save()
        onChange?()
    }

    func removeAll(reason: String = "") { remove(Set(items.map(\.id)), reason: reason) }

    /// Forgets an item; files the tray owns are moved to the Trash (never
    /// deleted outright), files it only references are left alone.
    private func delete(_ item: TrayItem) {
        thumbnails[item.id] = nil
        guard item.kind == .stored, let path = item.stored else { return }
        let dir = folder.appendingPathComponent(path).deletingLastPathComponent()
        // A dragged-out copy may still be needed by the app it went to: give it a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            try? FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        }
    }

    // MARK: Reading

    /// The file behind an item (nil for links and text, or a file that is gone).
    func resolve(_ item: TrayItem) -> URL? {
        switch item.kind {
        case .file:
            guard let data = item.bookmark else { return nil }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil,
                                     bookmarkDataIsStale: &stale) else { return nil }
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        case .stored:
            return item.stored.map { folder.appendingPathComponent($0) }
        case .link, .text:
            return nil
        }
    }

    /// What a drag out of the tray hands to the app it is dropped on.
    func pasteboardWriter(for item: TrayItem) -> NSPasteboardWriting? {
        switch item.kind {
        case .file, .stored: return resolve(item) as NSURL?
        case .link: return item.text.flatMap(URL.init(string:)) as NSURL?
        case .text: return item.text as NSString?
        }
    }

    /// Puts items on the general clipboard (the menu's "Copy" and ⌘C in the fan).
    func copyToClipboard(_ chosen: [TrayItem]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(chosen.compactMap(pasteboardWriter(for:)))
    }

    func open(_ item: TrayItem) {
        if let url = resolve(item) ?? (item.kind == .link ? item.text.flatMap(URL.init(string:)) : nil) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Thumbnails

    /// A picture for the item: cached, made by Quick Look in the background
    /// (an icon until then). `ready` runs once a better picture has arrived.
    func thumbnail(for item: TrayItem, ready: @escaping () -> Void) -> NSImage {
        if let t = thumbnails[item.id] { return t }
        let placeholder: NSImage
        switch item.kind {
        case .link:
            placeholder = NSImage(systemSymbolName: "link", accessibilityDescription: "Link") ?? NSImage()
        case .text:
            placeholder = NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: "Text") ?? NSImage()
        case .file, .stored:
            guard let url = resolve(item) else {
                return NSImage(systemSymbolName: "questionmark.square.dashed", accessibilityDescription: "Missing") ?? NSImage()
            }
            placeholder = NSWorkspace.shared.icon(forFile: url.path)
            Thumbnailer.make(url) { [weak self] image in
                guard let self, let image, self.items.contains(where: { $0.id == item.id }) else { return }
                self.thumbnails[item.id] = image
                ready()
            }
        }
        thumbnails[item.id] = placeholder
        return placeholder
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: index),
              let saved = try? JSONDecoder().decode([TrayItem].self, from: data) else { return }
        // Files that were deleted while the app was off drop out quietly.
        items = saved.filter { resolve($0) != nil || $0.kind == .link || $0.kind == .text }
        if items.count != saved.count { save() }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: index, options: .atomic)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }()
}

import QuickLookThumbnailing

/// Quick Look thumbnails: the same pictures Finder shows.
enum Thumbnailer {
    static func make(_ url: URL, size: CGFloat = 96, done: @escaping @MainActor (NSImage?) -> Void) {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                   scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
            let image = rep?.nsImage
            DispatchQueue.main.async { MainActor.assumeIsolated { done(image) } }
        }
    }
}

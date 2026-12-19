import Foundation

/// The shelf's contents, saved to disk after every change.
///
/// Layout of `directory`:
///   shelf.json            the list of items
///   files/<uuid>/<name>   content that had no file of its own (pasted text, images from a browser…)
///
/// The store never deletes or changes a file outside `directory`.
@MainActor
public final class ShelfStore {
    public private(set) var items: [ShelfItem] = []
    public var onChange: (() -> Void)?
    public var onError: ((String) -> Void)?

    public let filesDirectory: URL
    private let stateFile: URL
    private let ephemeralRoots: [URL]
    private var removals: [[(index: Int, item: ShelfItem)]] = []

    public struct AddResult {
        public var added: [UUID] = []
        public var alreadyHeld: [UUID] = []
        public var failed: [String] = []

        public init(failed: [String] = []) { self.failed = failed }
    }

    /// - Parameter ephemeralRoots: places the system empties by itself. Files dropped from there
    ///   (screenshot thumbnails, for example) are copied, because a reference would soon go dead.
    public init(directory: URL,
                ephemeralRoots: [URL] = [URL(fileURLWithPath: "/private/var/folders")]) {
        filesDirectory = directory.appendingPathComponent("files", isDirectory: true)
        stateFile = directory.appendingPathComponent("shelf.json")
        self.ephemeralRoots = ephemeralRoots
        try? FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        load()
    }

    // MARK: Adding

    @discardableResult
    public func add(_ urls: [URL]) -> AddResult {
        var result = AddResult()
        for url in urls {
            guard let source = Self.normalized(url), FileManager.default.fileExists(atPath: source.path) else {
                result.failed.append(url.lastPathComponent)
                continue
            }
            if let held = items.first(where: { $0.path == source.path }) {
                result.alreadyHeld.append(held.id)
                continue
            }
            do {
                let item = ShelfItem(url: try keepIfEphemeral(source))
                items.append(item)
                result.added.append(item.id)
            } catch {
                result.failed.append(url.lastPathComponent)
            }
        }
        if !result.added.isEmpty { changed() }
        return result
    }

    /// Saves content that isn't a file yet, then adds it.
    @discardableResult
    public func add(data: Data, named name: String) throws -> AddResult {
        let url = try makeIncomingDirectory().appendingPathComponent(Self.safeFileName(name))
        try data.write(to: url)
        return add([url])
    }

    /// A fresh, empty folder inside the shelf's own storage.
    public func makeIncomingDirectory() throws -> URL {
        let url = filesDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Removing

    /// Takes items off the shelf. Originals are untouched; content the shelf itself holds stays on
    /// disk until the next launch so the removal can be undone.
    public func remove(_ ids: Set<UUID>) {
        let removed = items.enumerated().filter { ids.contains($0.element.id) }
        guard !removed.isEmpty else { return }
        removals.append(removed.map { (index: $0.offset, item: $0.element) })
        items.removeAll { ids.contains($0.id) }
        changed()
    }

    public var canUndoRemove: Bool { !removals.isEmpty }

    @discardableResult
    public func undoRemove() -> [UUID] {
        guard let last = removals.popLast() else { return [] }
        var restored: [UUID] = []
        for (index, item) in last where !items.contains(where: { $0.path == item.path }) {
            items.insert(item, at: min(index, items.count))
            restored.append(item.id)
        }
        changed()
        return restored
    }

    // MARK: Keeping up with the file system

    /// Follows files that moved and marks the ones that are gone.
    /// Runs off the main thread because a sleeping network disk can take seconds to answer.
    public func refresh() async {
        let snapshot = items
        let resolved = await Task.detached { snapshot.map { $0.resolved() } }.value
        var updated = items
        for (old, new) in zip(snapshot, resolved) where old != new {
            // Skip anything that changed while we were looking.
            if let index = updated.firstIndex(of: old) { updated[index] = new }
        }
        guard updated != items else { return }
        items = updated
        changed()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: stateFile) else { return }
        do {
            items = try JSONDecoder().decode([ShelfItem].self, from: data)
            deleteUnreferencedContent()
        } catch {
            // Keep the unreadable file (and all content) rather than overwriting it.
            let backup = stateFile.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: stateFile, to: backup)
        }
    }

    private func changed() {
        do {
            try JSONEncoder().encode(items).write(to: stateFile, options: .atomic)
        } catch {
            onError?("Couldn’t save the shelf: \(error.localizedDescription)")
        }
        onChange?()
    }

    private func deleteUnreferencedContent() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: filesDirectory, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            let inUse = items.contains { $0.path.contains("/files/\(folder.lastPathComponent)/") }
            if !inUse { try? FileManager.default.removeItem(at: folder) }
        }
    }

    // MARK: Helpers

    private func keepIfEphemeral(_ url: URL) throws -> URL {
        guard !Self.isInside(url, filesDirectory),
              ephemeralRoots.contains(where: { Self.isInside(url, $0) }) else { return url }
        let copy = try makeIncomingDirectory().appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private static func isInside(_ url: URL, _ root: URL) -> Bool {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path + "/"
        return parent.hasPrefix(root.resolvingSymlinksInPath().path + "/")
    }

    /// Drags can carry ID-based file URLs (file:///.file/id=…); turn those into real paths.
    private static func normalized(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        return ((url as NSURL).filePathURL ?? url).standardizedFileURL
    }

    static func safeFileName(_ name: String) -> String {
        var clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        // No hidden files, and nothing that could climb out of the folder.
        while let first = clean.first, ". ".contains(first) { clean.removeFirst() }
        guard !clean.isEmpty else { return "Untitled" }
        // File systems cap names at 255 bytes; shorten the stem, keep the extension.
        let ext = (clean as NSString).pathExtension
        var stem = (clean as NSString).deletingPathExtension
        while stem.utf8.count > 200 { stem.removeLast() }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }
}

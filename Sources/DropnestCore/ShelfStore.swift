import Foundation

/// The shelf's contents, saved to disk after every change.
///
/// Everything dropped is copied into `filesDirectory` (~/Dropnest), and only the copy is used from
/// then on. That keeps originals safe, and means macOS never has to ask whether the app may look
/// into Desktop, Documents or Downloads again. On the same disk a copy takes no time or space.
///
/// `filesDirectory` is an ordinary folder the user can open, so the store is careful in there: it
/// only ever cleans up files it put there itself, and only by moving them to the Trash.
@MainActor
public final class ShelfStore {
    public private(set) var items: [ShelfItem] = []
    public var onChange: (() -> Void)?
    public var onError: ((String) -> Void)?

    public let filesDirectory: URL
    private let incoming: URL
    private let stateFile: URL
    private let trash: (URL) throws -> Void

    /// Copies that left the shelf. They stay a while: the app they were dragged to may still be
    /// reading them, and the user may want them back.
    private var discarded: [Discarded] = []
    private var removals: [[(index: Int, item: ShelfItem)]] = []
    private var arriving: Set<String> = []

    public var isCopying: Bool { !arriving.isEmpty }

    public struct AddResult {
        public var added: [UUID] = []
        public var alreadyHeld: [UUID] = []
        public var failed: [String] = []

        public init(failed: [String] = []) { self.failed = failed }
    }

    private struct Discarded: Codable {
        var path: String
        var fileNumber: Int
        var date: Date
    }

    private struct State: Codable {
        var items: [ShelfItem]
        var discarded: [Discarded]
    }

    /// - Parameters:
    ///   - directory: where the list of items is kept.
    ///   - filesDirectory: where the files themselves are kept.
    public init(directory: URL, filesDirectory: URL,
                trash: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.filesDirectory = filesDirectory
        self.trash = trash
        incoming = filesDirectory.appendingPathComponent(".incoming", isDirectory: true)
        stateFile = directory.appendingPathComponent("shelf.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Half-finished copies from a previous run; nothing else is ever in here.
        try? FileManager.default.removeItem(at: incoming)
        try? FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        load(legacyFiles: directory.appendingPathComponent("files", isDirectory: true))
    }

    // MARK: Adding

    @discardableResult
    public func add(_ urls: [URL]) async -> AddResult {
        var result = AddResult()
        for url in urls {
            guard let source = Self.normalized(url),
                  let modified = try? FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate] as? Date else {
                result.failed.append(url.lastPathComponent)
                continue
            }
            let held = items.first {
                $0.path == source.path || ($0.origin == source.path && $0.originModified == modified)
            }
            if let held, FileManager.default.fileExists(atPath: held.path) {
                result.alreadyHeld.append(held.id)
                continue
            }
            guard arriving.insert(source.path).inserted else { continue } // dropped twice in a row
            defer { arriving.remove(source.path) }
            do {
                let item = try await bringIn(source, modified: modified)
                items.append(item)
                result.added.append(item.id)
                changed()
            } catch {
                result.failed.append(url.lastPathComponent)
            }
        }
        return result
    }

    /// Saves content that isn't a file yet, then adds it.
    @discardableResult
    public func add(data: Data, named name: String) async throws -> AddResult {
        let url = try makeIncomingDirectory().appendingPathComponent(Self.safeFileName(name))
        try data.write(to: url)
        return await add([url])
    }

    /// A fresh, empty folder to receive files that other apps write for us.
    public func makeIncomingDirectory() throws -> URL {
        let url = incoming.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func bringIn(_ source: URL, modified: Date) async throws -> ShelfItem {
        if Self.isInside(source, incoming) {
            return ShelfItem(url: try settle(source), isCopy: true)
        }
        if Self.isInside(source, filesDirectory) {
            // Picked from our own folder: use it where it is. It's ours to clean up only if we made it.
            let ours = discarded.contains { $0.path == source.path }
            discarded.removeAll { $0.path == source.path }
            return ShelfItem(url: source, isCopy: ours)
        }
        let landing = try makeIncomingDirectory().appendingPathComponent(source.lastPathComponent)
        do {
            // Off the main thread: instant on the same disk, but not from a USB stick or server.
            try await Task.detached {
                // Copy what a symbolic link points to; the link itself may not work from here.
                try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: landing)
            }.value
        } catch {
            try? FileManager.default.removeItem(at: landing.deletingLastPathComponent())
            throw error
        }
        return ShelfItem(url: try settle(landing), isCopy: true, origin: source.path, originModified: modified)
    }

    /// Moves a finished file from `incoming` to its place, keeping its name.
    private func settle(_ url: URL) throws -> URL {
        let destination = try freePlace(for: url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: destination)
        Self.removeIfEmpty(url.deletingLastPathComponent())
        return destination
    }

    /// `name` in the folder itself or, when that's taken, in a numbered subfolder. The name has to
    /// survive, because it's what the file will be called wherever it is dragged next.
    private func freePlace(for name: String) throws -> URL {
        let manager = FileManager.default
        var folder = filesDirectory
        var number = 2
        while true {
            let candidate = folder.appendingPathComponent(name)
            let folderIsAnItem = items.contains { $0.path == folder.path } || discarded.contains { $0.path == folder.path }
            if !folderIsAnItem, (try? manager.attributesOfItem(atPath: candidate.path)) == nil {
                var isDirectory: ObjCBool = false
                if !manager.fileExists(atPath: folder.path, isDirectory: &isDirectory) {
                    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                    return candidate
                }
                if isDirectory.boolValue { return candidate }
            }
            folder = filesDirectory.appendingPathComponent("\(number)", isDirectory: true)
            number += 1
        }
    }

    // MARK: Removing

    /// Takes items off the shelf. Their copies stay in the folder until `cleanUp`.
    public func remove(_ ids: Set<UUID>) {
        let removed = items.enumerated().filter { ids.contains($0.element.id) }
        guard !removed.isEmpty else { return }
        removals.append(removed.map { (index: $0.offset, item: $0.element) })
        for (_, item) in removed where item.isCopy {
            if let number = Self.fileNumber(item.path) {
                discarded.append(Discarded(path: item.path, fileNumber: number, date: Date()))
            }
        }
        items.removeAll { ids.contains($0.id) }
        changed()
    }

    /// Drops items whose files have just been moved somewhere else.
    public func forget(_ ids: Set<UUID>) {
        let folders = items.filter { ids.contains($0.id) }.map { $0.url.deletingLastPathComponent() }
        items.removeAll { ids.contains($0.id) }
        folders.forEach(removeNumberedFolderIfEmpty)
        changed()
    }

    public var canUndoRemove: Bool { !removals.isEmpty }

    @discardableResult
    public func undoRemove() -> [UUID] {
        guard let last = removals.popLast() else { return [] }
        var restored: [UUID] = []
        for (index, item) in last where !items.contains(where: { $0.path == item.path }) {
            items.insert(item, at: min(index, items.count))
            discarded.removeAll { $0.path == item.path }
            restored.append(item.id)
        }
        changed()
        return restored
    }

    /// Moves copies that left the shelf more than `age` seconds ago to the Trash.
    public func cleanUp(olderThan age: TimeInterval) {
        let due = discarded.filter { -$0.date.timeIntervalSinceNow >= age }
        guard !due.isEmpty else { return }
        for old in due {
            // If something else is at that path by now, it isn't ours to remove.
            if Self.fileNumber(old.path) == old.fileNumber {
                do { try trash(URL(fileURLWithPath: old.path)) } catch { continue } // try again next time
            }
            discarded.removeAll { $0.path == old.path }
            removals = removals.map { $0.filter { $0.item.path != old.path } }.filter { !$0.isEmpty }
            removeNumberedFolderIfEmpty(URL(fileURLWithPath: old.path).deletingLastPathComponent())
        }
        changed()
    }

    // MARK: Keeping up with the file system

    /// Follows files that moved and marks the ones that are gone.
    public func refresh() async {
        let snapshot = items
        let resolved = await Task.detached { snapshot.map { $0.resolved() } }.value
        var updated = items
        for (old, var new) in zip(snapshot, resolved) where old != new {
            // A copy the user moved out of our folder is theirs now.
            if new.path != old.path, !Self.isInside(new.url, filesDirectory) { new.isCopy = false }
            // Skip anything that changed while we were looking.
            if let index = updated.firstIndex(of: old) { updated[index] = new }
        }
        guard updated != items else { return }
        items = updated
        changed()
    }

    // MARK: Persistence

    private func load(legacyFiles: URL) {
        guard let data = try? Data(contentsOf: stateFile) else { return }
        if let state = try? JSONDecoder().decode(State.self, from: data) {
            items = state.items
            discarded = state.discarded
        } else if var old = try? JSONDecoder().decode([ShelfItem].self, from: data) {
            // Version 1.0 stored a plain list, and pointed at originals instead of copying them.
            for index in old.indices { old[index].isCopy = Self.isInside(old[index].url, legacyFiles) }
            items = old
        } else {
            // Keep the unreadable file rather than overwriting it.
            let backup = stateFile.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: stateFile, to: backup)
        }
    }

    private func changed() {
        do {
            try JSONEncoder().encode(State(items: items, discarded: discarded)).write(to: stateFile, options: .atomic)
        } catch {
            onError?("Couldn’t save the shelf: \(error.localizedDescription)")
        }
        onChange?()
    }

    // MARK: Helpers

    private func removeNumberedFolderIfEmpty(_ folder: URL) {
        if Int(folder.lastPathComponent) != nil, Self.isInside(folder, filesDirectory) { Self.removeIfEmpty(folder) }
    }

    /// rmdir refuses to remove a folder that has anything in it, which is exactly what we want.
    private static func removeIfEmpty(_ folder: URL) { rmdir(folder.path) }

    private static func fileNumber(_ path: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber]) as? Int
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

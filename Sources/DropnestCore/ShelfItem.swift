import Foundation

/// One thing on the shelf. Files that already live on disk are referenced, not duplicated.
public struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    /// Where the file was last seen.
    public internal(set) var path: String
    /// Lets us find the file again after it has been moved or renamed.
    public internal(set) var bookmark: Data?
    /// False when the original was deleted, trashed, or is on a disk that isn't connected.
    public internal(set) var isAvailable = true

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { FileManager.default.displayName(atPath: path) }

    private enum CodingKeys: String, CodingKey { case id, path, bookmark }

    init(url: URL) {
        id = UUID()
        path = url.path
        bookmark = try? url.bookmarkData()
    }

    /// A copy of this item pointing at wherever its file is now.
    func resolved() -> ShelfItem {
        var copy = self
        // The path wins: many apps save by replacing the file, which breaks identity but not location.
        if FileManager.default.fileExists(atPath: path) {
            copy.isAvailable = !Self.isInTrash(path)
            if copy.bookmark == nil { copy.bookmark = try? url.bookmarkData() }
            return copy
        }
        var stale = false
        guard let bookmark,
              let found = try? URL(resolvingBookmarkData: bookmark,
                                   options: [.withoutUI, .withoutMounting],
                                   bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: found.path),
              !Self.isInTrash(found.path)
        else {
            copy.isAvailable = false
            return copy
        }
        copy.path = found.path
        copy.bookmark = (try? found.bookmarkData()) ?? bookmark
        copy.isAvailable = true
        return copy
    }

    private static func isInTrash(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return parts.contains(".Trash") || parts.contains(".Trashes")
    }
}

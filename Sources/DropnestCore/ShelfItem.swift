import Foundation

/// One thing on the shelf.
public struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    /// Where the file was last seen.
    public internal(set) var path: String
    /// Lets us find the file again after it has been moved or renamed.
    public internal(set) var bookmark: Data?
    /// True for files Dropnest put in its own folder, which it may therefore clean up later.
    public internal(set) var isCopy: Bool
    /// What this is a copy of, to notice when the same file is dropped twice.
    var origin: String?
    var originModified: Date?
    /// False when the file was deleted or trashed.
    public internal(set) var isAvailable = true

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { FileManager.default.displayName(atPath: path) }

    private enum CodingKeys: String, CodingKey { case id, path, bookmark, isCopy, origin, originModified }

    init(url: URL, isCopy: Bool, origin: String? = nil, originModified: Date? = nil) {
        id = UUID()
        path = url.path
        bookmark = try? url.bookmarkData()
        self.isCopy = isCopy
        self.origin = origin
        self.originModified = originModified
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        path = try values.decode(String.self, forKey: .path)
        bookmark = try values.decodeIfPresent(Data.self, forKey: .bookmark)
        isCopy = try values.decodeIfPresent(Bool.self, forKey: .isCopy) ?? false // absent in 1.0
        origin = try values.decodeIfPresent(String.self, forKey: .origin)
        originModified = try values.decodeIfPresent(Date.self, forKey: .originModified)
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

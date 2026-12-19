import Foundation
import Testing
@testable import DropnestCore

@MainActor
struct ShelfStoreTests {
    let root: URL
    let shelf: URL
    let docs: URL
    let fm = FileManager.default

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("dropnest-\(UUID().uuidString)").resolvingSymlinksInPath()
        shelf = root.appendingPathComponent("shelf")
        docs = root.appendingPathComponent("docs")
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
    }

    // Tests themselves run from a temporary folder, so it isn't treated as short-lived by default.
    func open(ephemeral: [URL] = []) -> ShelfStore { ShelfStore(directory: shelf, ephemeralRoots: ephemeral) }

    func file(_ name: String, _ text: String = "hello") throws -> URL {
        let url = docs.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func contents(of url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @Test func referencesOriginalsAndSurvivesRelaunch() throws {
        let a = try file("a.txt"), b = try file("b.txt")
        #expect(open().add([a, b]).added.count == 2)
        let reopened = open()
        #expect(reopened.items.map(\.path) == [a.path, b.path])
        #expect(try fm.contentsOfDirectory(atPath: reopened.filesDirectory.path).isEmpty)
    }

    @Test func sameFileIsHeldOnce() throws {
        let store = open(), a = try file("a.txt")
        store.add([a])
        let again = store.add([a])
        #expect(again.added.isEmpty && again.alreadyHeld == [store.items[0].id])
        #expect(store.items.count == 1)
    }

    @Test func reportsFilesThatDoNotExist() {
        let result = open().add([docs.appendingPathComponent("ghost.txt")])
        #expect(result.failed == ["ghost.txt"])
    }

    @Test func removingNeverDeletesTheOriginal() throws {
        let store = open(), a = try file("a.txt")
        store.add([a])
        store.remove(Set(store.items.map(\.id)))
        #expect(store.items.isEmpty)
        _ = open()
        #expect(contents(of: a) == "hello")
    }

    @Test func undoPutsItemsBackInPlace() throws {
        let store = open()
        store.add([try file("a.txt"), try file("b.txt"), try file("c.txt")])
        let before = store.items
        store.remove([before[0].id, before[2].id])
        #expect(store.items == [before[1]])
        store.undoRemove()
        #expect(store.items == before)
        #expect(!store.canUndoRemove)
    }

    @Test func undoDoesNotDuplicateAFileAddedAgain() throws {
        let store = open(), a = try file("a.txt")
        store.add([a])
        store.remove([store.items[0].id])
        store.add([a])
        store.undoRemove()
        #expect(store.items.count == 1)
    }

    @Test func ownedContentSurvivesUndoAndIsCleanedUpAtNextLaunch() throws {
        let store = open()
        try store.add(data: Data("note".utf8), named: "Note.txt")
        let url = store.items[0].url
        store.remove([store.items[0].id])
        #expect(contents(of: url) == "note")
        store.undoRemove()
        #expect(open().items.count == 1 && contents(of: url) == "note")
        store.remove([store.items[0].id])
        _ = open()
        #expect(!fm.fileExists(atPath: url.path))
    }

    @Test func copiesFilesFromPlacesThatGetEmptied() throws {
        let store = open(ephemeral: [docs]), a = try file("shot.png")
        store.add([a])
        try fm.removeItem(at: a)
        #expect(contents(of: store.items[0].url) == "hello")
        #expect(store.items[0].name.hasPrefix("shot"))
    }

    @Test func followsAMovedAndRenamedFile() async throws {
        let store = open(), a = try file("a.txt")
        store.add([a])
        let folder = docs.appendingPathComponent("sub")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let moved = folder.appendingPathComponent("renamed.txt")
        try fm.moveItem(at: a, to: moved)
        await store.refresh()
        #expect(store.items[0].url.resolvingSymlinksInPath() == moved && store.items[0].isAvailable)
    }

    @Test func marksDeletedFilesAndRecoversWhenTheyReturn() async throws {
        let store = open(), a = try file("a.txt")
        store.add([a])
        try fm.removeItem(at: a)
        await store.refresh()
        #expect(!store.items[0].isAvailable)
        _ = try file("a.txt", "back")
        await store.refresh()
        #expect(store.items[0].isAvailable)
    }

    @Test func unreadableStateIsKeptNotOverwritten() throws {
        try fm.createDirectory(at: shelf.appendingPathComponent("files/\(UUID().uuidString)"), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: shelf.appendingPathComponent("shelf.json"))
        let store = open()
        #expect(store.items.isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: shelf.path).contains { $0.contains("unreadable") })
        #expect(try fm.contentsOfDirectory(atPath: store.filesDirectory.path).count == 1)
    }

    @Test func fileNamesAreMadeSafe() {
        #expect(ShelfStore.safeFileName("../../etc/passwd") == "etc passwd")
        #expect(ShelfStore.safeFileName("a/b:c\n.txt") == "a b c .txt")
        #expect(ShelfStore.safeFileName("...") == "Untitled")
        #expect(ShelfStore.safeFileName(String(repeating: "é", count: 400) + ".txt").utf8.count <= 255)
    }

    @Test func copyNeverReplacesAnExistingFile() throws {
        let a = try file("a.txt", "new")
        let target = root.appendingPathComponent("target")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: target.appendingPathComponent("a.txt"))
        let outcome = FileTransfer.run(.copy, [a, a], to: target)
        #expect(outcome.succeeded.count == 2 && outcome.failures.isEmpty)
        #expect(contents(of: target.appendingPathComponent("a.txt")) == "old")
        #expect(contents(of: target.appendingPathComponent("a 2.txt")) == "new")
        #expect(contents(of: target.appendingPathComponent("a 3.txt")) == "new")
        #expect(contents(of: a) == "new")
    }

    @Test func moveRelocatesAndReportsFailures() throws {
        let a = try file("a.txt")
        let target = root.appendingPathComponent("target")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let outcome = FileTransfer.run(.move, [a, docs.appendingPathComponent("ghost.txt")], to: target)
        #expect(outcome.succeeded == [a] && outcome.failures.map(\.name) == ["ghost.txt"])
        #expect(!fm.fileExists(atPath: a.path) && contents(of: target.appendingPathComponent("a.txt")) == "hello")
    }

    @Test func movingWithinTheSameFolderLeavesTheFileAlone() throws {
        let a = try file("a.txt")
        #expect(FileTransfer.run(.move, [a], to: docs).succeeded == [a])
        #expect(try fm.contentsOfDirectory(atPath: docs.path) == ["a.txt"])
    }
}

struct ShakeDetectorTests {
    func detects(_ xs: [Double], step: TimeInterval) -> Bool {
        var detector = ShakeDetector(), hit = false
        for (i, x) in xs.enumerated() where detector.add(x: x, at: Double(i) * step) { hit = true }
        return hit
    }

    @Test func quickShakeCounts() { #expect(detects([0, 40, 80, 40, 0, 40, 80, 40, 0], step: 0.05)) }
    @Test func slowWanderingDoesNot() { #expect(!detects([0, 40, 80, 40, 0, 40, 80, 40, 0], step: 0.5)) }
    @Test func straightDragDoesNot() { #expect(!detects((0..<60).map { Double($0) * 15 }, step: 0.02)) }
    @Test func tremblingDoesNot() { #expect(!detects((0..<60).map { $0 % 2 == 0 ? 0 : 12 }, step: 0.02)) }
}

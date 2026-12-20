import Foundation
import Testing
@testable import DropnestCore

@MainActor
final class ShelfStoreTests {
    let root: URL
    let support: URL
    let nest: URL
    let docs: URL
    let fm = FileManager.default
    var trashed: [String] = []

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("dropnest-\(UUID().uuidString)").resolvingSymlinksInPath()
        support = root.appendingPathComponent("support")
        nest = root.appendingPathComponent("Dropnest")
        docs = root.appendingPathComponent("docs")
        try fm.createDirectory(at: docs, withIntermediateDirectories: true)
    }

    /// Uses a stand-in for the Trash, so tests never fill the real one.
    func open() -> ShelfStore {
        ShelfStore(directory: support, filesDirectory: nest) { [unowned self] in
            trashed.append($0.lastPathComponent)
            try fm.removeItem(at: $0)
        }
    }

    func file(_ name: String, _ text: String = "hello") throws -> URL {
        let url = docs.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func contents(of url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    func visible(_ folder: URL) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    @Test func keepsCopiesInItsFolderAndSurvivesRelaunch() async throws {
        let a = try file("a.txt"), b = try file("b.txt")
        let added = await open().add([a, b]).added
        #expect(added.count == 2)
        let reopened = open()
        #expect(reopened.items.map(\.name).count == 2 && visible(nest) == ["a.txt", "b.txt"])
        // The originals can disappear without the shelf noticing.
        try fm.removeItem(at: a)
        await reopened.refresh()
        #expect(reopened.items[0].isAvailable && contents(of: reopened.items[0].url) == "hello")
    }

    @Test func foldersAreCopiedWhole() async throws {
        let folder = docs.appendingPathComponent("Trip")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("x.txt"))
        let store = open()
        await store.add([folder])
        #expect(contents(of: nest.appendingPathComponent("Trip/x.txt")) == "x")
    }

    @Test func sameFileIsHeldOnceUnlessItChanged() async throws {
        let store = open(), a = try file("a.txt")
        await store.add([a])
        let again = await store.add([a])
        #expect(again.added.isEmpty && again.alreadyHeld == [store.items[0].id])
        try Data("new".utf8).write(to: a)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: a.path)
        let changed = await store.add([a])
        #expect(changed.added.count == 1 && store.items.count == 2)
    }

    @Test func sameNameFromElsewhereKeepsItsName() async throws {
        let store = open()
        await store.add([try file("a.txt", "one")])
        let other = docs.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("two".utf8).write(to: other.appendingPathComponent("a.txt"))
        await store.add([other.appendingPathComponent("a.txt")])
        #expect(store.items.map(\.url.lastPathComponent) == ["a.txt", "a.txt"])
        #expect(store.items.map { contents(of: $0.url) } == ["one", "two"])
        // The numbered folder goes away with its file.
        store.remove([store.items[1].id])
        store.cleanUp(olderThan: 0)
        #expect(visible(nest) == ["a.txt"])
    }

    @Test func aDroppedFolderNamedLikeOurSubfoldersIsNotUsedAsOne() async throws {
        let two = docs.appendingPathComponent("2")
        try fm.createDirectory(at: two, withIntermediateDirectories: true)
        let store = open()
        await store.add([two, try file("a.txt", "one")])
        try await store.add(data: Data("two".utf8), named: "a.txt")
        #expect(try fm.contentsOfDirectory(atPath: nest.appendingPathComponent("2").path).isEmpty)
        #expect(contents(of: nest.appendingPathComponent("3/a.txt")) == "two")
    }

    @Test func reportsFilesThatDoNotExist() async {
        let result = await open().add([docs.appendingPathComponent("ghost.txt")])
        #expect(result.failed == ["ghost.txt"])
    }

    @Test func removedCopiesStayUntilTheyAreOldThenGoToTheTrash() async throws {
        let store = open(), a = try file("a.txt")
        await store.add([a])
        store.remove([store.items[0].id])
        store.cleanUp(olderThan: 3600)
        #expect(store.items.isEmpty && visible(nest) == ["a.txt"] && trashed.isEmpty)
        // Remembered across launches.
        let reopened = open()
        reopened.cleanUp(olderThan: 0)
        #expect(trashed == ["a.txt"] && visible(nest).isEmpty)
        #expect(contents(of: a) == "hello")
    }

    @Test func cleanUpLeavesTheUsersOwnFilesAlone() async throws {
        let store = open()
        let own = nest.appendingPathComponent("own.txt")
        try Data("mine".utf8).write(to: own)
        await store.add([own, try file("a.txt")])
        let copy = store.items[1].url
        store.remove(Set(store.items.map(\.id)))
        // The user replaced our copy with something of theirs.
        try fm.removeItem(at: copy)
        try Data("theirs".utf8).write(to: nest.appendingPathComponent("spacer.txt"))
        try Data("theirs".utf8).write(to: copy)
        store.cleanUp(olderThan: 0)
        #expect(contents(of: own) == "mine" && contents(of: copy) == "theirs" && trashed.isEmpty)
    }

    @Test func aCopyTheUserMovedOutIsTheirs() async throws {
        let store = open()
        await store.add([try file("a.txt")])
        let kept = root.appendingPathComponent("kept.txt")
        try fm.moveItem(at: store.items[0].url, to: kept)
        await store.refresh()
        #expect(store.items[0].url.resolvingSymlinksInPath() == kept)
        store.remove([store.items[0].id])
        store.cleanUp(olderThan: 0)
        #expect(contents(of: kept) == "hello" && trashed.isEmpty)
    }

    @Test func undoPutsItemsBackInPlaceAndKeepsTheirFiles() async throws {
        let store = open()
        await store.add([try file("a.txt"), try file("b.txt"), try file("c.txt")])
        let before = store.items
        store.remove([before[0].id, before[2].id])
        #expect(store.items == [before[1]])
        store.undoRemove()
        store.cleanUp(olderThan: 0)
        #expect(store.items == before && !store.canUndoRemove)
        #expect(visible(nest) == ["a.txt", "b.txt", "c.txt"])
    }

    @Test func cannotUndoWhatIsAlreadyInTheTrash() async throws {
        let store = open()
        await store.add([try file("a.txt")])
        store.remove([store.items[0].id])
        store.cleanUp(olderThan: 0)
        #expect(!store.canUndoRemove)
    }

    @Test func leavesNothingHalfFinishedBehind() async throws {
        let store = open()
        try await store.add(data: Data("note".utf8), named: "Note.txt")
        await store.add([try file("a.txt")])
        #expect(visible(nest) == ["Note.txt", "a.txt"])
        #expect(try fm.contentsOfDirectory(atPath: nest.appendingPathComponent(".incoming").path).isEmpty)
        #expect(!store.isCopying)
    }

    @Test func marksDeletedFilesAndCanAddThemAgain() async throws {
        let store = open(), a = try file("a.txt")
        await store.add([a])
        try fm.removeItem(at: store.items[0].url)
        await store.refresh()
        #expect(!store.items[0].isAvailable)
        let again = await store.add([a])
        #expect(again.added.count == 1)
    }

    @Test func readsTheListFromVersionOne() async throws {
        let a = try file("a.txt")
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("[{\"id\":\"\(UUID().uuidString)\",\"path\":\"\(a.path)\"}]".utf8)
            .write(to: support.appendingPathComponent("shelf.json"))
        let store = open()
        #expect(store.items.map(\.path) == [a.path])
        store.remove([store.items[0].id])
        store.cleanUp(olderThan: 0)
        #expect(contents(of: a) == "hello") // an original, so never cleaned up
    }

    @Test func unreadableStateIsKeptNotOverwritten() throws {
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: support.appendingPathComponent("shelf.json"))
        #expect(open().items.isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: support.path).contains { $0.contains("unreadable") })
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

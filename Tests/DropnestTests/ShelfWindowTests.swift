import AppKit
import Testing
@testable import Dropnest
@testable import DropnestCore

/// Exercises the real window without putting it on screen or touching the user's clipboard.
/// Set DROPNEST_SNAPSHOTS to a folder to save pictures of it.
@MainActor @Suite(.serialized)
struct ShelfWindowTests {
    let root: URL
    let store: ShelfStore
    let shelf: ShelfViewController
    let panel: ShelfPanel
    let pasteboard = NSPasteboard.withUniqueName()

    init() throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("dropnest-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = ShelfStore(directory: root.appendingPathComponent("shelf"), ephemeralRoots: [])
        shelf = ShelfViewController(store: store)
        panel = ShelfPanel(content: shelf)
        store.onChange = { [shelf] in shelf.reload(animated: false) }
    }

    func files(_ names: String...) throws -> [URL] {
        try names.map {
            let url = root.appendingPathComponent($0)
            try Data("hello".utf8).write(to: url)
            return url
        }
    }

    func all<T: NSView>(_ type: T.Type, in view: NSView? = nil) -> [T] {
        let view = view ?? panel.contentView!
        return (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) }
    }

    var collection: ShelfCollectionView { all(ShelfCollectionView.self)[0] }

    func snapshot(_ name: String, _ appearance: NSAppearance.Name) throws {
        panel.appearance = NSAppearance(named: appearance)
        let view = panel.contentView!.superview! // with the title bar
        view.layoutSubtreeIfNeeded()
        guard let folder = ProcessInfo.processInfo.environment["DROPNEST_SNAPSHOTS"],
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    @Test func droppedFilesAppearWithSpokenLabels() async throws {
        try snapshot("empty", .aqua)
        pasteboard.writeObjects(try files("Report.txt", "Budget.csv", "A rather long file name for a shelf.txt") as [NSURL])
        #expect(shelf.read(pasteboard))
        #expect(store.items.count == 3)
        panel.contentView!.layoutSubtreeIfNeeded()
        let labels = all(ShelfItemCell.CellView.self).compactMap { $0.accessibilityLabel() }
        #expect(labels.count == 3 && labels.contains { $0.hasPrefix("Report") && $0.contains("5 bytes") })
        try await Task.sleep(for: .seconds(1)) // thumbnails arrive later; only matters for the pictures
        let cells = all(ShelfItemCell.CellView.self)
        collection.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
        cells.first { $0.item?.name.hasPrefix("Budget") == true }?.isHovered = true
        try snapshot("items-light", .aqua)
        try snapshot("items-dark", .darkAqua)
        try snapshot("items-light", .aqua)
    }

    @Test func windowGrowsWithItsContentsAndKeepsItsTopEdge() async throws {
        let top = panel.frame.maxY, empty = panel.frame.height
        shelf.add(try files("1.txt", "2.txt", "3.txt"))
        #expect(panel.frame.height == empty)
        shelf.add(try files("4.txt"))
        let twoRows = panel.frame.height
        #expect(twoRows > empty && panel.frame.maxY == top)
        shelf.add(try files("5.txt", "6.txt", "7.txt", "8.txt", "9.txt"))
        let threeRows = panel.frame.height
        #expect(threeRows > twoRows)
        panel.contentView!.layoutSubtreeIfNeeded()
        // Everything fits without scrolling…
        #expect(collection.frame.height <= collection.enclosingScrollView!.contentSize.height)
        try await Task.sleep(for: .seconds(1))
        try snapshot("three-rows", .aqua)
        // …until there's too much, and then the window stops growing.
        shelf.add(try files("10.txt"))
        let full = panel.frame.height
        shelf.add(try files("11.txt", "12.txt", "13.txt", "14.txt", "15.txt", "16.txt"))
        #expect(panel.frame.height == full && full < threeRows + ShelfItemCell.size.height)
        try await Task.sleep(for: .seconds(1))
        try snapshot("scrolling", .darkAqua)
        shelf.clearShelf(nil)
        #expect(panel.frame.height == empty && panel.frame.maxY == top)
        try snapshot("cleared", .aqua)
    }

    /// With a mouse attached, macOS shows permanent scroll bars that take up width.
    @Test(arguments: [false, true]) func threeRowsFitWithEitherKindOfScrollBar(permanent: Bool) throws {
        let scroll = collection.enclosingScrollView!
        scroll.scrollerStyle = permanent ? .legacy : .overlay
        shelf.add(try files("1.txt", "2.txt", "3.txt", "4.txt", "5.txt", "6.txt"))
        for width in stride(from: CGFloat(300), through: 720, by: 10) {
            panel.setFrame(NSRect(x: 0, y: 0, width: width, height: panel.frame.height), display: false)
            shelf.fitWindow(animated: false)
            panel.contentView!.layoutSubtreeIfNeeded()
            collection.layoutSubtreeIfNeeded()
            #expect(collection.frame.height <= scroll.contentSize.height, "at width \(width)")
        }
    }

    @Test func removeButtonTakesOffOnlyThatItem() throws {
        shelf.add(try files("a.txt", "b.txt"))
        let before = store.items
        panel.contentView!.layoutSubtreeIfNeeded()
        let cell = try #require(all(ShelfItemCell.CellView.self).first { $0.item?.id == before[0].id })
        #expect(cell.removeButton.isHidden)
        cell.isHovered = true
        #expect(!cell.removeButton.isHidden)
        cell.removeButton.performClick(nil)
        #expect(store.items == [before[1]])
    }

    @Test func moreButtonCanBeClicked() throws {
        let frame = panel.contentView!.superview!
        frame.layoutSubtreeIfNeeded()
        let more = try #require(all(FirstClickButton.self, in: frame).first { $0.accessibilityLabel() == "More" })
        let center = more.convert(NSPoint(x: more.bounds.midX, y: more.bounds.midY), to: nil)
        #expect(frame.hitTest(center) === more)
    }

    @Test func allItemsHandleIsOnlyAsWideAsItsLabel() throws {
        shelf.add(try files("a.txt", "b.txt"))
        panel.contentView!.layoutSubtreeIfNeeded()
        #expect(all(DragAllView.self)[0].frame.width < 140)
    }

    @Test func darkModeColorsAreLight() throws {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        defer { NSApp.appearance = nil }
        let darkShelf = ShelfViewController(store: store)
        let darkPanel = ShelfPanel(content: darkShelf)
        darkShelf.add(try files("a.txt"))
        for label in all(NSTextField.self, in: darkPanel.contentView!) where !label.stringValue.isEmpty {
            label.effectiveAppearance.performAsCurrentDrawingAppearance {
                // Secondary text on a translucent window is a mid-gray that macOS blends itself.
                let color = label.textColor?.usingColorSpace(.sRGB)
                #expect(label.textColor == .secondaryLabelColor || (color?.brightnessComponent ?? 0) > 0.8,
                        "\(label.stringValue)")
            }
        }
    }

    @Test func textLinksAndImagesBecomeFiles() throws {
        pasteboard.setString("Buy milk\nand bread", forType: .string)
        #expect(shelf.read(pasteboard))
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(string: "https://example.com/page")! as NSURL])
        #expect(shelf.read(pasteboard))
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(size: NSSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }])
        #expect(shelf.read(pasteboard))
        let names = store.items.map(\.url.lastPathComponent)
        #expect(names.count == 3 && names[0] == "Buy milk.txt" && names[1] == "example.com.webloc" && names[2].hasSuffix(".png"))
        #expect(try String(contentsOf: store.items[0].url, encoding: .utf8) == "Buy milk\nand bread")
    }

    @Test func emptyPasteboardIsRefused() { #expect(!shelf.read(pasteboard)) }

    @Test func draggingOutOffersTheFileItself() async throws {
        let urls = try files("a.txt", "b.txt")
        shelf.add(urls)
        let first = IndexPath(item: 0, section: 0)
        #expect(shelf.collectionView(collection, pasteboardWriterForItemAt: first) as? URL == store.items[0].url)
        try FileManager.default.removeItem(at: urls[0])
        await store.refresh()
        #expect(shelf.collectionView(collection, pasteboardWriterForItemAt: first) == nil)
    }

    @Test func removeSelectsTheNextItemAndUndoRestores() throws {
        shelf.add(try files("a.txt", "b.txt", "c.txt"))
        let before = store.items
        collection.selectionIndexPaths = [IndexPath(item: 1, section: 0)]
        shelf.removeItems(nil)
        #expect(store.items == [before[0], before[2]])
        #expect(collection.selectionIndexPaths == [IndexPath(item: 1, section: 0)])
        shelf.undoRemoval(nil)
        #expect(store.items == before)
        shelf.clearShelf(nil)
        #expect(store.items.isEmpty)
        shelf.undoRemoval(nil)
        #expect(store.items == before)
    }

    @Test func standardShortcutIsDescribedForEveryone() {
        #expect(KeyCombo.standard.display == "⌃⌘H" && KeyCombo.standard.spoken == "Control Command H")
    }
}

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
        store = ShelfStore(directory: root.appendingPathComponent("shelf"), filesDirectory: root.appendingPathComponent("Dropnest"),
                           trash: { try FileManager.default.removeItem(at: $0) })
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
        await shelf.arrival?.value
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
        await shelf.add(try files("1.txt", "2.txt", "3.txt")).value
        #expect(panel.frame.height == empty)
        await shelf.add(try files("4.txt")).value
        let twoRows = panel.frame.height
        #expect(twoRows > empty && panel.frame.maxY == top)
        await shelf.add(try files("5.txt", "6.txt", "7.txt", "8.txt", "9.txt")).value
        let threeRows = panel.frame.height
        #expect(threeRows > twoRows)
        panel.contentView!.layoutSubtreeIfNeeded()
        // Everything fits without scrolling…
        #expect(collection.frame.height <= collection.enclosingScrollView!.contentSize.height)
        try await Task.sleep(for: .seconds(1))
        try snapshot("three-rows", .aqua)
        // …until there's too much, and then the window stops growing.
        await shelf.add(try files("10.txt")).value
        let full = panel.frame.height
        await shelf.add(try files("11.txt", "12.txt", "13.txt", "14.txt", "15.txt", "16.txt")).value
        #expect(panel.frame.height == full && full < threeRows + ShelfItemCell.size.height)
        try await Task.sleep(for: .seconds(1))
        try snapshot("scrolling", .darkAqua)
        shelf.clearShelf(nil)
        #expect(panel.frame.height == empty && panel.frame.maxY == top)
        try snapshot("cleared", .aqua)
    }

    /// With a mouse attached, macOS shows permanent scroll bars that take up width.
    @Test(arguments: [false, true]) func threeRowsFitWithEitherKindOfScrollBar(permanent: Bool) async throws {
        let scroll = collection.enclosingScrollView!
        scroll.scrollerStyle = permanent ? .legacy : .overlay
        await shelf.add(try files("1.txt", "2.txt", "3.txt", "4.txt", "5.txt", "6.txt")).value
        for width in stride(from: CGFloat(300), through: 720, by: 10) {
            panel.setFrame(NSRect(x: 0, y: 0, width: width, height: panel.frame.height), display: false)
            shelf.fitWindow(animated: false)
            panel.contentView!.layoutSubtreeIfNeeded()
            collection.layoutSubtreeIfNeeded()
            #expect(collection.frame.height <= scroll.contentSize.height, "at width \(width)")
        }
    }

    @Test func removeButtonTakesOffOnlyThatItem() async throws {
        await shelf.add(try files("a.txt", "b.txt")).value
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

    @Test func allItemsHandleIsOnlyAsWideAsItsLabel() async throws {
        await shelf.add(try files("a.txt", "b.txt")).value
        panel.contentView!.layoutSubtreeIfNeeded()
        #expect(all(DragAllView.self)[0].frame.width < 140)
    }

    @Test func darkModeColorsAreLight() async throws {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        defer { NSApp.appearance = nil }
        let darkShelf = ShelfViewController(store: store)
        let darkPanel = ShelfPanel(content: darkShelf)
        await darkShelf.add(try files("a.txt")).value
        for label in all(NSTextField.self, in: darkPanel.contentView!) where !label.stringValue.isEmpty {
            label.effectiveAppearance.performAsCurrentDrawingAppearance {
                // Secondary text on a translucent window is a mid-gray that macOS blends itself.
                let color = label.textColor?.usingColorSpace(.sRGB)
                #expect(label.textColor == .secondaryLabelColor || (color?.brightnessComponent ?? 0) > 0.8,
                        "\(label.stringValue)")
            }
        }
    }

    @Test func textLinksAndImagesBecomeFiles() async throws {
        pasteboard.setString("Buy milk\nand bread", forType: .string)
        #expect(shelf.read(pasteboard))
        await shelf.arrival?.value
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(string: "https://example.com/page")! as NSURL])
        #expect(shelf.read(pasteboard))
        await shelf.arrival?.value
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(size: NSSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }])
        #expect(shelf.read(pasteboard))
        await shelf.arrival?.value
        let names = store.items.map(\.url.lastPathComponent)
        #expect(names.count == 3 && names[0] == "Buy milk.txt" && names[1] == "example.com.webloc" && names[2].hasSuffix(".png"))
        #expect(try String(contentsOf: store.items[0].url, encoding: .utf8) == "Buy milk\nand bread")
    }

    @Test func lightsUpWhileAFileIsBeingDragged() throws {
        func outline() -> NSView { panel.contentView!.subviews.last! }
        #expect(outline().isHidden)
        shelf.setDragInProgress(true)
        #expect(!outline().isHidden)
        try snapshot("drag-started", .aqua)
        shelf.setDragInProgress(false)
        #expect(outline().isHidden)
    }

    @Test func menuBarIsRecognisedOnAnyScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1470, height: 956), visible = NSRect(x: 0, y: 60, width: 1470, height: 863)
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSRect? { DragMonitor.menuBarArea(under: NSPoint(x: x, y: y), screen: screen, visible: visible) }
        #expect(hit(700, 956) != nil && hit(700, 940) != nil && hit(700, 925) != nil)
        #expect(hit(700, 900) == nil && hit(700, 100) == nil)
        #expect(hit(1600, 940) == nil && hit(700, 1200) == nil)
        // Hidden menu bar, and a second screen above the first.
        let above = NSRect(x: 0, y: 956, width: 1920, height: 1080)
        #expect(DragMonitor.menuBarArea(under: NSPoint(x: 50, y: 2030), screen: above, visible: above) != nil)
        #expect(DragMonitor.menuBarArea(under: NSPoint(x: 50, y: 960), screen: above, visible: above) == nil)
    }

    @Test func itemsLeaveTheShelfOnlyAfterASuccessfulDrag() async throws {
        await shelf.add(try files("a.txt", "b.txt")).value
        let handle = all(DragAllView.self)[0]
        handle.onDragEnded?([])
        #expect(store.items.count == 2)
        handle.onDragEnded?(.copy)
        #expect(store.items.isEmpty)
        // The files stay behind, since the other app may still be reading them.
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Dropnest/a.txt").path))
        shelf.undoRemoval(nil)
        #expect(store.items.count == 2)
    }

    @Test func emptyPasteboardIsRefused() { #expect(!shelf.read(pasteboard)) }

    @Test func draggingOutOffersTheFileItself() async throws {
        await shelf.add(try files("a.txt", "b.txt")).value
        let first = IndexPath(item: 0, section: 0)
        #expect(shelf.collectionView(collection, pasteboardWriterForItemAt: first) as? URL == store.items[0].url)
        try FileManager.default.removeItem(at: store.items[0].url)
        await store.refresh()
        #expect(shelf.collectionView(collection, pasteboardWriterForItemAt: first) == nil)
    }

    @Test func removeSelectsTheNextItemAndUndoRestores() async throws {
        await shelf.add(try files("a.txt", "b.txt", "c.txt")).value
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

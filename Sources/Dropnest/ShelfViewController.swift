import AppKit
import DropnestCore
import Quartz

/// What's inside the shelf window, and everything that can be done with it.
final class ShelfViewController: NSViewController, NSCollectionViewDelegate, NSWindowDelegate,
                                 NSMenuItemValidation, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private let store: ShelfStore
    private let collection = ShelfCollectionView()
    private let scroll = NSScrollView()
    private lazy var emptyView = EmptyShelfView(target: self, action: #selector(addFiles(_:)))
    private let dragAll = DragAllView()
    private let toast = ToastView()
    private lazy var toastAboveFooter = toast.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -6)
    private lazy var toastAtBottom = toast.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -3)
    private let footer = NSStackView()
    private var source: NSCollectionViewDiffableDataSource<Int, UUID>!
    private var draggedIDs: Set<UUID> = []
    var moreMenu: NSMenu?
    /// The drag that had the shelf's attention is over.
    var onDragEnded: (() -> Void)?
    /// What is being brought in at the moment.
    private(set) var arrival: Task<Void, Never>?

    private var panel: ShelfPanel? { view.window as? ShelfPanel }

    init(store: ShelfStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    override func loadView() {
        let root = ShelfRootView()
        root.material = .popover
        root.state = .active
        root.drop.onDrop = { [weak self] in self?.read($0) ?? false }
        root.drop.onDragEnded = { [weak self] in self?.onDragEnded?() }
        root.onMouseEntered = { [weak self] in self?.refresh() }
        view = root

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = ShelfItemCell.size
        layout.minimumInteritemSpacing = Self.columnSpacing
        layout.minimumLineSpacing = Self.rowSpacing
        layout.sectionInset = NSEdgeInsets(top: 0, left: Self.margin, bottom: Self.rowSpacing, right: Self.margin)
        collection.collectionViewLayout = layout
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.allowsEmptySelection = true
        collection.backgroundColors = [.clear]
        collection.delegate = self
        collection.register(ShelfItemCell.self, forItemWithIdentifier: ShelfItemCell.identifier)
        // Files always leave as copies. Without this, Finder would move them within the same disk.
        collection.setDraggingSourceOperationMask(.copy, forLocal: false)
        collection.setDraggingSourceOperationMask([], forLocal: true)
        collection.setAccessibilityLabel("Shelf")
        collection.menu = itemMenu()
        collection.onPreview = { [weak self] in self?.quickLook(nil) }
        collection.onOpen = { [weak self] in self?.openItems(nil) }
        collection.onDelete = { [weak self] in self?.removeItems(nil) }

        source = .init(collectionView: collection) { [weak self] collection, path, id in
            let cell = collection.makeItem(withIdentifier: ShelfItemCell.identifier, for: path)
            self?.configure(cell, id)
            return cell
        }

        scroll.documentView = collection
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        dragAll.urls = { [weak self] in self?.store.items.filter(\.isAvailable).map(\.url) ?? [] }
        dragAll.onClick = { [weak self] in
            self?.collection.selectAll(nil)
            self?.focusItems()
        }
        dragAll.onDragEnded = { [weak self] operation in
            guard let self else { return }
            self.finishDrag(of: Set(self.store.items.filter(\.isAvailable).map(\.id)), operation)
        }
        let clear = FirstClickButton(title: "Clear", target: self, action: #selector(clearShelf(_:)))
        clear.bezelStyle = .rounded
        clear.controlSize = .small
        clear.toolTip = "Take everything off the shelf. Your original files are not touched."
        clear.setAccessibilityLabel("Clear shelf")
        clear.setAccessibilityHelp(clear.toolTip)
        footer.setViews([dragAll], in: .leading)
        footer.setViews([clear], in: .trailing)

        let line = NSBox()
        line.boxType = .separator
        footer.addSubview(line)
        line.translatesAutoresizingMaskIntoConstraints = false

        for child in [scroll, emptyView, footer, toast] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.drop.addSubview(child)
        }
        let box = root.drop
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: box.topAnchor, constant: Self.headerHeight),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor),
            emptyView.topAnchor.constraint(equalTo: box.topAnchor, constant: Self.headerHeight),
            emptyView.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            emptyView.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            emptyView.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
            footer.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: Self.footerHeight),
            line.topAnchor.constraint(equalTo: footer.topAnchor),
            line.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            toast.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            toast.widthAnchor.constraint(lessThanOrEqualTo: box.widthAnchor, constant: -24),
        ])
        reload(animated: false)
    }

    // MARK: Size

    private static let headerHeight: CGFloat = 32
    private static let footerHeight: CGFloat = 40
    private static let margin: CGFloat = 10
    private static let rowSpacing: CGFloat = 6
    private static let columnSpacing: CGFloat = 4
    private static let maxRows = 3

    /// Just tall enough for the rows there are. Beyond three, part of the next row shows so it's
    /// clear there is more to scroll to.
    static func height(forItems count: Int, width: CGFloat) -> CGFloat {
        let cell = ShelfItemCell.size
        let columns = max(1, Int((width - 2 * margin + columnSpacing) / (cell.width + columnSpacing)))
        let rows = max(1, (count + columns - 1) / columns) // an empty shelf is as tall as one row
        let shown = CGFloat(min(rows, maxRows))
        let peek: CGFloat = rows > maxRows ? 34 : 0
        return headerHeight + shown * (cell.height + rowSpacing) + peek + footerHeight
    }

    func fitWindow(animated: Bool) {
        guard let panel else { return }
        // Permanent scroll bars (the default with a mouse) take width away from the items. Always
        // allow for one: if it turns out not to be needed, the items only get more room.
        let scrollBar = scroll.scrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let height = Self.height(forItems: store.items.count, width: panel.frame.width - scrollBar)
        panel.fit(height: height, animated: animated)
    }

    // MARK: Showing items

    func reload(animated: Bool = true) {
        guard isViewLoaded else { return }
        let selected = selectedIDs
        var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
        snapshot.appendSections([0])
        snapshot.appendItems(store.items.map(\.id))
        let animate = animated && view.window?.isVisible == true
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        source.apply(snapshot, animatingDifferences: animate)
        select(selected)
        for case let cell as ShelfItemCell in collection.visibleItems() {
            if let path = collection.indexPath(for: cell), let id = source.itemIdentifier(for: path) { configure(cell, id) }
        }
        emptyView.isHidden = !store.items.isEmpty
        emptyView.updateHint()
        scroll.isHidden = store.items.isEmpty
        footer.isHidden = store.items.isEmpty
        // With no footer to clear, sit at the very bottom, out of the way of the empty shelf's text.
        NSLayoutConstraint.deactivate([toastAboveFooter, toastAtBottom])
        (store.items.isEmpty ? toastAtBottom : toastAboveFooter).isActive = true
        dragAll.count = store.items.count
        fitWindow(animated: animated)
    }

    private func configure(_ cell: NSCollectionViewItem, _ id: UUID) {
        guard let cell = cell as? ShelfItemCell, let item = store.items.first(where: { $0.id == id }) else { return }
        let actions: [(String, Selector)] = [
            ("Open", #selector(openItems(_:))), ("Quick Look", #selector(quickLook(_:))),
            ("Copy", #selector(copy(_:))), ("Copy to Folder", #selector(copyToFolder(_:))),
            ("Move to Folder", #selector(moveToFolder(_:))), ("Show in Finder", #selector(showInFinder(_:))),
            ("Remove from Shelf", #selector(removeItems(_:))),
        ]
        cell.show(item, actions: actions.map { name, selector in
            NSAccessibilityCustomAction(name: name) { [weak self] in
                self?.select([id])
                self?.perform(selector, with: nil)
                return true
            }
        }, onSelect: { [weak self] in self?.select([id]) },
           onRemove: { [weak self] in
            self?.store.remove([id])
            self?.say("Removed 1 item", visibly: false)
        })
    }

    private var selectedIDs: Set<UUID> {
        Set(collection.selectionIndexPaths.compactMap { source.itemIdentifier(for: $0) })
    }

    private var selectedItems: [ShelfItem] {
        let ids = selectedIDs
        return store.items.filter { ids.contains($0.id) }
    }

    private var usableSelection: [ShelfItem] { selectedItems.filter(\.isAvailable) }

    private func select(_ ids: Set<UUID>) {
        collection.selectionIndexPaths = Set(store.items.indices.filter { ids.contains(store.items[$0].id) }
            .map { IndexPath(item: $0, section: 0) })
    }

    private func focusItems() { view.window?.makeFirstResponder(collection) }

    /// Makes the keyboard useful straight away.
    func prepareForKeyboard() {
        focusItems()
        if selectedIDs.isEmpty, let first = store.items.first { select([first.id]) }
    }

    func refresh() { Task { await store.refresh() } }

    /// Reads a short note out to VoiceOver users and shows it in the window, unless what happened
    /// is plain to see anyway.
    func say(_ text: String, isError: Bool = false, visibly: Bool = true) {
        if visibly { toast.show(text, isError: isError) }
        NSAccessibility.post(element: view.window ?? NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    // MARK: Putting things in

    /// Lights up the drop area while a file is being dragged, before it even gets here.
    func setDragInProgress(_ dragging: Bool) { (view as? ShelfRootView)?.isInviting = dragging }

    @discardableResult
    func read(_ pasteboard: NSPasteboard) -> Bool {
        guard let task = DropReader(store: store, completion: { [weak self] in self?.report($0) }).read(pasteboard)
        else { return false }
        track(task)
        return true
    }

    @discardableResult
    func add(_ urls: [URL]) -> Task<Void, Never> {
        let task = Task { report(await store.add(urls)) }
        track(task)
        return task
    }

    private func track(_ task: Task<Void, Never>) {
        panel?.keepOpen()
        arrival = task
        // Copies on the same disk are instant; say something only when it takes a while.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if let self, self.store.isCopying { self.toast.showProgress("Copying…") }
        }
    }

    private func report(_ result: ShelfStore.AddResult) {
        if !store.isCopying { toast.hide() }
        // Point out what was already here; new arrivals speak for themselves.
        select(Set(result.added.isEmpty ? result.alreadyHeld : []))
        if !result.failed.isEmpty {
            say("Couldn’t add \(result.failed.formatted(.list(type: .and)))", isError: true)
        } else if result.added.isEmpty {
            say(result.alreadyHeld.count == 1 ? "Already on the shelf" : "Those are already on the shelf")
        } else {
            say("Added \(count(result.added.count))", visibly: false)
        }
    }

    private func count(_ number: Int) -> String { number == 1 ? "1 item" : "\(number) items" }

    @objc func addFiles(_ sender: Any?) {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.allowsMultipleSelection = true
        open.prompt = "Add"
        open.message = "Choose files or folders to put on the shelf"
        NSApp.activate(ignoringOtherApps: true)
        if open.runModal() == .OK { add(open.urls) }
    }

    @objc func paste(_ sender: Any?) {
        if !read(.general) { say("There’s nothing on the clipboard to add") }
    }

    // MARK: Taking things out

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool { true }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let item = store.items[indexPath.item]
        return item.isAvailable ? item.url as NSURL : nil
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        draggedIDs = Set(indexPaths.map { store.items[$0.item] }.filter(\.isAvailable).map(\.id))
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        finishDrag(of: draggedIDs, operation)
        draggedIDs = []
    }

    private func finishDrag(of ids: Set<UUID>, _ operation: NSDragOperation) {
        if !operation.isEmpty, Preferences.removeAfterDraggingOut { store.remove(ids) }
    }

    @objc func copy(_ sender: Any?) {
        let urls = usableSelection.map { $0.url as NSURL }
        guard !urls.isEmpty else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls)
        say("Copied \(count(urls.count)). Paste wherever you need \(urls.count == 1 ? "it" : "them").")
    }

    @objc func copyToFolder(_ sender: Any?) { transfer(.copy) }
    @objc func moveToFolder(_ sender: Any?) { transfer(.move) }

    private func transfer(_ mode: FileTransfer.Mode) {
        let items = usableSelection
        guard !items.isEmpty else { return NSSound.beep() }
        let verb = mode == .copy ? "Copy" : "Move"
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.canCreateDirectories = true
        chooser.prompt = verb
        chooser.message = "\(verb) \(count(items.count)) to:"
        NSApp.activate(ignoringOtherApps: true)
        guard chooser.runModal() == .OK, let folder = chooser.url else { return }
        say(mode == .copy ? "Copying…" : "Moving…")
        Task {
            let outcome = await Task.detached { FileTransfer.run(mode, items.map(\.url), to: folder) }.value
            if mode == .move {
                let moved = Set(outcome.succeeded)
                store.forget(Set(items.filter { moved.contains($0.url) }.map(\.id)))
            }
            if let failure = outcome.failures.first {
                let others = outcome.failures.count - 1
                say("Couldn’t \(verb.lowercased()) \(failure.name)\(others > 0 ? " and \(others) more" : ""). \(failure.reason)", isError: true)
            } else {
                say("\(mode == .copy ? "Copied" : "Moved") \(count(items.count)) to \(FileManager.default.displayName(atPath: folder.path))")
            }
        }
    }

    // MARK: Other actions

    @objc func showFilesFolder(_ sender: Any?) { NSWorkspace.shared.open(store.filesDirectory) }

    @objc func openItems(_ sender: Any?) { usableSelection.forEach { NSWorkspace.shared.open($0.url) } }
    @objc func showInFinder(_ sender: Any?) { NSWorkspace.shared.activateFileViewerSelecting(usableSelection.map(\.url)) }

    @objc func removeItems(_ sender: Any?) {
        let ids = selectedIDs
        guard let first = store.items.firstIndex(where: { ids.contains($0.id) }) else { return NSSound.beep() }
        store.remove(ids)
        if !store.items.isEmpty { select([store.items[min(first, store.items.count - 1)].id]) }
        say("Removed \(count(ids.count))", visibly: false)
    }

    @objc func clearShelf(_ sender: Any?) {
        let number = store.items.count
        guard number > 0 else { return }
        store.remove(Set(store.items.map(\.id)))
        say("Cleared \(count(number)). Press ⌘Z to undo.")
    }

    @objc func undoRemoval(_ sender: Any?) {
        let restored = store.undoRemove()
        select(Set(restored))
        if !restored.isEmpty { say("Put back \(count(restored.count))") }
    }

    /// Lives in the title bar, where macOS expects window controls.
    func makeMoreButton() -> NSTitlebarAccessoryViewController {
        let more = FirstClickButton()
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More")
        more.target = self
        more.action = #selector(showMoreMenu(_:))
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.toolTip = "More"
        more.setAccessibilityLabel("More")
        more.frame = NSRect(x: 0, y: 0, width: 34, height: 28)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = more
        accessory.layoutAttribute = .right
        return accessory
    }

    @objc private func showMoreMenu(_ sender: NSButton) {
        moreMenu?.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    func itemMenu() -> NSMenu {
        let menu = NSMenu(title: "Item")
        func add(_ title: String, _ symbol: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
            menu.addItem(item)
        }
        add("Open", "arrow.up.forward.app", #selector(openItems(_:)), "\r", [])
        add("Quick Look", "eye", #selector(quickLook(_:)), " ", [])
        add("Show in Finder", "folder", #selector(showInFinder(_:)), "r")
        menu.addItem(.separator())
        add("Copy", "doc.on.doc", #selector(copy(_:)), "c")
        add("Copy to Folder…", "plus.square.on.square", #selector(copyToFolder(_:)), "c", [.command, .shift])
        add("Move to Folder…", "arrow.right.square", #selector(moveToFolder(_:)), "m", [.command, .shift])
        menu.addItem(.separator())
        add("Remove from Shelf", "xmark.circle", #selector(removeItems(_:)), "\u{8}", [])
        return menu
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(removeItems(_:)): return !selectedIDs.isEmpty
        case #selector(clearShelf(_:)): return !store.items.isEmpty
        case #selector(undoRemoval(_:)): return store.canUndoRemove
        case #selector(addFiles(_:)), #selector(paste(_:)), #selector(showFilesFolder(_:)): return true
        default: return !usableSelection.isEmpty
        }
    }

    // MARK: Quick Look

    @objc func quickLook(_ sender: Any?) {
        guard let preview = QLPreviewPanel.shared() else { return }
        if preview.isVisible { return preview.orderOut(nil) }
        guard !usableSelection.isEmpty else { return NSSound.beep() }
        NSApp.activate(ignoringOtherApps: true)
        preview.makeKeyAndOrderFront(nil)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { usableSelection.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let items = usableSelection
        return items.indices.contains(index) ? items[index].url as NSURL : nil
    }

    // MARK: Window

    func windowDidBecomeKey(_ notification: Notification) { refresh() }
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel else { return }
        UserDefaults.standard.set(Double(panel.frame.width), forKey: "shelfWidth")
        fitWindow(animated: true) // a different width can mean a different number of rows
    }
}

/// Window background, drop target and drop highlight.
private final class ShelfRootView: NSVisualEffectView {
    let drop = DropView()
    private let outline = OutlineView()
    /// A file is being dragged somewhere on screen.
    var isInviting = false { didSet { updateOutline() } }
    /// …and it's over the shelf right now.
    private var isHovered = false { didSet { updateOutline() } }
    var onMouseEntered: (() -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 340, height: 176))
        for child in [drop, outline] as [NSView] {
            child.frame = bounds
            child.autoresizingMask = [.width, .height]
            addSubview(child)
        }
        outline.isHidden = true
        drop.acceptDrops()
        drop.onHover = { [weak self] in self?.isHovered = $0 }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { onMouseEntered?() }

    private func updateOutline() {
        outline.isHidden = !isInviting && !isHovered
        outline.isStrong = isHovered
    }

    private final class OutlineView: NSView {
        var isStrong = false { didSet { needsDisplay = true } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 7, dy: 7), xRadius: 14, yRadius: 14)
            NSColor.controlAccentColor.withAlphaComponent(isStrong ? 0.28 : 0.12).setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = isStrong ? 4 : 2.5
            path.stroke()
        }
    }
}

final class ShelfCollectionView: NSCollectionView {
    var onPreview: (() -> Void)?
    var onOpen: (() -> Void)?
    var onDelete: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: onPreview?()
        case 36, 76: onOpen?()
        case 51, 117: onDelete?()
        case 53: window?.cancelOperation(nil)
        default: super.keyDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, indexPathForItem(at: point) != nil { onOpen?() }
    }

    /// Right-clicking something outside the selection selects it first, as Finder does.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        if !selectionIndexPaths.contains(path) { selectionIndexPaths = [path] }
        window?.makeKey()
        return super.menu(for: event)
    }
}

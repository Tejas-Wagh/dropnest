import AppKit
import DropnestCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: ShelfStore!
    private var shelf: ShelfViewController!
    private var panel: ShelfPanel!
    private var statusItem: NSStatusItem!
    private let dragMonitor = DragMonitor()
    private lazy var settings = SettingsWindowController()

    func applicationWillFinishLaunching(_ notification: Notification) {
        quitIfAlreadyRunning()
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // The home folder itself is open to every app, unlike Desktop, Documents and Downloads, so
        // keeping the files here means macOS has no reason to ask for permission.
        let files = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Dropnest", isDirectory: true)
        store = ShelfStore(directory: support.appendingPathComponent("Dropnest", isDirectory: true), filesDirectory: files)
        shelf = ShelfViewController(store: store)
        panel = ShelfPanel(content: shelf)
        store.onChange = { [weak self] in
            self?.shelf.reload()
            self?.updateStatusIcon()
        }
        store.onError = { [weak self] in self?.shelf.say($0, isError: true) }
        NSApp.mainMenu = mainMenu()
        setUpStatusItem()
        shelf.moreMenu = appMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
        GlobalShortcut.shared.action = { [weak self] in self?.toggleShelf(nil) }
        GlobalShortcut.shared.register(Preferences.shortcut)
        dragMonitor.onDragStarted = { [weak self] in self?.setDragInProgress(true) }
        dragMonitor.onTrigger = { [weak self] in self?.panel.showForDrag() }
        dragMonitor.onMenuBarReached = { [weak self] in self?.showShelf(under: $0) }
        dragMonitor.onDragEnded = { [weak self] in self?.dragEnded() }
        shelf.onDragEnded = { [weak self] in self?.dragEnded() }
        dragMonitor.start()
        cleanUpOldFiles()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.cleanUpOldFiles() }
        }
        shelf.refresh()
        if Preferences.isFirstLaunch() {
            // Give the menu bar a moment to place the icon, so the shelf opens beneath it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.showShelf() }
        }
    }

    /// Two copies would overwrite each other's shelf.
    private func quitIfAlreadyRunning() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
        if !others.isEmpty { exit(0) }
    }

    // MARK: Opening and closing

    private var iconFrame: NSRect? {
        statusItem.button.flatMap { $0.window?.convertToScreen($0.convert($0.bounds, to: nil)) }
    }

    private func showShelf(takingFocus: Bool = true) {
        panel.show(below: iconFrame, takingFocus: takingFocus)
        if takingFocus { shelf.prepareForKeyboard() }
    }

    /// A drag reached the menu bar: open right there, or under our icon if that's close by.
    private func showShelf(under spot: NSRect) {
        let icon = iconFrame.flatMap { abs($0.midX - spot.midX) < 170 && $0.intersects(spot.insetBy(dx: -170, dy: 0)) ? $0 : nil }
        panel.show(below: icon ?? spot, takingFocus: false)
    }

    private var isDragInProgress = false

    private func setDragInProgress(_ dragging: Bool) {
        isDragInProgress = dragging
        shelf.setDragInProgress(dragging)
        updateStatusIcon()
    }

    private func dragEnded() {
        setDragInProgress(false)
        hideIfNothingWasDropped()
    }

    private func cleanUpOldFiles() {
        if let age = Preferences.retention.seconds { store.cleanUp(olderThan: age) }
    }

    @objc private func toggleShelf(_ sender: Any?) {
        if panel.isVisible { panel.close() } else { showShelf() }
    }

    private func hideIfNothingWasDropped() {
        // The mouse-up can reach us just before the drop does.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [panel] in
            if let panel, panel.isTentative { panel.close() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showShelf()
        return false
    }

    // MARK: Files from outside

    func application(_ application: NSApplication, open urls: [URL]) {
        shelf.add(urls)
        showShelf()
    }

    /// Finder ▸ right-click ▸ Services ▸ Add to Dropnest. Named in Info.plist.
    @objc func addToShelf(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        if shelf.read(pasteboard) { showShelf() } else { error.pointee = "Nothing to add." }
    }

    // MARK: Menu bar icon

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let catcher = StatusDropView(frame: button.bounds)
        catcher.autoresizingMask = [.width, .height]
        catcher.onDrop = { [weak self] in self?.shelf.read($0) ?? false }
        catcher.onHover = { [weak self] hovering in
            guard hovering else { return }
            self?.setDragInProgress(true)
            self?.showShelf(takingFocus: false)
        }
        catcher.onDragEnded = { [weak self] in self?.dragEnded() }
        catcher.acceptDrops()
        button.addSubview(catcher)
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let count = store.items.count
        let name = isDragInProgress ? "tray.and.arrow.down.fill" : count == 0 ? "tray" : "tray.full.fill"
        let description = count == 0 ? "Dropnest, empty" : "Dropnest, \(count) item\(count == 1 ? "" : "s")"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: description)
        statusItem.button?.setAccessibilityLabel(description)
        statusItem.button?.toolTip = description
        statusItem.button?.highlight(isDragInProgress)
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = appMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            toggleShelf(nil)
        }
    }

    private final class StatusDropView: DropView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil } // clicks go to the button
    }

    // MARK: Menus

    @objc private func showSettings(_ sender: Any?) { settings.show() }

    @objc private func showAbout(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "", target: AnyObject?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }

    private func appMenu() -> NSMenu {
        let menu = NSMenu()
        menu.items = [
            item("Add Files…", #selector(ShelfViewController.addFiles(_:)), "o", target: shelf),
            item("Paste", #selector(ShelfViewController.paste(_:)), "v", target: shelf),
            item("Undo Remove", #selector(ShelfViewController.undoRemoval(_:)), "z", target: shelf),
            item("Open Dropnest Folder", #selector(ShelfViewController.showFilesFolder(_:)), target: shelf),
            item("Clear Shelf", #selector(ShelfViewController.clearShelf(_:)), target: shelf),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ",", target: self),
            item("About Dropnest", #selector(showAbout(_:)), target: self),
            .separator(),
            item("Quit Dropnest", #selector(NSApplication.terminate(_:)), "q", target: NSApp),
        ]
        return menu
    }

    /// Never visible for a menu bar app, but it is what makes the keyboard shortcuts work.
    private func mainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.items = [
            item("Select All", #selector(NSResponder.selectAll(_:)), "a", target: nil),
            item("Close", #selector(NSWindow.performClose(_:)), "w", target: nil),
        ]
        let shortcuts = shelf.itemMenu()
        // Return, Space and Delete belong to the focused control; the shelf handles them itself.
        for item in shortcuts.items where item.keyEquivalentModifierMask.isEmpty { item.keyEquivalent = "" }
        let main = NSMenu()
        for menu in [appMenu(), edit, shortcuts] {
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }
        return main
    }
}

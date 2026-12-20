import AppKit
import ServiceManagement

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let login = NSButton(checkboxWithTitle: "Open Dropnest when I log in", target: nil, action: nil)
    private let removeAfter = NSButton(checkboxWithTitle: "Take items off the shelf once I drag them out", target: nil, action: nil)
    private let trigger = NSPopUpButton()
    private let retention = NSPopUpButton()
    private let shortcut = ShortcutButton(combo: Preferences.shortcut)

    init() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Dropnest Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        login.target = self
        login.action = #selector(toggleLogin)
        removeAfter.target = self
        removeAfter.action = #selector(toggleRemoveAfter)
        removeAfter.state = Preferences.removeAfterDraggingOut ? .on : .off
        trigger.addItems(withTitles: ShowTrigger.allCases.map(\.title))
        trigger.selectItem(at: ShowTrigger.allCases.firstIndex(of: Preferences.showTrigger) ?? 0)
        trigger.target = self
        trigger.action = #selector(changeTrigger)
        trigger.setAccessibilityLabel("Show the shelf")
        retention.addItems(withTitles: Retention.allCases.map(\.title))
        retention.selectItem(at: Retention.allCases.firstIndex(of: Preferences.retention) ?? 0)
        retention.target = self
        retention.action = #selector(changeRetention)
        retention.setAccessibilityLabel("Keep files in the Dropnest folder after they leave the shelf")
        retention.toolTip = "After that, they go to the Trash. Your originals are never touched."
        shortcut.onChange = { [weak self] in self?.changeShortcut($0) }

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Show the shelf:"), trigger],
            [NSTextField(labelWithString: "Shortcut:"), shortcut],
            [NSTextField(labelWithString: "Dragging out:"), removeAfter],
            [NSTextField(labelWithString: "Keep used files:"), retention],
            [NSTextField(labelWithString: "Startup:"), login],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 14
        grid.columnSpacing = 10
        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            shortcut.widthAnchor.constraint(greaterThanOrEqualToConstant: 130),
        ])
        window.contentView = content
        window.center()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show() {
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { shortcut.stop() }
    func windowDidResignKey(_ notification: Notification) { shortcut.stop() }

    @objc private func changeTrigger() { Preferences.showTrigger = ShowTrigger.allCases[trigger.indexOfSelectedItem] }
    @objc private func changeRetention() { Preferences.retention = Retention.allCases[retention.indexOfSelectedItem] }
    @objc private func toggleRemoveAfter() { Preferences.removeAfterDraggingOut = removeAfter.state == .on }

    private func changeShortcut(_ combo: KeyCombo?) {
        let previous = Preferences.shortcut
        if GlobalShortcut.shared.register(combo) {
            Preferences.shortcut = combo
        } else {
            shortcut.combo = previous
            alert("That shortcut is taken", "Another app is already using \(combo?.display ?? "it"). Try a different one.")
        }
    }

    @objc private func toggleLogin() {
        do {
            if login.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                alert("One more step", "Allow Dropnest under Login Items in System Settings.")
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            alert("Couldn’t change the login setting", error.localizedDescription)
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}

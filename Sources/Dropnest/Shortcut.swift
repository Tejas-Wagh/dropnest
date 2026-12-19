import AppKit
import Carbon.HIToolbox

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt
    /// The key as printed on the user's keyboard when they chose it.
    var key: String

    static let standard = KeyCombo(keyCode: UInt32(kVK_ANSI_H),
                                   modifiers: NSEvent.ModifierFlags([.control, .command]).rawValue, key: "H")

    private var flags: NSEvent.ModifierFlags { .init(rawValue: modifiers) }

    var display: String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + key
    }

    /// Spelled out, because VoiceOver doesn't reliably read the symbols.
    var spoken: String {
        let names: [(NSEvent.ModifierFlags, String)] =
            [(.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command")]
        return (names.filter { flags.contains($0.0) }.map(\.1) + [key]).joined(separator: " ")
    }

    var carbonModifiers: UInt32 {
        var result = 0
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.shift) { result |= shiftKey }
        if flags.contains(.command) { result |= cmdKey }
        return UInt32(result)
    }

    /// nil unless the event could work as a global shortcut without getting in the way of typing.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let functionKeys: [Int: String] = [
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
            kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
            kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
        ]
        let namedKeys: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_LeftArrow: "Left Arrow",
            kVK_RightArrow: "Right Arrow", kVK_UpArrow: "Up Arrow", kVK_DownArrow: "Down Arrow",
        ]
        let code = Int(event.keyCode)
        if let name = functionKeys[code] {
            key = name
        } else {
            guard !flags.isDisjoint(with: [.control, .option, .command]),
                  let name = namedKeys[code] ?? event.charactersIgnoringModifiers?.uppercased(),
                  !name.isEmpty else { return nil }
            key = name
        }
        keyCode = UInt32(event.keyCode)
        modifiers = flags.rawValue
    }

    private init(keyCode: UInt32, modifiers: UInt, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }
}

/// A system-wide shortcut. Uses the Carbon call because it needs no Accessibility permission.
final class GlobalShortcut {
    static let shared = GlobalShortcut()
    var action: (() -> Void)?
    private var reference: EventHotKeyRef?
    private var handlerInstalled = false

    /// Returns false when another app already owns the combination.
    @discardableResult
    func register(_ combo: KeyCombo?) -> Bool {
        installHandler()
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        guard let combo else { return true }
        let id = EventHotKeyID(signature: 0x444E_5354, id: 1) // "DNST"
        return RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, id,
                                   GetApplicationEventTarget(), 0, &reference) == noErr
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { GlobalShortcut.shared.action?() }
            return noErr
        }, 1, &type, nil, nil)
    }
}

/// A button that records the next key combination pressed.
final class ShortcutButton: NSButton {
    var combo: KeyCombo? { didSet { updateTitle() } }
    var onChange: ((KeyCombo?) -> Void)?
    private var monitor: Any?

    convenience init(combo: KeyCombo?) {
        self.init(title: "", target: nil, action: nil)
        bezelStyle = .rounded
        target = self
        action = #selector(toggleRecording)
        toolTip = "Click, then press the new shortcut. Delete turns it off, Escape cancels."
        setAccessibilityHelp(toolTip)
        self.combo = combo
        updateTitle()
    }

    @objc private func toggleRecording() {
        if monitor != nil { return stop() }
        GlobalShortcut.shared.register(nil) // so the current shortcut can be pressed again
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.record(event)
            return nil
        }
        title = "Press a shortcut…"
        setAccessibilityLabel("Press the new shortcut now")
    }

    private func record(_ event: NSEvent) {
        let plain = event.modifierFlags.isDisjoint(with: [.control, .option, .command])
        switch Int(event.keyCode) {
        case kVK_Escape where plain:
            stop()
        case kVK_Delete where plain, kVK_ForwardDelete where plain:
            combo = nil
            onChange?(nil)
            stop()
        default:
            guard let new = KeyCombo(event: event) else { return NSSound.beep() }
            combo = new
            onChange?(new)
            stop()
        }
    }

    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        GlobalShortcut.shared.register(Preferences.shortcut)
        updateTitle()
    }

    private func updateTitle() {
        title = combo?.display ?? "None"
        setAccessibilityLabel("Shortcut to open the shelf: \(combo?.spoken ?? "none")")
    }
}

import AppKit

/// The floating window. It takes keyboard focus without pulling the user out of the app they're in.
final class ShelfPanel: NSPanel {
    /// Set while the panel is only up because of a drag, so it can leave again if nothing is dropped.
    private(set) var isTentative = false

    init(content: ShelfViewController) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 340, height: 176),
                   styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Dropnest"
        titlebarAppearsTransparent = true
        for unused in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { standardWindowButton(unused)?.isHidden = true }
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        animationBehavior = .utilityWindow
        contentViewController = content
        addTitlebarAccessoryViewController(content.makeMoreButton())
        let width = UserDefaults.standard.double(forKey: "shelfWidth")
        setContentSize(NSSize(width: Self.widths.contains(width) ? width : 340, height: 176))
        content.fitWindow(animated: false)
        delegate = content
    }

    private static let widths: ClosedRange<CGFloat> = 300...720

    override var canBecomeKey: Bool { true }

    /// The contents decide the height; the user decides the width. The top edge stays where it is,
    /// unless that would push the bottom off the screen.
    func fit(height: CGFloat, animated: Bool) {
        contentMinSize = NSSize(width: Self.widths.lowerBound, height: height)
        contentMaxSize = NSSize(width: Self.widths.upperBound, height: height)
        guard frame.height != height else { return }
        var target = NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        if isVisible, let area = screen?.visibleFrame { target.origin.y = max(target.minY, area.minY + 8) }
        if animated, isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                animator().setFrame(target, display: true)
            }
        } else {
            setFrame(target, display: true)
        }
    }

    /// While another app is active our menu bar isn't consulted, so ask it ourselves.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        super.performKeyEquivalent(with: event) || (NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    /// Opens next to the pointer, leaving the keyboard and the drag in progress alone.
    func showForDrag() {
        guard !isVisible else { return }
        isTentative = true
        let pointer = NSEvent.mouseLocation
        place(at: NSPoint(x: pointer.x + 40, y: pointer.y - frame.height / 2), on: screen(containing: pointer))
        orderFrontRegardless()
    }

    /// Opens under `anchor`, the menu bar icon or the spot in the menu bar a drag has reached.
    func show(below anchor: NSRect?, takingFocus: Bool) {
        if takingFocus { isTentative = false }
        if !isVisible {
            let pointerScreen = screen(containing: NSEvent.mouseLocation)
            // Until the icon has been laid out, or while the menu bar is hidden, its position is
            // meaningless; trust it only when it really is at the top of a screen.
            if let anchor, let screen = NSScreen.screens.first(where: {
                $0.frame.intersects(anchor) && anchor.maxY >= $0.frame.maxY - 5
            }) {
                place(at: NSPoint(x: anchor.midX - frame.width / 2, y: anchor.minY - frame.height - 6), on: screen)
            } else if let area = pointerScreen?.visibleFrame {
                place(at: NSPoint(x: area.maxX, y: area.maxY), on: pointerScreen)
            }
            if !takingFocus { isTentative = true }
        }
        orderFrontRegardless()
        if takingFocus { makeKey() }
    }

    func keepOpen() { isTentative = false }

    private func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
    }

    private func place(at origin: NSPoint, on screen: NSScreen?) {
        guard let area = screen?.visibleFrame.insetBy(dx: 8, dy: 8) else { return setFrameOrigin(origin) }
        setFrameOrigin(NSPoint(x: max(area.minX, min(origin.x, area.maxX - frame.width)),
                               y: max(area.minY, min(origin.y, area.maxY - frame.height))))
    }
}

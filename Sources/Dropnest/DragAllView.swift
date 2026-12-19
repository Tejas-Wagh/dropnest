import AppKit

/// The "Drag all 3" handle: drag it to take everything at once, click it to select everything.
final class DragAllView: NSView, NSDraggingSource {
    var urls: () -> [URL] = { [] }
    var onClick: (() -> Void)?
    var onDragEnded: ((NSDragOperation) -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var pressed: NSEvent?
    private var isHovered = false { didSet { needsDisplay = true } }

    var count = 0 {
        didSet {
            label.stringValue = count == 1 ? "Drag 1 item" : "Drag all \(count)"
            setAccessibilityLabel(count == 1 ? "Select 1 item" : "Select all \(count) items")
        }
    }

    init() {
        super.init(frame: .zero)
        let grip = NSImageView(image: NSImage(systemSymbolName: "square.stack", accessibilityDescription: nil) ?? NSImage())
        grip.contentTintColor = .controlAccentColor
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        let stack = NSStackView(views: [grip, label])
        stack.spacing = 5
        stack.setHuggingPriority(.required, for: .horizontal)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 26),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        for child in [grip, label] { child.setAccessibilityElement(false) }
        toolTip = "Drag to take everything, click to select everything"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(isHovered ? 0.28 : 0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { pressed = event }

    override func mouseUp(with event: NSEvent) {
        if pressed != nil { onClick?() }
        pressed = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed,
              hypot(event.locationInWindow.x - start.locationInWindow.x,
                    event.locationInWindow.y - start.locationInWindow.y) > 3 else { return }
        pressed = nil
        let origin = convert(start.locationInWindow, from: nil)
        let items = urls().enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(min(index, 4)) * 5
            item.setDraggingFrame(NSRect(x: origin.x - 24 + offset, y: origin.y - 24 - offset, width: 48, height: 48),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        guard !items.isEmpty else { return NSSound.beep() }
        beginDraggingSession(with: items, event: start, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragEnded?(operation)
    }
}

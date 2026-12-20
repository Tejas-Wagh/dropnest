import AppKit

/// The dashed area shown while the shelf is empty.
final class EmptyShelfView: NSView {
    private let hint = NSTextField(wrappingLabelWithString: "")

    init(target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 34, weight: .light)
        icon.contentTintColor = .controlAccentColor
        icon.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: "Drop files here")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 190
        let button = FirstClickButton(title: "Add Files…", target: target, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small

        let words = NSStackView(views: [title, hint, button])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 4
        words.setCustomSpacing(9, after: hint)
        let stack = NSStackView(views: [icon, words])
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24),
        ])
        updateHint()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func updateHint() {
        hint.stringValue = Preferences.showTrigger == .shake
            ? "Or shake the pointer while dragging to open it anywhere."
            : "They wait here until you know where they should go."
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
        NSColor.labelColor.withAlphaComponent(0.03).setFill()
        path.fill()
        path.lineWidth = 1.5
        path.setLineDash([6, 5], count: 2, phase: 0)
        NSColor.labelColor.withAlphaComponent(0.25).setStroke()
        path.stroke()
    }
}

/// A short note that floats over the items, so nothing moves when it comes and goes.
final class ToastView: NSView {
    private let label = NSTextField(wrappingLabelWithString: "")
    private let icon = NSImageView()
    private var timer: Timer?

    init() {
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 230
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        icon.setAccessibilityElement(false)
        isHidden = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func hide() {
        timer?.invalidate()
        isHidden = true
    }

    /// Stays up until something else is shown or `hide` is called.
    func showProgress(_ text: String) {
        show(text, isError: false)
        timer?.invalidate()
        icon.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        icon.contentTintColor = .controlAccentColor
    }

    func show(_ text: String, isError: Bool) {
        label.stringValue = text
        icon.image = NSImage(systemSymbolName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                             accessibilityDescription: nil)
        icon.contentTintColor = isError ? .systemOrange : .systemGreen
        isHidden = false
        timer?.invalidate()
        timer = .scheduledTimer(withTimeInterval: isError ? 8 : 2.5, repeats: false) { [weak self] _ in self?.isHidden = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil } // never in the way of the items beneath

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
    }
}

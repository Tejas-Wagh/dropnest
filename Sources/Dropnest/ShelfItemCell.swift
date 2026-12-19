import AppKit
import DropnestCore
import QuickLookThumbnailing

/// A file on the shelf: thumbnail, name, and a remove button while the pointer is over it.
final class ShelfItemCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("ShelfItemCell")
    static let size = NSSize(width: 98, height: 98)

    private let picture = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")
    private let badge = NSImageView()
    private var shownVersion: String?
    private var cell: CellView { view as! CellView }

    override func loadView() {
        let cell = CellView()
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        picture.shadow = shadow

        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = true
        label.isSelectable = false
        label.preferredMaxLayoutWidth = Self.size.width - 12
        label.setContentHuggingPriority(.required, for: .horizontal)

        badge.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
        badge.contentTintColor = .systemOrange

        for child in [picture, label, badge] { child.setAccessibilityElement(false) }
        for child in [picture, label, badge, cell.removeButton] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(child)
        }
        cell.picture = picture
        cell.label = label
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
            picture.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            picture.widthAnchor.constraint(equalToConstant: 50),
            picture.heightAnchor.constraint(equalToConstant: 50),
            label.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 8),
            label.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor, constant: -12),
            badge.trailingAnchor.constraint(equalTo: picture.trailingAnchor, constant: 4),
            badge.bottomAnchor.constraint(equalTo: picture.bottomAnchor, constant: 2),
            cell.removeButton.centerXAnchor.constraint(equalTo: picture.leadingAnchor, constant: -5),
            cell.removeButton.centerYAnchor.constraint(equalTo: picture.topAnchor, constant: -1),
        ])
        view = cell
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cell.isHovered = false
    }

    override var isSelected: Bool { didSet { updateAppearance() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { updateAppearance() } }

    private func updateAppearance() {
        cell.isHighlighted = isSelected || highlightState == .forSelection
        label.textColor = cell.isHighlighted ? .alternateSelectedControlTextColor : .labelColor
    }

    func show(_ item: ShelfItem, actions: [NSAccessibilityCustomAction],
              onSelect: @escaping () -> Void, onRemove: @escaping () -> Void) {
        label.stringValue = item.name
        label.alphaValue = item.isAvailable ? 1 : 0.6
        picture.alphaValue = item.isAvailable ? 1 : 0.35
        badge.isHidden = item.isAvailable
        cell.toolTip = item.isAvailable ? (item.path as NSString).abbreviatingWithTildeInPath : "The original can’t be found"
        cell.item = item
        cell.onSelect = onSelect
        cell.onRemove = onRemove
        cell.setAccessibilityCustomActions(actions)
        cell.needsDisplay = true

        let modified = (try? FileManager.default.attributesOfItem(atPath: item.path)[.modificationDate]) as? Date
        let version = "\(item.path)|\(modified?.timeIntervalSince1970 ?? 0)"
        guard version != shownVersion else { return }
        shownVersion = version
        picture.image = NSWorkspace.shared.icon(forFile: item.path)
        guard item.isAvailable else { return }
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: 50, height: 50),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                   representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            guard let image = thumbnail?.nsImage else { return }
            DispatchQueue.main.async {
                // The cell may have been reused for another file by now.
                if self?.shownVersion == version { self?.picture.image = Self.framed(image) }
            }
        }
    }

    /// Rounded corners and a hairline edge, so white pages don't melt into the window.
    private static func framed(_ image: NSImage) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 4, yRadius: 4)
            NSGraphicsContext.saveGraphicsState()
            edge.addClip()
            image.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
            NSColor.black.withAlphaComponent(0.18).setStroke()
            edge.lineWidth = 0.5
            edge.stroke()
            return true
        }
    }

    final class CellView: NSView {
        weak var picture: NSView?
        weak var label: NSView?
        var item: ShelfItem?
        var onSelect: (() -> Void)?
        var onRemove: (() -> Void)?
        var isHighlighted = false { didSet { needsDisplay = true } }
        var isHovered = false {
            didSet {
                removeButton.isHidden = !isHovered
                needsDisplay = true
            }
        }

        let removeButton: NSButton = {
            let button = FirstClickButton()
            button.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .medium)
                    .applying(.init(paletteColors: [.white, .systemGray])))
            button.isBordered = false
            button.isHidden = true
            button.toolTip = "Take off the shelf"
            // VoiceOver gets the same thing as an action on the item itself.
            button.setAccessibilityElement(false)
            return button
        }()

        override init(frame: NSRect) {
            super.init(frame: frame)
            removeButton.target = self
            removeButton.action = #selector(removePressed)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        @objc private func removePressed() { onRemove?() }
        override func mouseEntered(with event: NSEvent) { isHovered = true }
        override func mouseExited(with event: NSEvent) { isHovered = false }

        /// Selection as in Finder: a soft tile behind the picture, the accent color behind the name.
        override func draw(_ dirtyRect: NSRect) {
            guard isHighlighted || isHovered, let picture, let label else { return }
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.13 : 0.06).setFill()
            NSBezierPath(roundedRect: picture.frame.insetBy(dx: -6, dy: -5), xRadius: 8, yRadius: 8).fill()
            guard isHighlighted else { return }
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: label.frame.insetBy(dx: -3, dy: -1.5), xRadius: 4, yRadius: 4).fill()
        }

        override func layout() {
            super.layout()
            needsDisplay = true // the tile and name background follow the subviews
        }

        // Let a drag begin with the first click, even while another app is in front.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityRoleDescription() -> String? { "shelf item" }
        override func isAccessibilitySelected() -> Bool { isHighlighted }
        override func accessibilityHelp() -> String? { "Press to select. More actions are available." }
        override func accessibilityPerformPress() -> Bool { onSelect?(); return true }
        override func accessibilityLabel() -> String? {
            guard let item else { return nil }
            guard item.isAvailable else { return "\(item.name), original can’t be found" }
            let values = try? item.url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey])
            let size = values?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
            return [item.name, values?.localizedTypeDescription, size].compactMap { $0 }.joined(separator: ", ")
        }
    }
}

/// Responds to the first click even when the shelf isn't the active window.
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

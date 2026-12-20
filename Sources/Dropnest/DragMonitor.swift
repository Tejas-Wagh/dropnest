import AppKit
import DropnestCore

/// Notices when the user is dragging files in another app, so the shelf can come to them.
///
/// It looks only at what *kind* of thing is being dragged, never at the contents. Watching mouse
/// events this way needs no special permission.
final class DragMonitor {
    /// A drag of something the shelf accepts has begun.
    var onDragStarted: (() -> Void)?
    /// The drag reached the menu bar; gives the part of the menu bar under the pointer.
    var onMenuBarReached: ((NSRect) -> Void)?
    /// The user asked for the shelf in the way chosen in Settings.
    var onTrigger: (() -> Void)?
    var onDragEnded: (() -> Void)?

    private enum State { case idle, undecided, dragging, ignored }
    private var state = State.idle
    private var baseline = NSPasteboard(name: .drag).changeCount
    private var shake = ShakeDetector()
    private var isInMenuBar = false
    private var monitors: [Any] = []

    private static let interestingTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    func start() {
        let handlers: [(NSEvent.EventTypeMask, (NSEvent) -> Void)] = [
            (.leftMouseDown, { [weak self] _ in self?.began() }),
            (.leftMouseDragged, { [weak self] in self?.moved($0) }),
            (.leftMouseUp, { [weak self] _ in self?.ended() }),
        ]
        monitors = handlers.compactMap { NSEvent.addGlobalMonitorForEvents(matching: $0.0, handler: $0.1) }
    }

    private func began() {
        ended() // in case the last mouse-up went unnoticed
        baseline = NSPasteboard(name: .drag).changeCount
        shake = ShakeDetector()
        state = .undecided
    }

    private func moved(_ event: NSEvent) {
        if state == .undecided {
            // The drag pasteboard is rewritten when a real drag starts; plain mouse movement
            // (selecting text, moving a window) leaves it alone.
            let pasteboard = NSPasteboard(name: .drag)
            guard pasteboard.changeCount != baseline else { return }
            state = pasteboard.availableType(from: Self.interestingTypes) == nil ? .ignored : .dragging
            if state == .dragging {
                onDragStarted?()
                if Preferences.showTrigger == .dragStart { onTrigger?() }
            }
        }
        guard state == .dragging else { return }

        let pointer = NSEvent.mouseLocation
        let area = NSScreen.screens.lazy.compactMap {
            Self.menuBarArea(under: pointer, screen: $0.frame, visible: $0.visibleFrame)
        }.first
        if let area, !isInMenuBar { onMenuBarReached?(area) }
        isInMenuBar = area != nil

        if Preferences.showTrigger == .shake, shake.add(x: pointer.x, at: event.timestamp) { onTrigger?() }
    }

    private func ended() {
        if state == .dragging { onDragEnded?() }
        state = .idle
        isInMenuBar = false
    }

    /// The slice of the menu bar around `pointer`, or nil if the pointer is somewhere else.
    static func menuBarArea(under pointer: NSPoint, screen: NSRect, visible: NSRect) -> NSRect? {
        let height = max(screen.maxY - visible.maxY, 24) // a hidden menu bar leaves no gap
        let bar = NSRect(x: screen.minX, y: screen.maxY - height, width: screen.width, height: height)
        // The pointer's position at the very top edge counts as inside.
        guard NSMouseInRect(NSPoint(x: pointer.x, y: min(pointer.y, screen.maxY - 1)), bar, false),
              pointer.y <= screen.maxY + 1 else { return nil }
        return NSRect(x: pointer.x, y: bar.minY, width: 1, height: height)
    }
}

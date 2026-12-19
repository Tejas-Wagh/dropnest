import AppKit
import DropnestCore

/// Notices when the user is dragging files in another app, so the shelf can come to them.
///
/// It looks only at what *kind* of thing is being dragged, never at the contents. Watching mouse
/// events this way needs no special permission.
final class DragMonitor {
    var onTrigger: (() -> Void)?
    var onDragEnded: (() -> Void)?

    private enum State { case idle, undecided, dragging, ignored }
    private var state = State.idle
    private var baseline = NSPasteboard(name: .drag).changeCount
    private var shake = ShakeDetector()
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
        baseline = NSPasteboard(name: .drag).changeCount
        shake = ShakeDetector()
        state = .undecided
    }

    private func moved(_ event: NSEvent) {
        let trigger = Preferences.showTrigger
        guard trigger != .never else { return }
        if state == .undecided {
            // The drag pasteboard is rewritten when a real drag starts; plain mouse movement
            // (selecting text, moving a window) leaves it alone.
            let pasteboard = NSPasteboard(name: .drag)
            guard pasteboard.changeCount != baseline else { return }
            state = pasteboard.availableType(from: Self.interestingTypes) == nil ? .ignored : .dragging
            if state == .dragging, trigger == .dragStart { onTrigger?() }
        }
        if state == .dragging, trigger == .shake,
           shake.add(x: NSEvent.mouseLocation.x, at: event.timestamp) {
            onTrigger?()
        }
    }

    private func ended() {
        if state == .dragging { onDragEnded?() }
        state = .idle
    }
}

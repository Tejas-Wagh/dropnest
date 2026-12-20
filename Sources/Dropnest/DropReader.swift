import AppKit
import DropnestCore

/// Turns whatever is on a pasteboard into items on the shelf.
@MainActor
struct DropReader {
    let store: ShelfStore
    /// Called once per batch. Promised files can arrive later than the drop, in several batches.
    let completion: (ShelfStore.AddResult) -> Void

    static let acceptedTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .png, .tiff, .string] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Starts taking in what's there. Returns nil if there was nothing usable.
    @discardableResult
    func read(_ pasteboard: NSPasteboard) -> Task<Void, Never>? {
        let filesOnly: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: filesOnly) as? [URL], !urls.isEmpty {
            return Task { completion(await store.add(urls)) }
        }
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
           !promises.isEmpty {
            promises.forEach(receive)
            return Task {}
        }
        let link = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first
        let text = pasteboard.string(forType: .string).flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        }
        // Spreadsheets and the like offer a picture next to their text; the text is what's wanted.
        // Browsers offer a picture next to its address; there the picture is.
        if link != nil || text == nil, let png = pngData(pasteboard) {
            return save(png, "Image \(timestamp()).png")
        }
        if let link {
            let title = pasteboard.string(forType: .init("public.url-name")) ?? link.host ?? "Link"
            guard let data = try? PropertyListSerialization.data(
                fromPropertyList: ["URL": link.absoluteString], format: .xml, options: 0) else { return nil }
            return save(data, "\(title).webloc")
        }
        if let text {
            let firstLine = text.split(whereSeparator: \.isNewline)
                .first { !$0.allSatisfy(\.isWhitespace) }.map { String($0.prefix(40)) } ?? "Text"
            return save(Data(text.utf8), "\(firstLine).txt")
        }
        return nil
    }

    private func save(_ data: Data, _ name: String) -> Task<Void, Never> {
        Task {
            do { completion(try await store.add(data: data, named: name)) } catch { completion(.init(failed: [name])) }
        }
    }

    /// Apps like Photos and Mail hand over a promise and write the file once we say where.
    private func receive(_ promise: NSFilePromiseReceiver) {
        guard let folder = try? store.makeIncomingDirectory() else {
            return completion(.init(failed: promise.fileNames))
        }
        promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: Self.promiseQueue) { url, error in
            Task { @MainActor in
                completion(error == nil ? await store.add([url]) : .init(failed: [url.lastPathComponent]))
            }
        }
    }

    private func pngData(_ pasteboard: NSPasteboard) -> Data? {
        pasteboard.data(forType: .png)
            ?? pasteboard.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }

    private func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter.string(from: Date())
    }
}

/// A view that accepts drops. Drags that started in Dropnest itself are ignored.
class DropView: NSView {
    var onDrop: ((NSPasteboard) -> Bool)?
    var onHover: ((Bool) -> Void)?
    /// The drag is over, wherever it ended.
    var onDragEnded: (() -> Void)?

    func acceptDrops() { registerForDraggedTypes(DropReader.acceptedTypes) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = operation(for: sender)
        if !operation.isEmpty { onHover?(true) }
        return operation
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(for: sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { onHover?(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        onHover?(false)
        onDragEnded?()
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { onDrop?(sender.draggingPasteboard) ?? false }

    private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil else { return [] }
        // Never answer "move": the source app might then delete its original.
        return [.copy, .link, .generic].first { sender.draggingSourceOperationMask.contains($0) } ?? []
    }
}

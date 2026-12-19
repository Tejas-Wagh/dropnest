import Foundation

/// Copies or moves files into a folder without ever replacing what is already there.
public enum FileTransfer {
    public enum Mode: Sendable { case copy, move }

    public struct Outcome: Sendable {
        public var succeeded: [URL] = []
        public var failures: [(name: String, reason: String)] = []
    }

    public static func run(_ mode: Mode, _ urls: [URL], to folder: URL) -> Outcome {
        var outcome = Outcome()
        for url in urls {
            do {
                switch mode {
                case .copy:
                    try FileManager.default.copyItem(at: url, to: freeURL(for: url.lastPathComponent, in: folder))
                case .move:
                    let alreadyThere = url.deletingLastPathComponent().resolvingSymlinksInPath().path
                        == folder.resolvingSymlinksInPath().path
                    if !alreadyThere {
                        try FileManager.default.moveItem(at: url, to: freeURL(for: url.lastPathComponent, in: folder))
                    }
                }
                outcome.succeeded.append(url)
            } catch {
                outcome.failures.append((url.lastPathComponent, error.localizedDescription))
            }
        }
        return outcome
    }

    /// "Report.pdf", or "Report 2.pdf", "Report 3.pdf"… when the name is taken.
    static func freeURL(for name: String, in folder: URL) -> URL {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while (try? FileManager.default.attributesOfItem(atPath: candidate.path)) != nil {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            number += 1
        }
        return candidate
    }
}

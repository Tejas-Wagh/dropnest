import AppKit

enum ShowTrigger: String, CaseIterable {
    case shake, dragStart, never

    var title: String {
        switch self {
        case .shake: return "When I shake the pointer while dragging"
        case .dragStart: return "As soon as I start dragging a file"
        case .never: return "Only when I open it myself"
        }
    }
}

/// User settings, stored in the standard defaults.
enum Preferences {
    private static let defaults = UserDefaults.standard

    static var showTrigger: ShowTrigger {
        get { defaults.string(forKey: "showTrigger").flatMap(ShowTrigger.init) ?? .shake }
        set { defaults.set(newValue.rawValue, forKey: "showTrigger") }
    }

    static var removeAfterDraggingOut: Bool {
        get { defaults.bool(forKey: "removeAfterDraggingOut") }
        set { defaults.set(newValue, forKey: "removeAfterDraggingOut") }
    }

    /// nil means the user switched the shortcut off.
    static var shortcut: KeyCombo? {
        get {
            guard let data = defaults.data(forKey: "shortcut") else { return .standard }
            return try? JSONDecoder().decode(KeyCombo.self, from: data)
        }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "shortcut") }
    }

    /// True exactly once.
    static func isFirstLaunch() -> Bool {
        defer { defaults.set(true, forKey: "hasLaunched") }
        return !defaults.bool(forKey: "hasLaunched")
    }
}

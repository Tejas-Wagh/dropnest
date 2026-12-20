import AppKit

/// How long files stay in the Dropnest folder after leaving the shelf.
enum Retention: String, CaseIterable {
    case day, week, month, forever

    var title: String {
        switch self {
        case .day: return "For a day"
        case .week: return "For a week"
        case .month: return "For a month"
        case .forever: return "Until I delete them"
        }
    }

    /// nil means never clean up.
    var seconds: TimeInterval? {
        switch self {
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        case .forever: return nil
        }
    }
}

enum ShowTrigger: String, CaseIterable {
    case shake, dragStart, never

    var title: String {
        switch self {
        case .shake: return "When I shake the pointer while dragging"
        case .dragStart: return "As soon as I start dragging a file"
        case .never: return "Only at the menu bar"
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
        get { defaults.object(forKey: "removeAfterDraggingOut") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "removeAfterDraggingOut") }
    }

    static var retention: Retention {
        get { defaults.string(forKey: "retention").flatMap(Retention.init) ?? .week }
        set { defaults.set(newValue.rawValue, forKey: "retention") }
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

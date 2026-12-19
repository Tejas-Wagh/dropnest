import AppKit

// The process starts on the main thread; this tells the compiler so.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    // NSApplication doesn't retain its delegate.
    withExtendedLifetime(delegate) { app.run() }
}

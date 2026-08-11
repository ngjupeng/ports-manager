import AppKit

// Top-level code is nonisolated, but the delegate and everything it touches
// is main-actor bound, so hop on explicitly.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
    _ = delegate                          // keep alive for the process lifetime
    app.run()
}

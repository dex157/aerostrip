import AppKit

/// Borderless, non-activating, transparent panel for overlays that appear on every Space except full-screen ones.
enum OverlayPanel {
    /// By default, a panel hides when its app deactivates. The app is active only occasionally, such as
    /// during Settings or focus release on an empty stage, so overlays stay visible when it deactivates.
    /// `ignoresMouseEvents: nil` leaves AppKit's default untouched.
    static func make(frame: NSRect = .zero, level: NSWindow.Level, hasShadow: Bool = false,
                     ignoresMouseEvents: Bool? = true, deferred: Bool = false) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: deferred)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = hasShadow
        if let ignoresMouseEvents { panel.ignoresMouseEvents = ignoresMouseEvents }
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .transient, .ignoresCycle]
        return panel
    }
}

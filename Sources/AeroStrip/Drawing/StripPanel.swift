import AppKit

extension NSWindow.Level {
    /// Below every app window.
    static let strip = NSWindow.Level(rawValue: -1)
}

/// Borderless, non-activating, transparent panel on every Space except full-screen ones, below every app window.
func makeStripPanel(contentView: NSView) -> NSPanel {
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    // The app is active only while it shows an alert; the strip stays visible when it deactivates.
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .strip
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .transient, .ignoresCycle]
    // `ignoresMouseEvents` keeps its default, which lets WindowServer pass clicks on fully transparent pixels
    // through to the desktop, so the column above and below the cards keeps its desktop icons and widgets.
    // `ClickBand` paints the band of the cards, so clicks there stay here and never reveal the desktop.
    panel.contentView = contentView
    return panel
}

/// Passes mouse events to the strip. Points are in panel coordinates.
final class StripMouseView: NSView {
    var catchesClick: ((CGPoint) -> Bool)?
    var onMouseDown: ((CGPoint) -> Void)?
    var onMouseDragged: (() -> Void)?
    var onMouseUp: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        return catchesClick?(local) == true ? self : nil
    }
    override func mouseDown(with event: NSEvent) { onMouseDown?(convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?() }
    override func mouseUp(with event: NSEvent) { onMouseUp?() }
}

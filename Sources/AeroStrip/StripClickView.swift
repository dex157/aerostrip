import AppKit

final class StripClickView: NSView {
    var canHit: ((CGPoint) -> Bool)?
    var onMouseDown: ((CGPoint) -> Void)?
    var onMouseDragged: (() -> Void)?
    var onMouseUp: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        return (canHit?(local) == true) ? self : nil
    }
    override func mouseDown(with event: NSEvent) { onMouseDown?(convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?() }
    override func mouseUp(with event: NSEvent) { onMouseUp?() }
}

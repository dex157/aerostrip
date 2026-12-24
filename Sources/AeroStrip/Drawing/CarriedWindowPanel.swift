import AppKit
import StripCore

/// The picture of a window that follows the pointer while the window is carried from its card. It is shown for as long as it
/// exists.
final class CarriedWindowPanel {
    private let panel: NSPanel

    /// `snapshot` is the layer that shows the window on its card, if the card has snapshots.
    init(_ window: StripWindowLayout, snapshot: CALayer?) {
        let picture = makeCarriedWindowPicture(window, snapshot: snapshot), view = NSView(frame: picture.frame)
        view.wantsLayer = true
        panel = makeStripPanel(contentView: view)
        panel.level = NSWindow.Level(NSWindow.Level.floating.rawValue + 1)
        panel.ignoresMouseEvents = true
        panel.setFrame(picture.frame, display: false)
        view.layer?.addSublayer(picture)
    }

    deinit { panel.orderOut(nil) }

    /// Centers the picture on a point of the screen, Y up.
    func move(to pointer: CGPoint) {
        let size = panel.frame.size
        panel.setFrameOrigin(CGPoint(x: pointer.x - size.width / 2, y: pointer.y - size.height / 2))
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

/// The snapshot of the window, or the icon of its app.
func makeCarriedWindowPicture(_ window: StripWindowLayout, snapshot: CALayer?) -> CALayer {
    let largest = CGSize(width: 240, height: 160), frame = window.frameAX.size
    let scale = min(largest.width / max(1, frame.width), largest.height / max(1, frame.height))
    let picture = CALayer()
    picture.frame = CGRect(x: 0, y: 0, width: max(1, frame.width * scale), height: max(1, frame.height * scale))
    picture.opacity = 0.85
    picture.cornerRadius = outlineCornerRadius
    picture.masksToBounds = true
    picture.borderWidth = 1
    picture.borderColor = NSColor(white: 1, alpha: 0.3).cgColor
    picture.backgroundColor = ThumbnailLayer.placeholder
    if let snapshot, let image = snapshot.contents {
        picture.contents = image
        picture.contentsRect = snapshot.contentsRect
        picture.minificationFilter = .trilinear
    } else {
        let icon = CALayer(), bounds = picture.bounds, side = min(64, bounds.height * 0.6)
        icon.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        icon.contents = NSRunningApplication(processIdentifier: window.pid)?.icon
        icon.contentsGravity = .resizeAspect
        picture.addSublayer(icon)
    }
    return picture
}

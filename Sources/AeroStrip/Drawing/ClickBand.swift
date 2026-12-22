import AppKit

/// Nearly transparent backing over `StripLayout.clickCaptureRect`: WindowServer delivers clicks on its
/// pixels to the panel, which keeps them off the wallpaper in the gaps and under cards still flying in.
struct ClickBand {
    private static let holdKey = "clickBandHold"

    private let current = makeCatcher()
    /// The band before the strip shrank, held while the cards still move out of it. Its model opacity is 0, so
    /// it catches clicks only while its hold animation runs.
    private let trailing: CALayer = {
        let layer = makeCatcher()
        layer.opacity = 0
        return layer
    }()

    var layers: [CALayer] { [trailing, current] }

    /// Whether the previous band is still held at the panel point.
    func holds(_ point: CGPoint) -> Bool {
        isHeld && (trailing.presentation()?.opacity ?? 0) > 0 && trailing.frame.contains(point)
    }

    /// Moves the band, and keeps catching clicks in the previous one until the strip's animations end at `end`:
    /// when the strip shrinks, cards still move through it, and a click there must not reach the desktop.
    func move(to frame: CGRect, at now: CFTimeInterval, holdingUntil end: CFTimeInterval?) {
        let held = isHeld ? trailing.frame : .null
        let previous = current.frame.isEmpty ? held : current.frame.union(held)
        current.frame = frame
        trailing.removeAnimation(forKey: Self.holdKey)
        guard let end, end > now, !previous.isEmpty, !frame.contains(previous) else { return }
        trailing.frame = previous
        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 1
        hold.toValue = 1
        hold.duration = end - now
        trailing.add(hold, forKey: Self.holdKey)
    }

    private var isHeld: Bool { trailing.animation(forKey: Self.holdKey) != nil }

    private static func makeCatcher() -> CALayer {
        let layer = CALayer()
        layer.backgroundColor = NSColor(white: 0, alpha: 2.0 / 255).cgColor
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "opacity": NSNull()]
        return layer
    }
}

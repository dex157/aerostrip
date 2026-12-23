import CoreGraphics
import Foundation
import StripCore

/// What it takes to show a strip, given what is drawn.
enum StripRedraw: Equatable {
    case draw
    /// Drawing now would cut the cards' motion short, and it has this long to go.
    case wait(TimeInterval)
    /// Everything but the thumbnails is drawn already.
    case keep
}

extension DrawnStrip {
    /// Only what can wait is held back while the cards move: a card that comes, leaves or changes its badge does not.
    /// Neither does a resized panel, because the moving cards are laid out for the old size. A panel that only moved
    /// carries them along.
    func redraw(as layout: StripLayout, style: StripStyle, scale: CGFloat, at now: TimeInterval) -> StripRedraw {
        guard isComplete, let drawnStyle = self.style else { return .draw }
        let remaining = shift.map { $0.start + $0.plan.duration - now } ?? 0
        if remaining > 0, self.layout.slots.map(\.key) == layout.slots.map(\.key),
           self.layout.panelFrameAppKit.size == layout.panelFrameAppKit.size,
           drawnStyle.snapshotsEnabled == style.snapshotsEnabled, drawnStyle.badges == style.badges {
            return .wait(remaining)
        }
        return self.layout == layout && drawnStyle == style && self.scale == scale ? .keep : .draw
    }
}

import CoreGraphics

/// The panel's place on the screen and the number of cards it holds.
package struct StripPanelGeometry: Equatable, Sendable {
    /// The area the cards are laid out in. It goes past the screen edge by `overhang`.
    package let stripAreaAX: CGRect
    package let frameAppKit: CGRect
    package let onLeft: Bool
    package let capacity: Int
    /// How far the panel goes past the screen edge, so that the cards end up `marginX` away from it.
    package let overhang: CGFloat
    let metrics: StripMetrics

    /// At `marginX` = 0 the cards go this far past the screen edge, so their border does not show.
    private static let cardOvershoot: CGFloat = 1

    /// `marginX` moves the strip in from the screen edge it sits on; `marginY` keeps it off the top and bottom.
    package init(visibleAX screen: CGRect, coordinates: ScreenCoordinateSpace, edge: StripEdge, metrics: StripMetrics,
                 marginX: CGFloat = 0, marginY: CGFloat = 0) {
        onLeft = edge == .left
        overhang = metrics.outerInset + Self.cardOvershoot - marginX
        let area = CGRect(x: onLeft ? screen.minX - overhang : screen.minX, y: screen.minY,
                          width: screen.width + overhang, height: screen.height)
            .insetBy(dx: 0, dy: min(marginY, screen.height / 4))
        stripAreaAX = area
        frameAppKit = coordinates.toAppKit(CGRect(x: onLeft ? area.minX : area.maxX - metrics.panelWidth, y: area.minY,
                                                  width: metrics.panelWidth, height: area.height))
        capacity = StripSlotSizing.capacity(height: area.height, metrics: metrics)
        self.metrics = metrics
    }

    /// The horizontal part of the panel that is on the screen, without `clearance` at either end.
    package func visibleArea(clearance: CGFloat) -> ClosedRange<CGFloat> {
        let hidden = max(0, overhang) + clearance, end = metrics.panelWidth - clearance
        return onLeft ? hidden...end : clearance...metrics.panelWidth - hidden
    }
}

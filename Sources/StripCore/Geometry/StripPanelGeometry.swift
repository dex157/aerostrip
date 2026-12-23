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

    /// Size of the icons, badges and letters relative to the default. A card's rank scales them further. The letter
    /// stays below 40% of the card height on compact strips.
    package var iconScale: CGFloat { min(imageScale, metrics.sizeScale * 2.5) }

    /// The scale to draw the images of the icons, badges and letters at.
    package var imageScale: CGFloat { max(1.12, metrics.sizeScale) }

    /// The width the longest letter can take at the default size.
    package var maximumLetterWidth: CGFloat { (decorationArea.upperBound - decorationArea.lowerBound) / iconScale }

    /// The horizontal part of the panel for icons and letters. It is on the screen, with a gap at either end.
    package var decorationArea: ClosedRange<CGFloat> {
        let gap: CGFloat = 4, hidden = max(0, overhang) + gap, end = metrics.panelWidth - gap
        return onLeft ? hidden...end : gap...metrics.panelWidth - hidden
    }
}

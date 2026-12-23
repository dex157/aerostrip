import CoreGraphics

/// The screen edge the strip sits on.
package enum StripEdge: String, CaseIterable, Sendable { case left, right }

/// Where the column of cards sits in the strip. `.top` puts the most recent card at the bottom of the column,
/// so new cards rise into it from below.
package enum StripAlignment: String, CaseIterable, Sendable { case center, top, bottom }

/// Whether cards shrink along the strip, and toward which screen edge.
package enum StripShrink: String, CaseIterable, Sendable { case down, up, off }

/// Card sizes and perspective, derived from the user's settings.
package struct StripMetrics: Equatable, Sendable {
    /// Height of the largest card at the default size.
    package static let fullCardHeight: CGFloat = 106 * 1.19
    private static let fullTurnDegrees: CGFloat = 61

    package private(set) var alignment: StripAlignment
    package let shrink: StripShrink
    /// Minimum projected space for a window's icon. Zero keeps screenshot proportions.
    package let minimumWindowSide: CGFloat
    /// Card size relative to the default.
    package let sizeScale: CGFloat
    package let panelWidth: CGFloat

    let cardHeight: CGFloat
    let slotPitch: CGFloat
    let trapezoid: CGFloat
    let foreshortening: CGFloat
    /// Width of the perspective plane inside the panel margins, and the same width before the turn.
    let planeWidth: CGFloat
    let planeFitFactor: CGFloat
    let projectedExtension: CGFloat
    /// Gap between the panel's outer edge and the cards.
    let outerInset: CGFloat

    /// `perspective` runs from 0 (flat) to 1 (full turn).
    package init(cardHeight: CGFloat = Self.fullCardHeight, spacing: CGFloat = 16, perspective: CGFloat = 1,
                 alignment: StripAlignment = .center, shrink: StripShrink = .down, minimumWindowSide: CGFloat = 0) {
        let scale = cardHeight / Self.fullCardHeight
        let angle = Self.fullTurnDegrees * perspective * .pi / 180
        let fullAngle = Self.fullTurnDegrees * .pi / 180
        self.alignment = alignment
        self.shrink = shrink
        self.minimumWindowSide = minimumWindowSide
        self.cardHeight = cardHeight
        sizeScale = scale
        slotPitch = cardHeight + spacing
        trapezoid = 1 + sin(angle) / 0.8 * 0.5 * perspective
        foreshortening = cos(angle)
        projectedExtension = 8 * scale * sin(2 * angle) / sin(2 * fullAngle)
        // Widen the panel for face-on cards. Keep room for app icons when cards turn edge-on.
        planeWidth = 118 * 1.19 * scale * max(1, cos(angle) / cos(fullAngle))
        planeFitFactor = max(cos(angle), cos(fullAngle))
        panelWidth = 32 * scale + planeWidth
        outerInset = 12 * scale
    }

    func with(alignment: StripAlignment) -> StripMetrics {
        var copy = self
        copy.alignment = alignment
        return copy
    }
}

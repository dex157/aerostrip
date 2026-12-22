import CoreGraphics

/// Where a stage letter hangs on its card at one moment, before it makes way for the icons of other cards.
package struct StripLetterPose {
    /// The letter's place in the decoration group's coordinates.
    package let position: CGPoint
    private let anchor: CGPoint
    private let minimumY: CGFloat
    private let ink: CGRect
    private let scale: CGFloat
    private let own: [CGRect]

    /// The letter hangs from the top edge of the card the way an icon stands on the bottom one, with its outer side on
    /// the same vertical line, unless a long name would leave `area` of the panel. When the card's own icons are in the
    /// way, the letter rises above them, up to the corner. `ink` is the painted part of the letter around its center,
    /// in the group's coordinates. `iconScale` is the size of the icons relative to the default. `own` is in panel
    /// coordinates.
    package init(on card: StripCardPose, ink: CGRect, iconScale: CGFloat, area: ClosedRange<CGFloat>, own: [CGRect]) {
        let scale = card.decorationScale
        let corner = card.anchors.topCorner
        let painted = ink.applying(CGAffineTransform(scaleX: scale, y: scale))
        let x = card.edgeX(width: ink.width, scale: iconScale, area: area) * scale - painted.midX
        let halfSize = CGSize(width: ink.width / 2, height: ink.height / 2)
        let hanging = card.anchors.letterY(at: (x + painted.midX) / scale, halfSize: halfSize) ?? corner.y
        let overIcons = own.filter { $0.maxX >= x + painted.minX && $0.minX <= x + painted.maxX }
            .map { $0.maxY + StripLetterMotion.clearance(forDecorationScale: scale) - painted.minY }.max()
        let y = min(max(hanging * scale - painted.midY + card.offsetY, overIcons ?? -.infinity), corner.y * scale + card.offsetY)
        anchor = CGPoint(x: x, y: y)
        minimumY = card.anchors.centerY * scale + card.offsetY
        position = CGPoint(x: x / scale, y: (y - card.offsetY) / scale)
        self.ink = ink
        self.scale = scale
        self.own = own
    }

    /// How far down the icons of other cards push the letter. They are in panel coordinates.
    package func limit(neighbors: [CGRect]) -> StripLetterMotion.Limit {
        .init(anchor: anchor, ink: ink, scale: scale, minimumY: minimumY, neighbors: neighbors, own: own)
    }
}

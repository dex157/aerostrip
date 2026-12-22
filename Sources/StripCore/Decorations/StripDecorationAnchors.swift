import CoreGraphics

/// Where decorations go on a card in perspective, in the card wrapper's coordinates before its shared vertical
/// translation. Icons stand on the bottom edge, and the stage letter hangs from the top edge above the first icon.
struct StripDecorationAnchors: Sendable {
    private let corners: StripQuad
    let onLeft: Bool

    init(slot: StripSlotGeometry, content: CGRect, projection: StripProjection = .identity, scale: CGFloat = 1) {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let point = projection.apply(slot.homography.apply(CGPoint(x: x, y: y)))
            return CGPoint(x: point.x / scale, y: point.y / scale)
        }
        corners = StripQuad(bottomLeft: point(content.minX, content.minY), bottomRight: point(content.maxX, content.minY),
                            topRight: point(content.maxX, content.maxY), topLeft: point(content.minX, content.maxY))
        onLeft = slot.onLeft
    }

    /// The corners next to the screen edge, and the middle between them.
    var topCorner: CGPoint { onLeft ? corners.topLeft : corners.topRight }
    private var bottomCorner: CGPoint { onLeft ? corners.bottomLeft : corners.bottomRight }
    var centerY: CGFloat { (bottomCorner.y + topCorner.y) / 2 }

    /// Direction of the bottom edge, away from the screen edge. Nil on a card seen edge-on.
    private var inward: CGVector? {
        let far = onLeft ? corners.bottomRight : corners.bottomLeft
        let dx = far.x - bottomCorner.x, dy = far.y - bottomCorner.y
        let length = hypot(dx, dy)
        return (onLeft ? dx > 0 : dx < 0) ? CGVector(dx: dx / length, dy: dy / length) : nil
    }

    /// Y of an icon's center at `x`. The picture, `halfSize` to each side, rests on the bottom edge from above, so it
    /// stays on its own card and rises as the edge gets steeper. On a card too low for that, the icon stops at the
    /// middle.
    func iconY(at x: CGFloat, halfSize: CGFloat) -> CGFloat? {
        guard let inward else { return nil }
        let slope = inward.dy / inward.dx
        let edge = bottomCorner.y + (x - bottomCorner.x) * slope
        return min(edge + Self.reach(of: CGSize(width: halfSize, height: halfSize), slope: slope), centerY)
    }

    /// Vertical distance from an edge of the card to the center of a tile with rounded corners almost touching it.
    private static func reach(of halfSize: CGSize, slope: CGFloat) -> CGFloat {
        let radius = halfSize.height * 0.45, gap = halfSize.height * 0.1
        return halfSize.height - radius + (halfSize.width - radius) * abs(slope) + radius * hypot(1, slope) + gap
    }

    /// Y of a letter's center at `x`: its tile hangs from the top edge the way an icon stands on the bottom one.
    func letterY(at x: CGFloat, halfSize: CGSize) -> CGFloat? {
        guard inward != nil else { return nil }
        let (left, right) = corners.topEdge
        let slope = (right.y - left.y) / (right.x - left.x)
        return max(left.y + (x - left.x) * slope - Self.reach(of: halfSize, slope: slope), centerY)
    }

    /// Follow the bottom edge while keeping an almost edge-on row legible and inside its own slot.
    func iconRowStep(spacing: CGFloat, minHorizontal: CGFloat, maxVertical: CGFloat) -> CGVector {
        guard let inward else { return .zero }
        let distance = max(spacing, minHorizontal / abs(inward.dx))
        return CGVector(dx: inward.dx * distance,
                        dy: min(max(inward.dy * distance, -maxVertical), maxVertical))
    }
}

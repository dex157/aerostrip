import CoreGraphics

/// The four corners of a card in perspective (Y up).
package struct StripQuad: Equatable, Sendable {
    package let bottomLeft, bottomRight, topRight, topLeft: CGPoint

    package var bottomEdge: (left: CGPoint, right: CGPoint) { (bottomLeft, bottomRight) }
    package var topEdge: (left: CGPoint, right: CGPoint) { (topLeft, topRight) }
    /// Counterclockwise.
    var corners: [CGPoint] { [bottomLeft, bottomRight, topRight, topLeft] }

    func map(_ transform: (CGPoint) -> CGPoint) -> StripQuad {
        StripQuad(bottomLeft: transform(bottomLeft), bottomRight: transform(bottomRight),
                  topRight: transform(topRight), topLeft: transform(topLeft))
    }

    /// This quadrilateral at 0 and `other` at 1.
    func mixed(with other: StripQuad, by fraction: CGFloat) -> StripQuad {
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
        }
        return StripQuad(bottomLeft: mix(bottomLeft, other.bottomLeft), bottomRight: mix(bottomRight, other.bottomRight),
                         topRight: mix(topRight, other.topRight), topLeft: mix(topLeft, other.topLeft))
    }
}

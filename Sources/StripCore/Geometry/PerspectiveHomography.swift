import CoreGraphics

/// Perspective transform from a rectangle (width × height) to the given quadrilateral `quad`.
package struct PerspectiveHomography: Equatable, Sendable {
    package let a, b, c, d, e, f, g, h: CGFloat
    package let width, height: CGFloat

    package init(width: CGFloat, height: CGFloat, quad q: StripQuad) {
        self.width = width
        self.height = height
        let (origin, right, far, up) = (q.bottomLeft, q.bottomRight, q.topRight, q.topLeft)
        let dx1 = right.x - far.x
        let dx2 = up.x - far.x
        let dx3 = origin.x - right.x + far.x - up.x
        let dy1 = right.y - far.y
        let dy2 = up.y - far.y
        let dy3 = origin.y - right.y + far.y - up.y
        let den = dx1 * dy2 - dx2 * dy1
        g = (dx3 * dy2 - dx2 * dy3) / den
        h = (dx1 * dy3 - dx3 * dy1) / den
        a = right.x - origin.x + g * right.x
        b = up.x - origin.x + h * up.x
        c = origin.x
        d = right.y - origin.y + g * right.y
        e = up.y - origin.y + h * up.y
        f = origin.y
    }

    var isValid: Bool {
        width >= 1 && height >= 1 && [a, b, c, d, e, f, g, h].allSatisfy(\.isFinite)
    }

    package func apply(_ p: CGPoint) -> CGPoint {
        let u = p.x / width
        let v = p.y / height
        let w = g * u + h * v + 1
        return CGPoint(x: (a * u + b * v + c) / w, y: (d * u + e * v + f) / w)
    }

    /// The X in the rectangle that projects to `x`. The sides of a card are vertical, so it does not depend on Y.
    func planeX(at x: CGFloat) -> CGFloat { width * (x - c) / (a - x * g) }

    /// The point of the rectangle's plane that projects to `p`.
    func planePoint(at p: CGPoint) -> CGPoint {
        let x = planeX(at: p.x), u = x / width
        return CGPoint(x: x, y: height * (p.y * (g * u + 1) - d * u - f) / (e - h * p.y))
    }

    /// Bounding rectangle of the projected `rect`.
    func bounds(of rect: CGRect) -> CGRect {
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)].map(apply)
        return corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    package func matrixComponents() -> (
        m11: CGFloat, m21: CGFloat, m41: CGFloat,
        m12: CGFloat, m22: CGFloat, m42: CGFloat,
        m14: CGFloat, m24: CGFloat
    ) {
        (a / width, b / height, c, d / width, e / height, f, g / width, h / height)
    }
}

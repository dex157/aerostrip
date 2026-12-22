import CoreGraphics
import simd

/// Projective map on the strip panel. A change in group aspect ratio can change the
/// ratio of the two vertical edges, so an affine map cannot match all four corners.
package struct StripProjection: Equatable, Sendable {
    package let matrix: simd_double3x3
    package static let identity = StripProjection(matrix_identity_double3x3)

    package init(_ matrix: simd_double3x3) {
        self.matrix = matrix
    }

    init(from source: StripQuad, to destination: StripQuad) {
        guard source != destination else { self = .identity; return }
        func fromUnitSquare(_ corners: StripQuad) -> simd_double3x3 {
            let p = PerspectiveHomography(width: 1, height: 1, quad: corners)
            return simd_double3x3(columns: (.init(p.a, p.d, p.g), .init(p.b, p.e, p.h), .init(p.c, p.f, 1)))
        }
        matrix = fromUnitSquare(destination) * fromUnitSquare(source).inverse
    }

    var inverse: StripProjection { StripProjection(matrix.inverse) }

    package func apply(_ point: CGPoint) -> CGPoint {
        let projected = matrix * SIMD3<Double>(point.x, point.y, 1)
        return CGPoint(x: projected.x / projected.z, y: projected.y / projected.z)
    }
}

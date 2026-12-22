import Foundation

/// Required upper-minus-lower displacement over the shared X range.
struct StripClearance {
    private struct Edge {
        let start: SIMD4<Double>
        let end: SIMD4<Double>

        init(_ slot: StripSlotGeometry, old: StripSlotGeometry?, projection: StripProjection,
             side: KeyPath<StripQuad, (left: CGPoint, right: CGPoint)>) {
            func points(_ geometry: StripSlotGeometry, _ transform: StripProjection) -> SIMD4<Double> {
                let ends = geometry.panelQuad[keyPath: side]
                let a = transform.apply(ends.left), b = transform.apply(ends.right)
                let dy = slot.centerY - geometry.centerY
                return SIMD4(a.x, a.y + dy, b.x, b.y + dy)
            }
            start = points(old ?? slot, projection)
            end = points(slot, .identity)
        }

        func points(at remaining: Double) -> SIMD4<Double> {
            end + (start - end) * remaining
        }
    }

    private let edges: (bottom: Edge, top: Edge)
    private let dropSkew: SIMD4<Double>

    init(above: StripSlotGeometry, below: StripSlotGeometry,
         oldAbove: StripSlotGeometry?, oldBelow: StripSlotGeometry?,
         aboveProjection: StripProjection, belowProjection: StripProjection) {
        edges = (Edge(above, old: oldAbove, projection: aboveProjection, side: \.bottomEdge),
                 Edge(below, old: oldBelow, projection: belowProjection, side: \.topEdge))
        // StripSlotShift shears only the far edge of the incoming card.
        let skew = -above.centerConvergence
        dropSkew = above.onLeft ? SIMD4(0, 0, 0, skew) : SIMD4(0, skew, 0, 0)
    }

    func minimum(at remaining: Double, dropOffset: Double? = nil) -> Double {
        let required = separations(at: remaining, dropOffset: dropOffset)
        return max(required.x, required.y)
    }

    // A rapid repeat can find the previous drop still above the top slot.
    // Raise only the unseen new card. At each end of the shared span the
    // gap is affine in drop height, including the far edge's shear.
    func minimumDropHeight(over offset: Double, remaining: Double) -> Double {
        let start = separations(at: remaining, dropOffset: 0)
        let unit = separations(at: remaining, dropOffset: 1)
        let heights = (offset + start) / (1 + start - unit)
        return max(heights.x, heights.y)
    }

    private func separations(at remaining: Double, dropOffset: Double?) -> SIMD2<Double> {
        // Width changes with rank. Interpolate the corners before measuring
        // the gap, since the common span and both slopes change in flight.
        let bottom = dropOffset.map { edges.bottom.end + dropSkew * $0 } ?? edges.bottom.points(at: remaining)
        let top = edges.top.points(at: remaining)
        let left = max(bottom.x, top.x), right = min(bottom.z, top.z)
        guard left < right else { return .zero }
        func heights(_ edge: SIMD4<Double>) -> SIMD2<Double> {
            let slope = (edge.w - edge.y) / (edge.z - edge.x)
            return edge.y + SIMD2(left - edge.x, right - edge.x) * slope
        }
        return heights(top) - heights(bottom)
    }
}

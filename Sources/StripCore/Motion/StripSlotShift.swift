import CoreGraphics
import Foundation

/// Movement from the displayed card to its new slot in AppKit coordinates (Y up).
package struct StripSlotShift {
    private let displayed: StripQuad
    private let resting: StripQuad
    private let continuation: (start: TimeInterval, end: TimeInterval, response: SpringPlan)?

    /// The wrapper already carries the vertical translation. Start the new
    /// projection at the four visible corners in that wrapper's coordinates.
    package init(retargeting old: StripSlotGeometry, displayedProjection: StripProjection,
                 to slot: StripSlotGeometry, at elapsed: TimeInterval, plan: StripShiftPlan) {
        displayed = old.panelQuad.map(displayedProjection.apply)
        resting = slot.panelQuad
        continuation = (elapsed, plan.duration, SpringPlan(plan.physics, role: .cardShift))
    }

    /// Nil when the card starts in its slot. Without `previousSlot` the card is sheared as it drops in.
    package init?(slot: StripSlotGeometry, fromCenterY: CGFloat, previousSlot: StripSlotGeometry?, previousProjection: StripProjection) {
        let offset = fromCenterY - slot.centerY
        resting = slot.panelQuad
        continuation = nil
        if let old = previousSlot {
            // The wrapper supplies the old and new vertical offsets independently.
            displayed = old.panelQuad.map { point in
                let projected = previousProjection.apply(point)
                return CGPoint(x: projected.x, y: projected.y + slot.centerY - old.centerY)
            }
        } else {
            let (left, right) = slot.panelQuad.bottomEdge
            let (nearX, farX) = slot.onLeft ? (left.x, right.x) : (right.x, left.x)
            guard abs(offset) > 0.01, abs(farX - nearX) > 0.001 else { return nil }
            let skew = -offset * slot.centerConvergence / (farX - nearX)
            displayed = slot.panelQuad.map { CGPoint(x: $0.x, y: $0.y + ($0.x - nearX) * skew) }
        }
        guard abs(offset) > 0.01 || displayed != resting else { return nil }
    }

    package func projection(at elapsed: TimeInterval, remaining: CGFloat) -> StripProjection {
        guard let (start, end, response) = continuation else { return projection(remaining: remaining) }
        if elapsed >= end { return .identity }
        if elapsed <= start { return projection(remaining: 1) }
        // Normalize only the replacement projection to the remaining flight.
        // Never divide by the old spring's displacement near a zero crossing.
        let span = end - start
        let travel = response.sample(at: span).position
        let progress = travel > 1e-8 ? response.sample(at: elapsed - start).position / travel : (elapsed - start) / span
        return projection(remaining: 1 - progress)
    }

    private func projection(remaining: CGFloat) -> StripProjection {
        StripProjection(from: resting, to: resting.mixed(with: displayed, by: remaining))
    }

    /// Undo the wrapper's displayed translation, then its child's displayed projection.
    package static func restingPoint(_ point: CGPoint, offsetY: CGFloat, projection: StripProjection) -> CGPoint {
        projection.inverse.apply(CGPoint(x: point.x, y: point.y - offsetY))
    }
}

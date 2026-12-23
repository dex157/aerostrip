import CoreGraphics
import Foundation

/// A change in unread width moves the icons and their counters together.
/// The row keeps following the projected card while this local offset decays.
struct StripIconSpacing {
    let width: CGFloat
    private let delta: CGVector
    private static let expansion: TimeInterval = 0.4
    private let duration: TimeInterval
    private let elapsed: TimeInterval

    init(width: CGFloat, step: CGVector, previous: Self?, oldStep: CGVector, after time: TimeInterval) {
        self.width = width
        if let previous, previous.width == width {
            delta = previous.delta
            duration = previous.duration
            elapsed = previous.elapsed + max(0, time)
        } else {
            let from = previous?.sample(oldStep, at: time) ?? step
            delta = CGVector(dx: from.dx - step.dx, dy: from.dy - step.dy)
            // Give the letter a head start on expansion. Retract before it returns.
            duration = delta == .zero ? 0 : (abs(from.dx) < abs(step.dx) ? Self.expansion : 0.13)
            elapsed = 0
        }
    }

    var remaining: TimeInterval { max(0, duration - elapsed) }

    func sample(_ step: CGVector, at time: TimeInterval) -> CGVector {
        guard time < remaining else { return step }
        let t = CGFloat((elapsed + max(0, time)) / duration)
        func remainingWeight(_ progress: CGFloat) -> CGFloat {
            let u = min(1, max(0, progress))
            return 1 - u * u * (3 - 2 * u)
        }
        // On expansion follow a shallow arc around the departing letter.
        let expanding = duration == Self.expansion
        let x = remainingWeight(expanding ? (t - 0.2) / 0.8 : t)
        let y = remainingWeight(expanding ? t * 2 : t)
        return CGVector(dx: step.dx + x * delta.dx, dy: step.dy + y * delta.dy)
    }
}

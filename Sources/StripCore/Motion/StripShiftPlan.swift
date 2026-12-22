import Foundation

/// Top to bottom, Y up. A new top card falls into the row and springs like the others. They make room from t=0,
/// including those that start at their destination.
package struct StripShiftPlan: Equatable, Sendable {
    /// Height of a drop at the default card size.
    static let dropHeight: CGFloat = 144

    package let duration: TimeInterval
    /// Whether the first card is new and falls from above.
    package let drops: Bool
    package let physics: MotionPhysics
    /// -1 plays the plan upside down, for a strip pinned to the top.
    private var direction: CGFloat = 1
    private let springs: StripSprings
    private let shape: SpringPlan?

    init(physics: MotionPhysics, offsets: [CGFloat], dropHeight: CGFloat, reshaping: Bool,
         contacts: [StripClearance], velocities: [CGFloat]) {
        self.physics = physics
        drops = dropHeight.isFinite && dropHeight > 0 && !offsets.isEmpty
        var x = offsets.map { $0.isFinite ? Double($0) : 0 }
        var speeds = velocities.map { $0.isFinite ? Double($0) : 0 }
        shape = reshaping ? SpringPlan(physics, role: .cardShift, start: 1, target: 0) : nil
        if drops {
            // Start above a previous drop that has not come down yet.
            let clear = contacts.first?.minimumDropHeight(over: x[1], remaining: shape == nil ? 0 : 1) ?? 0
            (x[0], speeds[0]) = (max(dropHeight, clear), 0)
        }
        springs = StripSprings(physics, offsets: x, velocities: speeds, contacts: contacts, shape: shape, drops: drops)
        duration = max(springs.duration, shape?.settleTime ?? 0)
    }

    func mirrored() -> StripShiftPlan {
        var copy = self
        copy.direction = -direction
        return copy
    }

    package func offset(at elapsed: TimeInterval, index: Int) -> CGFloat {
        direction * springs.state(index, at: elapsed).position
    }

    package func velocity(at elapsed: TimeInterval, index: Int) -> CGFloat {
        guard elapsed >= 0, elapsed < duration else { return 0 }
        return direction * springs.state(index, at: elapsed).velocity
    }

    /// Projection and rank scale have their own spring when the shape changes.
    /// A neighbor can push a nearly stationary card much farther than its initial
    /// displacement, so dividing by that displacement would magnify the shear.
    package func remaining(at elapsed: TimeInterval, index: Int) -> CGFloat {
        if let shape, !(drops && index == 0) {
            // Use the same linear interpolation as the constrained centers.
            guard elapsed > 0 else { return 1 }
            guard elapsed < duration else { return 0 }
            let frame = elapsed / MotionSampling.step
            let time = floor(frame) * MotionSampling.step
            let a = shape.sample(at: time).position
            let b = shape.sample(at: time + MotionSampling.step).position
            return a + (b - a) * (frame - floor(frame))
        }
        let start = offset(at: 0, index: index)
        return start == 0 ? 0 : offset(at: elapsed, index: index) / start
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.physics == rhs.physics && lhs.springs == rhs.springs && lhs.drops == rhs.drops
            && (lhs.shape == nil) == (rhs.shape == nil)
    }
}

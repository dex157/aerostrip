import Foundation

/// Top to bottom, Y up. A new top card is airborne until contact. All other
/// cards make room from t=0, including those that start at their destination.
package struct StripShiftPlan: Equatable, Sendable {
    package let duration: TimeInterval
    package let drop: StripDropInMotion?
    package let physics: MotionPhysics
    /// -1 plays the plan upside down, for a strip pinned to the top.
    private var direction: CGFloat = 1
    private let springs: StripSprings
    private let shape: SpringPlan?
    private let first: Int

    init(physics: MotionPhysics, offsets: [CGFloat], dropHeight: CGFloat, reshaping: Bool,
         contacts: [StripClearance], velocities: [CGFloat]) {
        self.physics = physics
        let falling = dropHeight.isFinite && dropHeight > 0 && !offsets.isEmpty
        first = falling ? 1 : 0
        let x = offsets.dropFirst(first).map { $0.isFinite ? Double($0) : 0 }
        shape = reshaping && !x.isEmpty ? SpringPlan(physics, role: .cardShift, start: 1, target: 0) : nil
        // The airborne top card is independent until impact.
        let pairs = Array(contacts.dropFirst(first))
        let speeds = velocities.dropFirst(first).map { $0.isFinite ? Double($0) : 0 }
        var liveDrop: StripDropInMotion?
        var ceiling: ((Double, Double) -> Double)?
        if falling, let pair = contacts.first, let offset = x.first {
            let height = max(dropHeight, pair.minimumDropHeight(over: offset, remaining: shape == nil ? 0 : 1))
            let fall = StripDropInMotion(physics: physics, height: height)
            liveDrop = fall
            let allowance = max(0, pair.minimum(at: 0))
            let lastAirborneSample = floor(fall.duration / MotionSampling.step) * MotionSampling.step
            ceiling = { time, remaining in
                // The sample interval straddling contact must also clear the
                // landed card. Later rebounds still see the same boundary.
                let y = time >= lastAirborneSample ? 0 : fall.offset(at: time)
                return y - pair.minimum(at: remaining, dropOffset: y) + allowance
            }
        }
        springs = StripSprings(physics, offsets: x, velocities: speeds,
                               contacts: pairs, shape: shape, ceiling: ceiling)
        // A single card has no neighboring pair.
        drop = falling ? liveDrop ?? StripDropInMotion(physics: physics, height: dropHeight) : nil
        duration = max(springs.duration, shape?.settleTime ?? 0, drop?.duration ?? 0)
    }

    func mirrored() -> StripShiftPlan {
        var copy = self
        copy.direction = -direction
        return copy
    }

    package func offset(at elapsed: TimeInterval, index: Int) -> CGFloat {
        if index == 0, let drop { return direction * drop.offset(at: elapsed) }
        return direction * springs.state(index - first, at: elapsed).position
    }

    package func velocity(at elapsed: TimeInterval, index: Int) -> CGFloat {
        guard elapsed >= 0, elapsed < duration else { return 0 }
        if index == 0, let drop { return elapsed < drop.duration ? -direction * drop.speed(at: elapsed) : 0 }
        return direction * springs.state(index - first, at: elapsed).velocity
    }

    /// Projection and rank scale have their own spring when the shape changes.
    /// A neighbor can push a nearly stationary card much farther than its initial
    /// displacement, so dividing by that displacement would magnify the shear.
    package func remaining(at elapsed: TimeInterval, index: Int) -> CGFloat {
        if index >= first, let shape {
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
        lhs.physics == rhs.physics && lhs.springs == rhs.springs && lhs.drop == rhs.drop
            && (lhs.shape == nil) == (rhs.shape == nil)
    }
}

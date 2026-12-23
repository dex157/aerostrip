import Foundation

/// Snapshot contents and aspect ratios may change while a card is airborne.
/// Only a new plan, different slots or a changed panel supersede the clock.
struct StripShiftPlayback {
    let plan: StripShiftPlan
    private(set) var start: TimeInterval
    let resumed: Bool
    /// Whether the cards were at rest. A moving pose is inherited at sampling time, so its motion cannot start later.
    private let startsFromRest: Bool

    /// Restarts the clock at `time` if the motion can wait for it. Returns whether it did.
    mutating func publish(at time: TimeInterval) -> Bool {
        guard startsFromRest else { return false }
        start = time
        return true
    }

    /// `old` and `new` share the panel.
    init?(plan: StripShiftPlan?, now: TimeInterval, previous: Self?, from old: StripLayout, to new: StripLayout) {
        if let plan {
            self.plan = plan
            start = now
            resumed = false
            startsFromRest = previous.map { now >= $0.start + $0.plan.duration } ?? true
        } else {
            guard let previous, old.slots.count == new.slots.count,
                  zip(old.slots, new.slots).allSatisfy({ $0.key == $1.key && $0.centerY == $1.centerY }) else { return nil }
            self.plan = previous.plan
            start = previous.start
            resumed = true
            startsFromRest = false
        }
        guard now < start + self.plan.duration else { return nil }
    }
}

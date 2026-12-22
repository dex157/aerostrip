import Foundation

/// Snapshot contents and aspect ratios may change while a card is airborne.
/// Only a new plan, different slots or a changed panel supersede the clock.
package struct StripShiftPlayback {
    package let plan: StripShiftPlan
    package private(set) var start: TimeInterval
    package let resumed: Bool

    /// A retarget inherits a moving pose at sampling time.
    package mutating func publish(at time: TimeInterval, sampledAt now: TimeInterval,
                                  previous: Self?, inheritedDrop: Bool) -> TimeInterval {
        guard !resumed, !inheritedDrop,
              previous.map({ now >= $0.start + $0.plan.duration }) ?? true else { return now }
        start = time
        return time
    }

    package init?(plan: StripShiftPlan?, now: TimeInterval, previous: Self?, from old: StripLayout, to new: StripLayout) {
        if let plan {
            self.plan = plan
            start = now
            resumed = false
        } else {
            guard let previous, old.sharesPanel(with: new),
                  old.slots.count == new.slots.count,
                  zip(old.slots, new.slots).allSatisfy({ $0.key == $1.key && $0.centerY == $1.centerY }) else { return nil }
            self.plan = previous.plan
            start = previous.start
            resumed = true
        }
        guard now < start + self.plan.duration else { return nil }
    }
}

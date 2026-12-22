import Foundation

/// The part of a strip shift still to play, sampled once for the card, its shear and its decorations.
package struct StripShiftTimeline {
    package let plan: StripShiftPlan?
    package let resumed: Bool
    /// Time already played of a resumed plan. The first key is the displayed pose, even between two ticks.
    package let elapsed: TimeInterval
    package let duration: TimeInterval
    /// Sampling times on the plan's clock. Empty at rest.
    package let times: [TimeInterval]
    /// Positions of `times` from 0 to 1, or nil when they are evenly spaced.
    package let keyTimes: [Double]?

    package init(_ playback: StripShiftPlayback?, now: TimeInterval) {
        plan = playback?.plan
        resumed = playback?.resumed == true
        guard let playback else {
            (elapsed, duration, times, keyTimes) = (0, 0, [], nil)
            return
        }
        let elapsed = now - playback.start
        let duration = max(0, playback.plan.duration - elapsed)
        let steps = duration > 0 ? max(16, Int((duration * MotionSampling.rate).rounded(.up))) : 0
        var times = steps > 0 ? (0...steps).map { elapsed + duration * Double($0) / Double(steps) } : []
        var keyTimes: [Double]?
        // A drop can land between two samples while its neighbors keep moving.
        // Give every layer the same contact key so interpolation ends at impact.
        if let contact = playback.plan.drop?.duration, contact > elapsed, contact < elapsed + duration,
           let i = times.firstIndex(where: { $0 >= contact }), i > 0, min(times[i] - contact, contact - times[i - 1]) > 1e-7 {
            times.insert(contact, at: i)
            keyTimes = times.map { ($0 - elapsed) / duration }
        }
        (self.elapsed, self.duration, self.times, self.keyTimes) = (elapsed, duration, times, keyTimes)
    }

    /// Time from now to each sample, with a single sample at rest.
    package var delays: [TimeInterval] { times.isEmpty ? [0] : times.map { $0 - elapsed } }
}

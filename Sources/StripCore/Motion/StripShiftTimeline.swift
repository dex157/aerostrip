import Foundation

/// The part of a strip shift still to play, sampled once for the card, its shear and its decorations.
struct StripShiftTimeline {
    let plan: StripShiftPlan?
    let resumed: Bool
    /// Time already played of a resumed plan. The first key is the displayed pose, even between two ticks.
    let elapsed: TimeInterval
    /// Evenly spaced sampling times on the plan's clock. Empty at rest.
    let times: [TimeInterval]

    init(_ playback: StripShiftPlayback?, now: TimeInterval) {
        plan = playback?.plan
        resumed = playback?.resumed == true
        guard let playback else {
            (elapsed, times) = (0, [])
            return
        }
        let elapsed = now - playback.start
        let duration = max(0, playback.plan.duration - elapsed)
        let steps = duration > 0 ? max(16, Int((duration * MotionSampling.rate).rounded(.up))) : 0
        let times = steps > 0 ? (0...steps).map { elapsed + duration * Double($0) / Double(steps) } : []
        (self.elapsed, self.times) = (elapsed, times)
    }

    /// Time from now to each sample.
    var delays: [TimeInterval] { times.map { $0 - elapsed } }
}

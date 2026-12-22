import Foundation

/// A row of equal masses, each tethered to its target and linked to both neighbors.
/// Coordinates are displacements from rest, in points.
struct StripSprings: Equatable, Sendable {
    /// Displacements below this count as rest.
    private static let tolerance = 0.05
    private let tracks: [[Double]]
    var duration: TimeInterval { Double((tracks.first?.count ?? 1) - 1) * MotionSampling.step }

    init(_ physics: MotionPhysics, offsets: [Double], velocities: [Double],
         contacts: [StripClearance], shape: SpringPlan?, ceiling: ((Double, Double) -> Double)?) {
        let omega = sqrt(physics.stiffness / physics.mass) * SpringPlan.Role.cardShift.frequencyScale
        let damping = 2 * physics.dampingRatio * omega
        let stiffness = omega * omega
        let coupling = stiffness * 0.6
        var x = offsets
        var v = velocities
        // An overlap already present in the input is a placement correction,
        // not an impact over the first 1/240 s. Keep the initial velocities.
        if !contacts.isEmpty {
            Self.resolveContacts(contacts, remaining: shape == nil ? 0 : 1, x: &x, v: &v, dt: nil)
        }
        // A vacated rank changes the intended spacing between real cards.
        // Follow that spacing with the same free spring as the row. Only
        // motion relative to it (carried velocity or impact) strains a link.
        let initial = x
        var free = contacts.isEmpty ? 0.0 : 1.0
        var freeVelocity = 0.0
        var samples = x.map { [$0] }
        // Semi-implicit Euler, two substeps per sample. Even the fastest alternating
        // mode at the stiffest/lightest setting has omega * dt below 0.2.
        let dt = MotionSampling.step / 2
        let reshapeUntil = contacts.isEmpty && ceiling == nil ? 0 : shape?.settleTime ?? 0
        for frame in 0..<240 {
            guard Double(frame) * MotionSampling.step < reshapeUntil ||
                    x.indices.contains(where: { hypot(x[$0], v[$0] / omega) > Self.tolerance }) else { break }
            for substep in 1...2 {
                for i in x.indices {
                    func strain(_ neighbor: Int) -> Double {
                        x[neighbor] - x[i] - (initial[neighbor] - initial[i]) * free
                    }
                    let above = i > 0 ? strain(i - 1) : 0
                    let below = i + 1 < x.count ? strain(i + 1) : 0
                    v[i] += (coupling * (above + below) - stiffness * x[i] - damping * v[i]) * dt
                }
                freeVelocity -= (stiffness * free + damping * freeVelocity) * dt
                free += freeVelocity * dt
                for i in x.indices { x[i] += v[i] * dt }
                if !contacts.isEmpty || ceiling != nil {
                    let time = Double(frame * 2 + substep) * dt
                    let remaining = shape?.sample(at: time).position ?? 0
                    // Centers interpolate linearly between samples, but the
                    // projected gap does not. Reserve half the solver's spatial
                    // tolerance while the edges are changing, never at rest.
                    let margin = remaining == 0 ? 0 : Self.tolerance / 2
                    Self.resolveContacts(contacts, remaining: remaining, x: &x, v: &v, dt: dt, margin: margin,
                                         ceiling: ceiling?(time, remaining))
                }
            }
            for i in x.indices { samples[i].append(x[i]) }
        }
        for i in x.indices { samples[i][samples[i].count - 1] = 0 }
        tracks = samples
    }

    /// Equal-mass inelastic contact. Subtract the required separations, then
    /// pool adjacent overlapping groups at their mean (isotonic regression).
    /// The equal and opposite corrections also transfer momentum for the next step.
    private static func resolveContacts(_ contacts: [StripClearance], remaining: Double,
                                        x: inout [Double], v: inout [Double], dt: Double?, margin: Double = 0,
                                        ceiling: Double? = nil) {
        var shifts = [0.0]
        for pair in contacts {
            shifts.append(shifts.last! + pair.minimum(at: remaining) + margin)
        }
        var groups: [(mean: Double, count: Int)] = []
        for i in x.indices {
            var mean = x[i] + shifts[i]
            var count = 1
            while let above = groups.last, above.mean < mean {
                groups.removeLast()
                count += above.count
                mean += (above.mean - mean) * Double(above.count) / Double(count)
            }
            groups.append((mean, count))
        }
        var start = 0
        for group in groups {
            // The falling card is prescribed. Bound the pooled row from
            // above, carrying the correction through every touching neighbor.
            let mean = min(group.mean, ceiling ?? .infinity)
            if group.count > 1 || mean < group.mean {
                for i in start..<(start + group.count) {
                    let corrected = mean - shifts[i]
                    if let dt {
                        // Only the equal-mass solve exchanges momentum. At the
                        // ceiling stop upward motion without kicking the row down.
                        v[i] += (group.mean - shifts[i] - x[i]) / dt
                        if mean < group.mean { v[i] = min(0, v[i]) }
                    }
                    x[i] = corrected
                }
            }
            start += group.count
        }
    }

    func state(_ index: Int, at elapsed: TimeInterval) -> (position: Double, velocity: Double) {
        guard tracks.indices.contains(index), elapsed < duration else { return (0, 0) }
        let track = tracks[index]
        let frame = max(0, elapsed) / MotionSampling.step
        let i = min(Int(frame), track.count - 2)
        let t = frame - Double(i)
        let delta = track[i + 1] - track[i]
        return (track[i] + delta * t, delta / MotionSampling.step)
    }
}

import Foundation

/// A row of equal masses, each tethered to its target and linked to both neighbors.
/// Coordinates are displacements from rest, in points.
struct StripSprings: Equatable, Sendable {
    /// A falling card is pulled no harder than by a card spring stretched by this share of a drop. It gathers speed like
    /// a fall and slows down before its place, instead of hitting the row.
    private static let fallPull = 0.08
    /// Displacements below this count as rest.
    private static let tolerance = 0.05
    private let tracks: [[Double]]
    var duration: TimeInterval { Double((tracks.first?.count ?? 1) - 1) * MotionSampling.step }

    init(_ physics: MotionPhysics, offsets: [Double], velocities: [Double],
         contacts: [StripClearance], shape: SpringPlan?, drops: Bool) {
        let omega = sqrt(physics.stiffness / physics.mass) * SpringPlan.Role.cardShift.frequencyScale
        let damping = 2 * physics.dampingRatio * omega
        let stiffness = omega * omega
        let coupling = stiffness * 0.6
        let pull = Self.fallPull * Double(StripShiftPlan.dropHeight) * stiffness
        // The first card of the row that holds on to its neighbors. A falling one only touches them.
        let linked = drops ? 1 : 0
        var x = offsets
        var v = velocities
        // Cards can overlap at the start: a new one appears among those still in the air. Let them part along with the
        // row, so that no visible card jumps.
        let overlaps = zip(contacts.indices, Self.separations(contacts, remaining: shape == nil ? 0 : 1, x: x, drops: drops)).map {
            max(0, $1 - (x[$0] - x[$0 + 1]))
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
        let reshapeUntil = contacts.isEmpty ? 0 : shape?.settleTime ?? 0
        for frame in 0..<240 {
            guard Double(frame) * MotionSampling.step < reshapeUntil ||
                    x.indices.contains(where: { hypot(x[$0], v[$0] / omega) > Self.tolerance }) else { break }
            for substep in 1...2 {
                for i in x.indices {
                    func strain(_ neighbor: Int) -> Double {
                        x[neighbor] - x[i] - (initial[neighbor] - initial[i]) * free
                    }
                    let above = i > linked ? strain(i - 1) : 0
                    let below = i >= linked && i + 1 < x.count ? strain(i + 1) : 0
                    let force = coupling * (above + below) - stiffness * x[i] - damping * v[i]
                    v[i] += (i < linked ? max(force, -pull) : force) * dt
                }
                freeVelocity -= (stiffness * free + damping * freeVelocity) * dt
                free += freeVelocity * dt
                for i in x.indices { x[i] += v[i] * dt }
                if !contacts.isEmpty {
                    let time = Double(frame * 2 + substep) * dt
                    let remaining = shape?.sample(at: time).position ?? 0
                    // Centers interpolate linearly between samples, but the
                    // projected gap does not. Reserve half the solver's spatial
                    // tolerance while the edges are changing, never at rest.
                    let margin = remaining == 0 ? 0 : Self.tolerance / 2
                    let separations = zip(Self.separations(contacts, remaining: remaining, x: x, drops: drops), overlaps).map {
                        $0 + margin - $1 * max(0, free)
                    }
                    Self.resolveContacts(separations, x: &x, v: &v, dt: dt)
                }
            }
            for i in x.indices { samples[i].append(x[i]) }
        }
        for i in x.indices { samples[i][samples[i].count - 1] = 0 }
        tracks = samples
    }

    /// How far each card has to stay above the next one. The falling card is sheared by its height.
    private static func separations(_ contacts: [StripClearance], remaining: Double, x: [Double], drops: Bool) -> [Double] {
        contacts.enumerated().map { i, pair in
            pair.minimum(at: remaining, dropOffset: drops && i == 0 ? x[0] : nil)
        }
    }

    /// Equal-mass inelastic contact. Subtract the required separations, then
    /// pool adjacent overlapping groups at their mean (isotonic regression).
    /// The equal and opposite corrections also transfer momentum for the next step.
    private static func resolveContacts(_ separations: [Double], x: inout [Double], v: inout [Double], dt: Double) {
        var shifts = [0.0]
        for separation in separations { shifts.append(shifts.last! + separation) }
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
            if group.count > 1 {
                for i in start..<(start + group.count) {
                    let corrected = group.mean - shifts[i]
                    v[i] += (corrected - x[i]) / dt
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

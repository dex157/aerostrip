import Foundation

/// Required upper-minus-lower displacement over the shared X range.
struct StripClearance {
    private struct Edge {
        let start: SIMD4<Double>
        let end: SIMD4<Double>
        let anchor: CGPoint

        init(_ slot: StripSlotGeometry, old: StripSlotGeometry?, projection: StripProjection, pin: SlotQuad?, left: Int, right: Int) {
            func points(_ geometry: StripSlotGeometry, _ transform: StripProjection) -> SIMD4<Double> {
                let a = transform.apply(geometry.panelQuad[left])
                let b = transform.apply(geometry.panelQuad[right])
                let dy = slot.centerY - geometry.centerY
                return SIMD4(a.x, a.y + dy, b.x, b.y + dy)
            }
            if let pin {
                let corners = StripSlotShift.pinnedCorners(pin, in: slot)
                let a = corners[left], b = corners[right]
                start = SIMD4(a.x, a.y, b.x, b.y)
            } else {
                start = points(old ?? slot, projection)
            }
            end = points(slot, .identity)
            anchor = CGPoint(x: slot.panelQuad[1].x, y: (slot.panelQuad[1].y + slot.panelQuad[2].y) / 2)
        }

        func swaying(at remaining: Double, projection sway: StripProjection) -> SIMD4<Double> {
            let edge = points(at: remaining)
            let a = sway.apply(CGPoint(x: edge.x - anchor.x, y: edge.y - anchor.y))
            let b = sway.apply(CGPoint(x: edge.z - anchor.x, y: edge.w - anchor.y))
            return SIMD4(a.x + anchor.x, a.y + anchor.y, b.x + anchor.x, b.y + anchor.y)
        }

        func points(at remaining: Double) -> SIMD4<Double> {
            end + (start - end) * remaining
        }
    }

    private let edges: (bottom: Edge, top: Edge)?
    var hasGeometry: Bool { edges != nil }
    private let dropSkew: SIMD4<Double>
    private let previewOffset: Double
    let timeToContact: TimeInterval

    init(above: StripSlotGeometry, below: StripSlotGeometry,
         oldAbove: StripSlotGeometry?, oldBelow: StripSlotGeometry?,
         aboveProjection: StripProjection = .identity, belowProjection: StripProjection = .identity,
         abovePin: SlotQuad? = nil, belowPin: SlotQuad? = nil, timeToContact: TimeInterval = 0) {
        self.timeToContact = timeToContact
        edges = (Edge(above, old: oldAbove, projection: aboveProjection, pin: abovePin, left: 0, right: 1),
                 Edge(below, old: oldBelow, projection: belowProjection, pin: belowPin, left: 3, right: 2))
        // StripSlotShift shears only the far edge of the incoming card.
        let skew = -above.centerConvergence
        dropSkew = above.screenQuad.onLeft ? SIMD4(0, 0, 0, skew) : SIMD4(0, skew, 0, 0)
        previewOffset = 0
    }

    init(touchingAt offset: Double) {
        timeToContact = 0
        edges = nil
        dropSkew = .zero
        previewOffset = max(0, offset)
    }

    func minimum(at remaining: Double, dropOffset: Double? = nil) -> Double {
        let required = separations(at: remaining, dropOffset: dropOffset)
        return max(required.x, required.y)
    }

    // A rapid repeat can find the previous drop still above the top slot.
    // Raise only the unseen new card. At each end of the shared span the
    // gap is affine in drop height, including the far edge's shear.
    func minimumDropHeight(over offset: Double, remaining: Double) -> Double {
        let start = separations(at: remaining, dropOffset: 0)
        let unit = separations(at: remaining, dropOffset: 1)
        let heights = (offset + start) / (1 + start - unit)
        return max(heights.x, heights.y)
    }

    private func separations(at remaining: Double, dropOffset: Double?) -> SIMD2<Double> {
        guard let edges else { return SIMD2(repeating: max(0, previewOffset * remaining)) }
        // Width changes with rank. Interpolate the corners before measuring
        // the gap, since the common span and both slopes change in flight.
        let bottom = dropOffset.map { edges.bottom.end + dropSkew * $0 } ?? edges.bottom.points(at: remaining)
        let top = edges.top.points(at: remaining)
        return separations(bottom, top)
    }

    func projections(for landing: StripLandingMotion, distance: Int, scale: Double) -> [StripProjection] {
        guard let edges else { return [] }
        let edge = distance == 0 ? edges.bottom.end : edges.top.end
        return landing.angles(atDistance: distance).map {
            landing.projection(angle: $0, width: edge.z - edge.x, sizeScale: scale)
        }
    }

    func minimum(at remaining: Double, first: Bool, above: StripProjection, below: StripProjection) -> Double {
        guard let edges else { return 0 }
        // The wrapper rotates about the resting right edge after the rank
        // projection. Its vertical translation is applied last.
        let bottom = edges.bottom.swaying(at: first ? 0 : remaining, projection: above)
        let top = edges.top.swaying(at: remaining, projection: below)
        let required = separations(bottom, top)
        return max(required.x, required.y)
    }

    private func separations(_ bottom: SIMD4<Double>, _ top: SIMD4<Double>) -> SIMD2<Double> {
        let left = max(bottom.x, top.x), right = min(bottom.z, top.z)
        guard left < right else { return .zero }
        func heights(_ edge: SIMD4<Double>) -> SIMD2<Double> {
            let slope = (edge.w - edge.y) / (edge.z - edge.x)
            return edge.y + SIMD2(left - edge.x, right - edge.x) * slope
        }
        return heights(top) - heights(bottom)
    }
}

/// A row of equal masses, each tethered to its target and linked to both neighbors.
/// Coordinates are displacements from rest, in points or radians.
struct StripSprings: Equatable, Sendable {
    static let step = 1.0 / 120
    private(set) var tracks: [[Double]]
    private let tangents: [[Double]]?
    var duration: TimeInterval { Double((tracks.first?.count ?? 1) - 1) * Self.step }

    init(_ physics: MotionPhysics, offsets: [Double], velocities: [Double], tolerance: Double,
         contacts: [StripClearance] = [], shape: SpringPlan? = nil,
         ceiling: ((Double, Double) -> Double)? = nil, continuing: Bool = false) {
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
        // Each overlapping pair must be separated by the time both copies
        // land. A later flight elsewhere in the row cannot extend that deadline.
        let deadline = contacts.indices.compactMap { i -> TimeInterval? in
            guard offsets[i] - offsets[i + 1] < x[i] - x[i + 1] - 1e-8 else { return nil }
            return contacts[i].timeToContact
        }.min() ?? 0
        let blendFrames = max(0, floor(deadline / Self.step) - 1)
        // A vacated rank changes the intended spacing between real cards.
        // Follow that spacing with the same free spring as the row. Only
        // motion relative to it (carried velocity or impact) strains a link.
        let initial = x
        var free = contacts.first?.hasGeometry == true ? 1.0 : 0.0
        var freeVelocity = 0.0
        var samples = x.map { [$0] }
        var rates = continuing ? v.map { [$0] } : []
        // Semi-implicit Euler, two substeps per sample. Even the fastest alternating
        // mode at the stiffest/lightest setting has omega * dt below 0.2.
        let dt = Self.step / 2
        let reshapeUntil = contacts.isEmpty && ceiling == nil ? 0 : shape?.settleTime ?? 0
        for frame in 0..<240 {
            guard (continuing && frame < 2) || Double(frame) < blendFrames || Double(frame) * Self.step < reshapeUntil ||
                    x.indices.contains(where: { hypot(x[$0], v[$0] / omega) > tolerance }) else { break }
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
                    let margin = remaining == 0 ? 0 : tolerance / 2
                    Self.resolveContacts(contacts, remaining: remaining, x: &x, v: &v, dt: dt, margin: margin,
                                         ceiling: ceiling?(time, remaining))
                }
            }
            for i in x.indices { samples[i].append(x[i]) }
            for i in rates.indices { rates[i].append(v[i]) }
        }
        for i in x.indices { samples[i][samples[i].count - 1] = 0 }
        // Two airborne copies can aim at the same virtual slot. Solve the
        // separated row immediately, but introduce its placement correction
        // smoothly under the flights. Finish one sample before both land.
        if deadline > 0 {
            let span = max(1, blendFrames)
            for i in samples.indices {
                let delta = offsets[i] - samples[i][0]
                for frame in samples[i].indices.dropLast() where Double(frame) < span {
                    let t = Double(frame) / span
                    samples[i][frame] += delta * (1 - t * t * (3 - 2 * t))
                }
            }
        }
        for i in rates.indices { rates[i][rates[i].count - 1] = 0 }
        tangents = continuing ? rates : nil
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

    /// Constrain the rendered samples, without feeding a second impulse into the springs.
    /// Walk down the row so each correction propagates only as far as contact requires.
    mutating func clearLanding(_ landing: StripLandingMotion, at contact: Double, scale: Double,
                               pairs: [StripClearance], shape: SpringPlan?) {
        guard landing.duration > 0, let top = pairs.first else { return }
        var above = top.projections(for: landing, distance: 0, scale: scale)
        let first = Int(ceil(contact / Self.step))
        let remaining = above.indices.map { shape?.sample(at: Double(first + $0) * Self.step).position ?? 0 }
        for (i, pair) in pairs.enumerated() {
            let below = pair.projections(for: landing, distance: i + 1, scale: scale)
            let allowance = max(0, pair.minimum(at: 0))
            for k in above.indices.dropLast() {
                let frame = first + k
                let r = remaining[k]
                let upper = i > 0 && tracks[i - 1].indices.contains(frame) ? tracks[i - 1][frame] : 0
                let lower = tracks[i].indices.contains(frame) ? tracks[i][frame] : 0
                // The sway grid starts at impact, between two shift samples.
                // Bound each shift sample by the two adjacent sway keys.
                let base = pair.minimum(at: r, dropOffset: i == 0 ? 0 : nil)
                let swaying = max(pair.minimum(at: r, first: i == 0, above: above[k], below: below[k]),
                                  pair.minimum(at: r, first: i == 0, above: above[k + 1], below: below[k + 1]))
                // Allow for nonlinear interpolation of projected corners. Fade
                // the subpixel margin with the pulse so it vanishes at rest.
                let extra = max(0, swaying - base)
                let bound = base + extra + min(0.001, extra) - allowance
                guard lower > upper - bound + 1e-10 else { continue }
                if tracks[i].count <= frame + 1 {
                    for j in tracks.indices {
                        tracks[j].append(contentsOf: repeatElement(0, count: first + above.count - tracks[j].count))
                    }
                }
                tracks[i][frame] = upper - bound
            }
            above = below
        }
    }

    func sample(_ index: Int, at elapsed: TimeInterval) -> Double {
        state(index, at: elapsed).position
    }

    fileprivate func state(_ index: Int, at elapsed: TimeInterval, incoming: Bool = false) -> (position: Double, velocity: Double) {
        guard tracks.indices.contains(index), elapsed < duration else { return (0, 0) }
        let track = tracks[index]
        let frame = max(0, elapsed) / Self.step
        let i = min(Int(frame), track.count - 2)
        let t = frame - Double(i)
        let delta = track[i + 1] - track[i]
        guard let rates = tangents?[index] else {
            // At a keyframe carry the incoming slope of the linear strip animation.
            let previous = incoming && t < 1e-8 && i > 0 ? i - 1 : i
            return (track[i] + delta * t, (track[previous + 1] - track[previous]) / Self.step)
        }
        // Hermite interpolation preserves the inherited velocity even on a second
        // edit between solver ticks. Live strip keyframes remain linear.
        let a = rates[i] * Self.step
        let b = 3 * delta - 2 * a - rates[i + 1] * Self.step
        let c = a + rates[i + 1] * Self.step - 2 * delta
        return (track[i] + t * (a + t * (b + t * c)), (a + t * (2 * b + 3 * t * c)) / Self.step)
    }
}

/// Top to bottom, Y up. A new top card is airborne until contact. All other
/// cards make room from t=0, including those that start at their destination.
public struct StripShiftPlan: Equatable, Sendable {
    public let duration: TimeInterval
    public let drop: StripDropInMotion?
    package let physics: MotionPhysics
    package private(set) var landing: StripLandingMotion?
    /// AeroStrip: -1 plays the plan upside down, for a strip pinned to the top.
    package private(set) var direction: CGFloat = 1

    package func mirrored() -> StripShiftPlan {
        var copy = self
        copy.direction = -direction
        copy.landing = landing?.mirrored()
        return copy
    }
    private let springs: StripSprings
    private let shape: SpringPlan?
    private let first: Int

    init(physics: MotionPhysics, offsets: [CGFloat], dropHeight: CGFloat, reshaping: Bool,
         contacts: [StripClearance], velocities: [CGFloat]? = nil, swayStrength: CGFloat = 0) {
        self.physics = physics
        let falling = dropHeight.isFinite && dropHeight > 0 && !offsets.isEmpty
        first = falling ? 1 : 0
        let x = offsets.dropFirst(first).map { $0.isFinite ? Double($0) : 0 }
        shape = reshaping && !x.isEmpty ? SpringPlan(physics, role: .cardShift, start: 1, target: 0) : nil
        // The airborne top card is independent until impact. For a preview
        // without geometry reserve the entire rank change as clearance.
        var pairs = Array(contacts.dropFirst(first))
        if contacts.isEmpty && falling && reshaping {
            pairs = zip(x, x.dropFirst()).map { StripClearance(touchingAt: $0 - $1) }
        }
        let speeds = velocities?.dropFirst(first).map { $0.isFinite ? Double($0) : 0 }
        var liveDrop: StripDropInMotion?
        var ceiling: ((Double, Double) -> Double)?
        if falling, let pair = contacts.first, pair.hasGeometry, let offset = x.first {
            let height = max(dropHeight, pair.minimumDropHeight(over: offset, remaining: shape == nil ? 0 : 1))
            let fall = StripDropInMotion(physics: physics, height: height)
            liveDrop = fall
            let allowance = max(0, pair.minimum(at: 0))
            let lastAirborneSample = floor(fall.duration / StripSprings.step) * StripSprings.step
            ceiling = { time, remaining in
                // The sample interval straddling contact must also clear the
                // landed card. Later rebounds still see the same boundary.
                let y = time >= lastAirborneSample ? 0 : fall.offset(at: time)
                return y - pair.minimum(at: remaining, dropOffset: y) + allowance
            }
        }
        var row = StripSprings(physics, offsets: x, velocities: speeds ?? Array(repeating: 0, count: x.count),
                               tolerance: 0.05, contacts: pairs, shape: shape, ceiling: ceiling)
        landing = liveDrop.map { StripLandingMotion(dropIn: $0, neighborsBelow: x.count, swayStrength: swayStrength) }
        if let landing, let liveDrop {
            row.clearLanding(landing, at: liveDrop.duration, scale: dropHeight / StripDropInMotion.height,
                             pairs: contacts, shape: shape)
        }
        springs = row
        let clear = max(springs.duration, shape?.settleTime ?? 0)
        // Geometry-free previews still reserve the full neighbor motion.
        drop = falling ? liveDrop ?? StripDropInMotion(physics: physics, height: dropHeight, clearAt: clear) : nil
        duration = max(clear, drop?.duration ?? 0)
    }

    public func offset(at elapsed: TimeInterval, index: Int) -> CGFloat {
        if index == 0, let drop { return direction * drop.offset(at: elapsed) }
        return direction * springs.sample(index - first, at: elapsed)
    }

    package func velocity(at elapsed: TimeInterval, index: Int) -> CGFloat {
        guard elapsed >= 0, elapsed < duration else { return 0 }
        if index == 0, let drop { return elapsed < drop.duration ? -direction * drop.speed(at: elapsed) : 0 }
        return direction * springs.state(index - first, at: elapsed).velocity
    }

    /// Projection and rank scale have their own spring when the shape changes.
    /// A neighbor can push a nearly stationary card much farther than its initial
    /// displacement, so dividing by that displacement would magnify the shear.
    public func remaining(at elapsed: TimeInterval, index: Int) -> CGFloat {
        if index >= first, let shape {
            // Use the same linear interpolation as the constrained centers.
            guard elapsed > 0 else { return 1 }
            guard elapsed < duration else { return 0 }
            let frame = elapsed / StripSprings.step
            let time = floor(frame) * StripSprings.step
            let a = shape.sample(at: time).position
            let b = shape.sample(at: time + StripSprings.step).position
            return a + (b - a) * (frame - floor(frame))
        }
        let start = offset(at: 0, index: index)
        return start == 0 ? 0 : offset(at: elapsed, index: index) / start
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.physics == rhs.physics && lhs.springs == rhs.springs && lhs.drop == rhs.drop
            && (lhs.shape == nil) == (rhs.shape == nil)
    }
}

/// Snapshot contents and aspect ratios may change while a card is airborne.
/// Only a new plan, different slots or a changed panel supersede the clock.
package struct StripShiftPlayback {
    package let plan: StripShiftPlan
    package private(set) var start: TimeInterval
    package let resumed: Bool

    /// A retarget inherits a moving pose at sampling time. A pinned flight also has an
    /// absolute contact deadline, even when its copy attaches during this render.
    package mutating func publish(at time: TimeInterval, sampledAt now: TimeInterval,
                                  previous: Self?, awaitingAttachment: Bool) -> TimeInterval {
        guard !resumed, !awaitingAttachment,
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
            guard let previous, old.panelFrameAppKit == new.panelFrameAppKit, old.onLeft == new.onLeft,
                  old.slots.count == new.slots.count,
                  zip(old.slots, new.slots).allSatisfy({ $0.key == $1.key && $0.centerY == $1.centerY }) else { return nil }
            self.plan = previous.plan
            start = previous.start
            resumed = true
        }
        guard now < start + self.plan.duration else { return nil }
    }
}

/// A change in unread width moves the icons and their counters together.
/// The row keeps following the projected card while this local offset decays.
package struct StripIconSpacing {
    package let width: CGFloat
    private let delta: CGVector
    private static let expansion: TimeInterval = 0.4
    private let duration: TimeInterval
    private let elapsed: TimeInterval

    package init(width: CGFloat, step: CGVector, previous: Self?, oldStep: CGVector, after time: TimeInterval) {
        self.width = width
        if let previous, previous.width == width {
            delta = previous.delta
            duration = previous.duration
            elapsed = previous.elapsed + max(0, time)
        } else {
            let from = previous?.sample(oldStep, at: time) ?? step
            delta = CGVector(dx: from.dx - step.dx, dy: from.dy - step.dy)
            // Give the title a head start on expansion. Retract before it returns.
            duration = delta == .zero ? 0 : (abs(from.dx) < abs(step.dx) ? Self.expansion : 0.13)
            elapsed = 0
        }
    }

    package var remaining: TimeInterval { max(0, duration - elapsed) }

    package func sample(_ step: CGVector, at time: TimeInterval) -> CGVector {
        guard time < remaining else { return step }
        let t = CGFloat((elapsed + max(0, time)) / duration)
        func remainingWeight(_ progress: CGFloat) -> CGFloat {
            let u = min(1, max(0, progress))
            return 1 - u * u * (3 - 2 * u)
        }
        // On expansion follow a shallow arc around the departing title.
        let expanding = duration == Self.expansion
        let x = remainingWeight(expanding ? (t - 0.2) / 0.8 : t)
        let y = remainingWeight(expanding ? t * 2 : t)
        return CGVector(dx: step.dx + x * delta.dx, dy: step.dy + y * delta.dy)
    }
}

/// Downward displacement in the title group's unscaled coordinates.
package struct StripLetterMotion {
    package struct State {
        package var offset: CGFloat
        package var velocity: CGFloat
    }

    package struct Limit {
        package let required: CGFloat
        package let maximum: CGFloat
        let edge: CGFloat

        package init(anchor: CGPoint, ink: CGRect, scale: CGFloat, minimumY: CGFloat,
                     neighbors: [CGRect], own: [CGRect]) {
            let rect = ink.applying(CGAffineTransform(scaleX: scale, y: scale))
            let preferred = CGPoint(x: anchor.x + rect.midX, y: anchor.y + rect.midY)
            let center = StripDecorationAnchors.badgeCenter(
                preferred: preferred, size: rect.size, minimumY: minimumY + rect.midY, avoiding: neighbors,
                clearance: StageStripMath.labelClearance(forDecorationScale: scale), lowerIcons: scale < 1 ? own : [])
            required = (preferred.y - center.y) / scale
            edge = max(required, (anchor.y - minimumY) / scale)
            var floor = minimumY
            for icon in own where icon.maxX >= anchor.x + rect.minX && icon.minX <= anchor.x + rect.maxX {
                floor = max(floor, icon.maxY - rect.minY)
            }
            maximum = max(required, (anchor.y - floor) / scale)
        }
    }

    package private(set) var times: [TimeInterval]
    package private(set) var states: [State] = []

    package func sample(at time: TimeInterval) -> State {
        guard time > 0 else { return states[0] }
        guard let i = times.firstIndex(where: { $0 > time }) else { return states[states.count - 1] }
        let fraction = CGFloat((time - times[i - 1]) / (times[i] - times[i - 1]))
        let a = states[i - 1], b = states[i]
        return State(offset: a.offset + (b.offset - a.offset) * fraction,
                     velocity: a.velocity + (b.velocity - a.velocity) * fraction)
    }

    package init(times: [TimeInterval], limits: [Limit], previous: State?) {
        precondition(times.first == 0 && times.count == limits.count)
        self.times = times
        // Reserve space for the approaching icon. Release it only as the last
        // obstruction recedes, even if the corner is clear at the first key.
        var targets = limits.map(\.required)
        for i in targets.indices.dropLast().reversed() {
            targets[i] = max(targets[i], targets[i + 1])
        }
        // With the flight frequency scale, reach 90% in 160 ms and stop by 231 ms.
        let physics = MotionPhysics(mass: 1, dampingRatio: 0.82, stiffness: 1024)
        var state = previous ?? State(offset: limits[0].required, velocity: 0)
        // Keep the first position continuous if the row changed under the
        // title. Once clear, keep the row as a hard bound.
        var clearingOwnRow = state.offset > limits[0].maximum
        var spring: SpringPlan?
        var began: TimeInterval = 0
        var i = 0
        while i < self.times.count {
            let time = self.times[i]
            let index = min(i, limits.count - 1)
            let limit = limits[index]
            if let plan = spring {
                let value = plan.sample(at: time - began)
                state = State(offset: CGFloat(value.position), velocity: CGFloat(value.velocity))
                // Stop at first contact instead of bouncing back into the icon.
                if plan.start != plan.target && time - began >= plan.readyTime {
                    state = State(offset: CGFloat(plan.target), velocity: 0)
                }
            }
            if state.offset <= limit.maximum { clearingOwnRow = false }
            let maximum = clearingOwnRow ? limit.edge : limit.maximum
            if state.offset < 0 || state.offset > maximum {
                state = State(offset: min(max(state.offset, 0), maximum), velocity: 0)
                spring = nil
            }
            states.append(state)
            let target = min(targets[index], limit.maximum)
            if state.offset == target && state.velocity == 0 {
                spring = nil
            } else if spring?.target != Double(target) {
                began = time
                spring = SpringPlan(physics, role: .stageFlight, start: Double(state.offset),
                                    target: Double(target), initialVelocity: Double(state.velocity))
            }
            if i == self.times.count - 1, spring != nil {
                self.times.append(time + 1.0 / 120)
            }
            i += 1
        }
    }
}

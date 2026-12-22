import CoreGraphics
import Foundation

/// Downward displacement in the title group's unscaled coordinates.
package struct StripLetterMotion {
    package struct State {
        package var offset: CGFloat
        package var velocity: CGFloat
    }

    package struct Limit {
        package let required: CGFloat
        let maximum: CGFloat
        let edge: CGFloat

        init(anchor: CGPoint, ink: CGRect, scale: CGFloat, minimumY: CGFloat,
                     neighbors: [CGRect], own: [CGRect]) {
            let rect = ink.applying(CGAffineTransform(scaleX: scale, y: scale))
            let preferred = CGPoint(x: anchor.x + rect.midX, y: anchor.y + rect.midY)
            let center = clearLetterY(
                preferred: preferred, size: rect.size, minimumY: minimumY + rect.midY, avoiding: neighbors,
                clearance: clearance(forDecorationScale: scale), lowerIcons: scale < 1 ? own : [])
            required = (preferred.y - center) / scale
            edge = max(required, (anchor.y - minimumY) / scale)
            var floor = minimumY
            for icon in own where icon.maxX >= anchor.x + rect.minX && icon.minX <= anchor.x + rect.maxX {
                floor = max(floor, icon.maxY - rect.minY)
            }
            maximum = max(required, (anchor.y - floor) / scale)
        }
    }

    /// The gap around the label tapers from two points to one once the card is at 62% size.
    static func clearance(forDecorationScale scale: CGFloat) -> CGFloat {
        let compression = (1 - scale) / (1 - StripSlotSizing.minimumDecorationScale)
        let denseCompression = (1 - 0.62) / (1 - StripSlotSizing.minimumScale)
        return 2 - min(1, max(0, compression / denseCompression))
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
        // With the letter frequency scale, reach 90% in 160 ms and stop by 231 ms.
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
                spring = SpringPlan(physics, role: .letter, start: Double(state.offset),
                                    target: Double(target), initialVelocity: Double(state.velocity))
            }
            if i == self.times.count - 1, spring != nil {
                self.times.append(time + MotionSampling.step)
            }
            i += 1
        }
    }
}

/// Slide the title down its card only as far as a neighboring decoration requires.
private func clearLetterY(preferred: CGPoint, size: CGSize, minimumY: CGFloat, avoiding neighbors: [CGRect],
                          clearance: CGFloat, lowerIcons: [CGRect]) -> CGFloat {
    let halfWidth = size.width / 2 + clearance
    let halfHeight = size.height / 2 + clearance
    let floor = min(preferred.y, minimumY)
    let row = neighbors.filter {
        $0.maxX > preferred.x - halfWidth && $0.minX < preferred.x + halfWidth
            && $0.minY < preferred.y + halfHeight && $0.maxY > floor - halfHeight
    }
    var y = preferred.y
    for rect in row.sorted(by: { $0.maxY > $1.maxY }) where y + halfHeight > rect.minY && y - halfHeight < rect.maxY {
        y = max(floor, rect.minY - halfHeight)
    }
    // In a compressed card, give up the upper gap if the title touches the icon row below.
    if clearance < 2, y < preferred.y, lowerIcons.contains(where: {
        $0.maxX >= preferred.x - size.width / 2 && $0.minX <= preferred.x + size.width / 2
            && $0.maxY >= y - size.height / 2 && $0.minY <= y + size.height / 2
    }) {
        return clearLetterY(preferred: preferred, size: size, minimumY: minimumY, avoiding: neighbors, clearance: 0, lowerIcons: [])
    }
    return y
}

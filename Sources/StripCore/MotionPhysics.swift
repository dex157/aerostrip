import CoreGraphics
import Foundation

/// Shared physical settings. Presets are inferred, never persisted separately.
public struct MotionPhysics: Hashable, Sendable {

    public static let massRange = 0.65...1.5
    public static let dampingRatioRange = 0.55...1.0
    public static let stiffnessRange = 900.0...1800.0

    public static let balanced = MotionPhysics(mass: 1, dampingRatio: 0.85, stiffness: 1296)

    public var mass: Double { didSet { mass = Self.clamp(mass, Self.massRange, 1) } }
    public var dampingRatio: Double { didSet { dampingRatio = Self.clamp(dampingRatio, Self.dampingRatioRange, 0.85) } }
    public var stiffness: Double { didSet { stiffness = Self.clamp(stiffness, Self.stiffnessRange, 1296) } }

    public init(mass: Double, dampingRatio: Double, stiffness: Double) {
        self.mass = Self.clamp(mass, Self.massRange, 1)
        self.dampingRatio = Self.clamp(dampingRatio, Self.dampingRatioRange, 0.85)
        self.stiffness = Self.clamp(stiffness, Self.stiffnessRange, 1296)
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

/// One scalar axis (points, radians or unit progress), with velocity in the same units per second.
public struct SpringPlan: Sendable {
    public enum Role: Sendable {
        case window, stageFlight, cardShift

        var frequencyScale: Double {
            switch self {
            case .window: 1
            case .stageFlight: 0.6
            case .cardShift: 0.45
            }
        }
    }

    public let physics: MotionPhysics
    public let start: Double
    public let target: Double
    public let initialVelocity: Double
    /// First target crossing, or arrival within 0.1% for an asymptotic approach.
    public let readyTime: TimeInterval
    /// Both displacement and velocity have decayed. Samples from here on are exact.
    public let settleTime: TimeInterval

    private let omega: Double
    private let frequency: Double

    public init(_ physics: MotionPhysics = .balanced, role: Role, start: Double = 0,
                target: Double = 1, initialVelocity: Double = 0) {
        self.init(physics, role: role, state: (Self.safe(start), Self.safe(initialVelocity)), target: target)
    }

    // Leave headroom for differences, velocity and energy even for corrupt inputs.
    private static func safe(_ value: Double) -> Double {
        value.isFinite ? min(max(value, -1e150), 1e150) : 0
    }

    // A sampled state can legitimately exceed the input limits during overshoot.
    private init(_ physics: MotionPhysics, role: Role, state: (position: Double, velocity: Double), target: Double) {
        self.physics = physics
        self.start = state.position
        self.target = Self.safe(target)
        self.initialVelocity = state.velocity
        let omega = (physics.stiffness / physics.mass).squareRoot() * role.frequencyScale
        self.omega = omega
        let ratio = physics.dampingRatio
        let frequency = omega * (1 - ratio * ratio).squareRoot()
        self.frequency = frequency
        let x = self.start - self.target
        let v = self.initialVelocity
        let amplitude = hypot(x, v / omega)
        guard amplitude > 0 else {
            readyTime = 0
            settleTime = 0
            return
        }

        // Mechanical energy decreases monotonically. Find the threshold once, independent of frame rate.
        let rest = Self.firstTime(upTo: 1.6) { time in
            let state = Self.solve(x, v, omega, ratio, frequency, time)
            return hypot(state.offset, state.velocity / omega) <= amplitude * 0.001
        }
        settleTime = rest
        guard x != 0 else {
            readyTime = 0
            return
        }

        // Bracket only the first zero, including a possible crossing under critical damping.
        let slope = v + ratio * omega * x
        let crossing = frequency > 0
            ? atan2(abs(x) * frequency, x > 0 ? -slope : slope) / frequency
            : (x * slope < 0 ? -x / slope : .infinity)
        if crossing <= rest {
            readyTime = crossing
        } else {
            readyTime = Self.firstTime(upTo: rest) { time in
                abs(Self.solve(x, v, omega, ratio, frequency, time).offset) <= abs(x) * 0.001
            }
        }
    }

    public func sample(at time: TimeInterval) -> (position: Double, velocity: Double) {
        guard time > 0 else { return (start, initialVelocity) }
        guard time < settleTime else { return (target, 0) }
        let state = Self.solve(start - target, initialVelocity, omega, physics.dampingRatio, frequency, time)
        return (target + state.offset, state.velocity)
    }

    private static func firstTime(upTo limit: Double, satisfying predicate: (Double) -> Bool) -> Double {
        var low = 0.0
        var high = limit
        for _ in 0..<32 {
            let mid = (low + high) / 2
            if predicate(mid) { high = mid } else { low = mid }
        }
        return high
    }

    // Exact damped oscillator. sin(f t) / f tends to t at critical damping.
    private static func solve(_ x: Double, _ v: Double, _ omega: Double, _ ratio: Double,
                              _ frequency: Double, _ time: Double) -> (offset: Double, velocity: Double) {
        let decay = ratio * omega
        let envelope = exp(-decay * time)
        let c = cos(frequency * time)
        let s = frequency == 0 ? time : sin(frequency * time) / frequency
        return (envelope * (x * c + (v + decay * x) * s),
                envelope * (v * c - (decay * v + omega * omega * x) * s))
    }
}

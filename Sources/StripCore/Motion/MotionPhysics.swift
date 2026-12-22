/// How often motion is sampled.
enum MotionSampling {
    static let rate = 120.0
    static let step = 1 / rate
}

/// Shared physical settings, kept within the range the solver is stable in.
package struct MotionPhysics: Equatable, Sendable {
    private static let massRange = 0.65...1.5
    private static let dampingRatioRange = 0.55...1.0
    private static let stiffnessRange = 900.0...1800.0

    package static let balanced = MotionPhysics(mass: 1, dampingRatio: 0.85, stiffness: 1296)

    package let mass: Double
    package let dampingRatio: Double
    package let stiffness: Double

    package init(mass: Double, dampingRatio: Double, stiffness: Double) {
        self.mass = Self.clamp(mass, Self.massRange, 1)
        self.dampingRatio = Self.clamp(dampingRatio, Self.dampingRatioRange, 0.85)
        self.stiffness = Self.clamp(stiffness, Self.stiffnessRange, 1296)
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

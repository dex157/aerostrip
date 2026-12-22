import CoreGraphics
import Foundation

/// Constant acceleration from rest, with contact velocity in points per second.
package struct StripDropInMotion: Equatable, Sendable {
    /// Height of a drop at the default card size.
    package static let height: CGFloat = 144
    package let height: CGFloat
    package let physics: MotionPhysics
    package let duration: TimeInterval
    let impactSpeed: CGFloat
    package var fadeDuration: TimeInterval { min(0.20, duration) }

    package init(physics: MotionPhysics, height: CGFloat) {
        self.physics = physics
        self.height = height.isFinite ? max(0, height) : 0
        // Gravity is the acceleration of a card spring stretched by 8% of a drop.
        let scale = SpringPlan.Role.cardShift.frequencyScale
        let gravity = CGFloat(Double(Self.height) * 0.08 * physics.stiffness * scale * scale / physics.mass)
        duration = (2 * self.height / gravity).squareRoot()
        impactSpeed = duration > 0 ? 2 * (self.height / duration) : 0
    }

    package func offset(at elapsed: TimeInterval) -> CGFloat {
        guard elapsed < duration, height > 0 else { return 0 }
        let t = max(0, elapsed) / duration
        return height * (1 - t * t)
    }

    func speed(at elapsed: TimeInterval) -> CGFloat {
        guard duration > 0, height > 0 else { return 0 }
        let t = min(1, max(0, elapsed) / duration)
        return impactSpeed * t
    }
}

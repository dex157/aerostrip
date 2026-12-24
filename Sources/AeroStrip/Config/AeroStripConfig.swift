import CoreGraphics
import Foundation
import StripCore

/// The user's settings. Missing keys keep these defaults; the file is written with them on first launch.
/// `ConfigOption` connects them to the keys of the file.
struct AeroStripConfig: Equatable {
    var edge = StripEdge.right
    var align = StripAlignment.center
    /// Gap between the strip and the screen edge it sits on, in points.
    var marginX: CGFloat = 0
    /// Gap above and below the strip, in points.
    var marginY: CGFloat = 16
    /// Largest card height, in points.
    var size: CGFloat = 126
    /// Gap between cards, in points.
    var spacing: CGFloat = 16
    /// Fraction from 0 (flat) to 1 (full turn).
    var perspective: CGFloat = 1
    var shrink = StripShrink.down
    var cards = CardKind.icons
    var animations = true
    var speed = 0.5
    var damping = 0.5
    var badgesEnabled = false
    var snapshotInterval: TimeInterval = 3

    var capturesPeriodically: Bool { cards == .snapshots && snapshotInterval > 0 }

    /// Card size, spacing, projection and alignment for the strip geometry.
    var metrics: StripMetrics {
        StripMetrics(cardHeight: size, spacing: spacing, perspective: perspective, alignment: align, shrink: shrink,
                     minimumWindowSide: cards == .icons ? 40 : 0)
    }

    /// 0 is half the default, 0.5 is the default, 1 is double, on a log scale.
    var physics: MotionPhysics {
        func scale(_ setting: Double) -> Double { pow(2, 2 * setting - 1) }
        let base = MotionPhysics.balanced
        return MotionPhysics(mass: base.mass, dampingRatio: base.dampingRatio * scale(damping),
                             stiffness: base.stiffness * scale(speed) * scale(speed))
    }
}

import CoreGraphics
import Foundation
import StripCore

/// The user's settings. Missing keys keep these defaults; the file is written with them on first launch.
struct AeroStripConfig: Equatable {
    static let sizeRange: ClosedRange<CGFloat> = 32...(StripMetrics.fullCardHeight * 1.4)
    static let spacingRange: ClosedRange<CGFloat> = 0...48

    var edge = StripEdge.right
    var align = StripAlignment.center
    /// Gap between the strip and the screen edge it sits on, in points.
    var marginX: CGFloat = 0
    /// Gap above and below the strip, in points.
    var marginY: CGFloat = 16
    /// Largest card height, in points.
    var size = StripMetrics.fullCardHeight
    /// Gap between cards, in points.
    var spacing: CGFloat = 16
    /// Fraction from 0 (flat) to 1 (full turn).
    var perspective: CGFloat = 1
    var shrink = StripShrink.down
    var animations = true
    var speed = 0.5
    var damping = 0.5
    var snapshotsEnabled = false
    var snapshotInterval: TimeInterval = 3

    var capturesPeriodically: Bool { snapshotsEnabled && snapshotInterval > 0 }

    /// Card size, spacing, projection and alignment for the strip geometry.
    var metrics: StripMetrics {
        StripMetrics(cardHeight: size, spacing: spacing, perspective: perspective, alignment: align, shrink: shrink,
                     minimumWindowSide: snapshotsEnabled ? 0 : 40)
    }

    /// 0 is half the default, 0.5 is the default, 1 is double, on a log scale.
    var physics: MotionPhysics {
        func scale(_ setting: Double) -> Double { pow(2, 2 * setting - 1) }
        let base = MotionPhysics.balanced
        return MotionPhysics(mass: base.mass, dampingRatio: base.dampingRatio * scale(damping),
                             stiffness: base.stiffness * scale(speed) * scale(speed))
    }

    /// Whether the strip panel can stay as it is after a change from `other`.
    func hasSameGeometry(as other: Self) -> Bool {
        edge == other.edge && marginX == other.marginX && marginY == other.marginY && metrics == other.metrics
    }

    static let defaultText = """
    # AeroStrip — a stage strip on top of AeroSpace.
    # The file is reloaded as soon as it is saved.

    [strip]
    # Screen edge: "left" or "right". Leave room for the strip in AeroSpace (gaps.outer.left/right).
    edge = "right"
    # Where the column of cards sits: "center", "top" or "bottom".
    # "bottom" pins the column to the bottom; a new card drops in from above.
    # "top" pins the column to the top; a new card goes to the bottom of the column and rises from below.
    align = "center"
    # Gap between the strip and the screen edge it sits on, in points.
    margin-x = 0
    # Gap above and below the strip, in points. With "top" or "bottom" it is the gap between the column
    # and that screen edge.
    margin-y = 16
    # Height of the largest card, in points: 32…177.
    size = 126
    # Gap between cards, in points: 0…48.
    spacing = 16
    # Perspective (cards turned toward the screen center), 0…1: 0 is flat, 1 is the full turn.
    perspective = 1.0
    # Cards shrink along the strip: "down" toward the bottom of the screen, "up" toward the top, "off" keeps them all the same size.
    shrink = "down"

    [physics]
    # Spring physics of the strip: the card drop and the cards shifting.
    # true animates the strip; false moves cards into place instantly.
    enabled = true
    # Every value is 0…1: 0 is half the default, 0.5 is the default, 1 is double.
    # Speed of the strip animations: how fast cards move and drop in.
    speed = 0.5
    # Damping. Lower values bounce more; 1 settles almost without overshoot.
    damping = 0.5

    [snapshots]
    # Set to true to show live window previews. macOS then asks for the Screen Recording permission and shows
    # its recording indicator during captures. false shows window outlines with app icons and Dock badges.
    enabled = false
    # Refresh visible cards every N seconds (minimum 0.5). Set to 0 for capture on entry only.
    interval = 3

    """
}

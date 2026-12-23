import CoreGraphics
import Foundation

/// The motion of one card and its decorations.
package struct StripCardMotion {
    package let slot: StripSlotLayout
    /// Whether the card falls from above.
    package let drops: Bool
    /// For each row of the card's decorations. Nil when the card is seen edge-on and has no place for the row.
    package let rows: [StripIconRow?]
    package private(set) var letter: StripLetter?

    let poses: StripTrack<StripCardPose>
    /// Painted parts of the icons and badges in panel coordinates.
    let iconFrames: StripTrack<[CGRect]>
    private let shift: StripSlotShift?
    /// Scale of the decorations when the shift began.
    private let startScale: CGFloat?

    /// Vertical distance from the card's resting place.
    package var offsetY: StripTrack<CGFloat> { poses.map(\.offsetY) }
    package var projection: StripTrack<StripProjection> { poses.map(\.projection) }
    /// Scale of the group with the icons, the badges and the letter. Their places are in the group's coordinates.
    package var decorationScale: StripTrack<CGFloat> { poses.map(\.decorationScale) }

    /// `origin` is where the card is displayed. `previous` is the motion it interrupts, which started `time` ago, or nil
    /// when there is nothing to continue.
    init(_ slot: StripSlotLayout, at index: Int, timeline: StripShiftTimeline, origin: StripMotionOrigin?,
         previous: StripCardMotion?, after time: TimeInterval, decorations: StripCardDecorations, in panel: StripPanelGeometry) {
        self.slot = slot
        drops = index == 0 && timeline.plan?.drops == true
        let dropsAnew = drops && !timeline.resumed
        let previousSlot = previous?.slot.geometry
        shift = timeline.plan.flatMap { plan in
            guard timeline.resumed else {
                return StripSlotShift(slot: slot.geometry, fromCenterY: slot.centerY + plan.offset(at: 0, index: index),
                                      previousSlot: dropsAnew ? nil : previousSlot, previousProjection: origin?.projection ?? .identity)
            }
            guard let previousSlot, let origin, previousSlot != slot.geometry else { return previous?.shift }
            return StripSlotShift(retargeting: previousSlot, displayedProjection: origin.projection, to: slot.geometry,
                                  at: timeline.elapsed, plan: plan)
        }
        startScale = timeline.resumed ? previous?.startScale : origin?.decorationScale
        let poses = StripTrack(slot, at: index, timeline: timeline, shift: shift, startScale: startScale)
        rows = decorations.rows.map { row in
            let icons = row.icons
            switch row.place {
            case .corner:
                // Continue the spacing the icons are displayed with, unless the card drops in anew.
                let spacing = dropsAnew ? nil : previous?.rows.first??.spacing
                return .corner(icons, poses: poses, in: panel, previous: spacing, after: time)
            case .centered(let windows):
                return .centered(icons, on: windows, of: slot.geometry, poses: poses, in: panel)
            }
        }
        // Reserve the destination immediately so the letter moves ahead of the widening row.
        iconFrames = rows.compactMap { $0 }.reduce(poses.map { _ in [] }) { frames, row in
            frames.combined(with: poses.combined(with: row.inkFrames) { pose, inks in inks.map(pose.panelFrame) }, +)
        }
        self.poses = poses
    }

    /// The pose the card is displayed at. Until a layer has been shown, it is at the start of its track.
    func displayedPose(_ shown: StripDisplayedCard?) -> (offsetY: CGFloat, projection: StripProjection, decorationScale: CGFloat) {
        let first = poses.first
        return (shown?.offsetY ?? first.offsetY, shown?.projection ?? first.projection, shown?.decorationScale ?? first.decorationScale)
    }

    /// `neighbors` returns the painted parts of other cards' icons at a sample of `poses.all`.
    mutating func addLetter(_ size: StripImageSize, previous: StripLetterMotion.State?, in panel: StripPanelGeometry,
                            neighbors: (Int) -> [CGRect]) {
        letter = StripLetter(size, poses: poses, icons: iconFrames, neighbors: neighbors, previous: previous, in: panel)
    }
}

/// The stage letter of a card. It follows the projected corner of the card, and slides down from there only as far as
/// the icons around it require. Only the slide has inertia.
package struct StripLetter {
    package let corner: StripTrack<CGPoint>
    /// Y relative to the corner.
    package let slide: StripTrack<CGFloat>
    private let motion: StripLetterMotion

    fileprivate init(_ image: StripImageSize, poses: StripTrack<StripCardPose>, icons: StripTrack<[CGRect]>,
                     neighbors: (Int) -> [CGRect], previous: StripLetterMotion.State?, in panel: StripPanelGeometry) {
        let scale = panel.iconScale
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let ink = image.ink.applying(CGAffineTransform(scaleX: size.width, y: size.height))
            .offsetBy(dx: -size.width / 2, dy: -size.height / 2)
        let hanging = poses.combined(with: icons) { StripLetterPose(on: $0, ink: ink, in: panel, own: $1) }
        let all = hanging.all, ticks = poses.ticks
        let limits = ticks.indices.map { i -> StripLetterMotion.Limit in
            // The slide ends on the resting pose, which has no tick of its own.
            let sample = i == ticks.count - 1 ? all.count - 1 : i
            return all[sample].limit(neighbors: neighbors(sample))
        }
        motion = StripLetterMotion(times: ticks, limits: limits, previous: previous)
        corner = hanging.map(\.position)
        slide = StripTrack(moving: motion.states.map { -$0.offset }, resting: -limits[limits.count - 1].required, times: motion.times)
    }

    /// The state to continue from when the letter is displayed at `y`, `time` after its start.
    func state(displayedY y: CGFloat?, after time: TimeInterval) -> StripLetterMotion.State {
        guard let y else { return motion.sample(at: 0) }
        var state = motion.sample(at: time)
        state.offset = -y
        return state
    }
}

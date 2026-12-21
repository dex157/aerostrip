import CoreGraphics
import Foundation

/// Builds the strip model and its shift plan, including the drop of a card from above after a switch.
/// AeroStrip: cards shrink toward the bottom of the screen, toward the top, or not at all.
public enum StripShrink: String, Equatable, Sendable { case down, up, off }

public final class StandaloneStripPresenter {
    public struct Placement {
        let geometry: StripPanelGeometry
        public var capacity: Int { geometry.capacity }
    }

    public private(set) var metrics: StripMetrics
    /// Whether cards shrink along the strip, and toward which screen edge.
    public var shrink: StripShrink = .down
    public private(set) var layout: StripLayout = .empty
    /// The strip as the motion plan sees it. For a strip pinned to the top this is its mirror image: a column
    /// pinned to the bottom with the newest card on top, so the shared physics drops the card from above and
    /// the plan then plays upside down.
    private var planLayout: StripLayout = .empty

    public init(metrics: StripMetrics) {
        self.metrics = metrics
    }

    /// Forgets the shown strip, so the next `present` draws it in place without a shift.
    public func reset() {
        layout = .empty
        planLayout = .empty
    }

    /// New card size, spacing, projection or alignment; the next `present` draws the strip in place.
    public func setMetrics(_ metrics: StripMetrics) {
        self.metrics = metrics
        reset()
    }

    public func placement(display: DisplayInfo, coordinates: ScreenCoordinateSpace, onLeft: Bool, baseWidth: CGFloat) -> Placement {
        Placement(geometry: StripPanelGeometry(
            display: display, coordinates: coordinates, onLeft: onLeft,
            width: metrics.panelWidth(baseWidth: baseWidth), metrics: metrics
        ))
    }

    /// `dropInKey` drops that card from above when it is first in the strip. `origins` are the poses the
    /// cards are displayed at now (`WorkspaceVisualPort.stripMotionOrigins`); nil disables the shift.
    public func present(
        stages: [StripRenderStage],
        placement: Placement,
        dropInKey: String?,
        origins: [String: StripMotionOrigin]?,
        physics: MotionPhysics,
        swayStrength: CGFloat,
        interaction: StripInteraction
    ) -> (model: StripRenderModel, layout: StripLayout) {
        let panel = placement.geometry
        let shown = Array(stages.prefix(panel.capacity))
        // Rank 0 is at the top of the column, or at its bottom when the column is pinned to the top.
        let rankRunsDown = metrics.alignment != .top
        switch shrink {
        case .off: StageStripMath.slotScaleOrder = .uniform
        case .down: StageStripMath.slotScaleOrder = rankRunsDown ? .ranked : .reversed(count: shown.count)
        case .up: StageStripMath.slotScaleOrder = rankRunsDown ? .reversed(count: shown.count) : .ranked
        }
        var model = StripRenderModel(
            stages: shown,
            areaAX: panel.areaAX,
            panelFrameAppKit: panel.panelFrameAppKit,
            onLeft: panel.onLeft
        )
        let stripLayout = StripLayout(model: model, metrics: metrics)
        let mirrored = metrics.alignment == .top
        var planMetrics = metrics
        if mirrored { planMetrics.alignment = .bottom }
        let motionLayout = mirrored ? StripLayout(model: model, metrics: planMetrics) : stripLayout
        let height = model.panelFrameAppKit.height
        let previous = planLayout
        let orderChanged = stripLayout.slots.map(\.key) != layout.slots.map(\.key)
        if orderChanged, layout.panelFrameAppKit == model.panelFrameAppKit, layout.onLeft == model.onLeft,
           let shownOrigins = origins {
            // Poses in the plan's frame: mirrored centers and velocities; pins and tilts are not mirrored, so
            // a strip pinned to the top starts its plan from upright cards.
            let origins = mirrored ? shownOrigins.mapValues {
                StripMotionOrigin(centerY: height - $0.centerY, velocity: -$0.velocity)
            } : shownOrigins
            if let dropInKey, motionLayout.slots.first?.key == dropInKey {
                model.dropInStageKey = dropInKey
            }
            model.shiftOrigins = shownOrigins
            let knownOffsets = motionLayout.slots.map { slot in
                (origins[slot.key]?.centerY ?? previous.slot(forKey: slot.key)?.centerY).map { $0 - slot.centerY }
            }
            let reshaping = motionLayout.slots.contains { slot in
                if let pin = origins[slot.key]?.pinnedSlot { return pin != slot.geometry.screenQuad }
                guard let old = previous.slot(forKey: slot.key) else { return false }
                return old.geometry.index != slot.geometry.index || old.geometry.itemSize != slot.geometry.itemSize
                    || (origins[slot.key]?.projection ?? .identity) != .identity
            }
            let contacts = zip(motionLayout.slots, motionLayout.slots.dropFirst()).map { above, below in
                let upper = origins[above.key], lower = origins[below.key]
                return StripClearance(above: above.geometry, below: below.geometry,
                                      oldAbove: previous.slot(forKey: above.key)?.geometry,
                                      oldBelow: previous.slot(forKey: below.key)?.geometry,
                                      aboveProjection: upper?.projection ?? .identity,
                                      belowProjection: lower?.projection ?? .identity,
                                      abovePin: upper?.pinnedSlot, belowPin: lower?.pinnedSlot,
                                      timeToContact: max(upper?.timeToContact ?? 0, lower?.timeToContact ?? 0))
            }
            var offsets = knownOffsets.map { $0 ?? 0 }
            if let anchor = knownOffsets.firstIndex(where: { $0 != nil }) {
                for i in (0..<anchor).reversed() {
                    offsets[i] = offsets[i + 1] + max(0, contacts[i].minimum(at: 1))
                }
                for i in (anchor + 1)..<offsets.count where knownOffsets[i] == nil {
                    offsets[i] = offsets[i - 1] - max(0, contacts[i - 1].minimum(at: 1))
                }
            }
            let plan = StripShiftPlan(physics: physics, offsets: offsets,
                dropHeight: model.dropInStageKey == nil ? 0 : StripDropInMotion.height * motionLayout.previewSizeScale,
                reshaping: reshaping, contacts: contacts,
                velocities: motionLayout.slots.map { origins[$0.key]?.velocity ?? 0 },
                swayStrength: swayStrength)
            model.shiftPlan = mirrored ? plan.mirrored() : plan
        }
        layout = stripLayout
        planLayout = motionLayout
        interaction.stripShown(stripLayout)
        return (model, stripLayout)
    }
}

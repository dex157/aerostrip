import CoreGraphics

/// Where a card is displayed right now. Translation belongs to the wrapper, while the
/// projection acts on the previous slot's corners before translation.
package struct StripMotionOrigin: Equatable, Sendable {
    package let centerY: CGFloat
    let projection: StripProjection
    let velocity: CGFloat
    let decorationScale: CGFloat?
    let letter: StripLetterMotion.State?

    package init(centerY: CGFloat, velocity: CGFloat = 0) {
        self.init(centerY: centerY, projection: .identity, velocity: velocity, decorationScale: nil, letter: nil)
    }

    init(centerY: CGFloat, projection: StripProjection, velocity: CGFloat, decorationScale: CGFloat?, letter: StripLetterMotion.State?) {
        self.centerY = centerY
        self.projection = projection
        self.velocity = velocity
        self.decorationScale = decorationScale
        self.letter = letter
    }

    /// Mirrors the movement only: the mirrored plan keeps the cards upright.
    func mirrored(in height: CGFloat) -> Self {
        Self(centerY: height - centerY, velocity: -velocity)
    }
}

/// The strip as presented: the shown layout and the layout its motion was planned on.
package struct StripPresentation: Equatable, Sendable {
    package let layout: StripLayout
    /// For a strip pinned to the top this is its mirror image: a column pinned to the bottom with the newest card
    /// on top, so the shared physics drops the card from above and the plan then plays upside down.
    let planLayout: StripLayout

    package static let empty = StripPresentation(layout: .empty, planLayout: .empty)
}

/// The next presentation and the motion that leads to it. Without a plan the cards stay in place or finish
/// the shift they are in.
package struct StripUpdate: Sendable {
    package let presentation: StripPresentation
    /// The poses the cards are displayed at. Nil when the cards do not move.
    let origins: [String: StripMotionOrigin]?
    package fileprivate(set) var shiftPlan: StripShiftPlan?

    package var layout: StripLayout { presentation.layout }
}

extension StripPresentation {
    /// `dropInKey` drops that card from above when it is first in the strip. `origins` are the poses the
    /// cards are displayed at now; nil disables the shift.
    package func update(to stages: [StripRenderStage], in panel: StripPanelGeometry, dropInKey: String?,
                        origins: [String: StripMotionOrigin]?, physics: MotionPhysics) -> StripUpdate {
        let shown = Array(stages.prefix(panel.capacity))
        let mirrored = panel.metrics.alignment == .top
        // The mirrored motion layout must use the same sizes as the displayed cards.
        let sizing = StripSlotSizing(panel.metrics, count: shown.count)
        let newLayout = StripLayout(stages: shown, panel: panel, metrics: panel.metrics, sizing: sizing)
        let newPlanLayout = mirrored
            ? StripLayout(stages: shown, panel: panel, metrics: panel.metrics.with(alignment: .bottom), sizing: sizing) : newLayout
        var update = StripUpdate(presentation: StripPresentation(layout: newLayout, planLayout: newPlanLayout), origins: origins)
        guard let origins, layout.sharesPanel(with: newLayout), layout.slots.map(\.key) != newLayout.slots.map(\.key) else { return update }

        let planOrigins = mirrored ? origins.mapValues { $0.mirrored(in: panel.frameAppKit.height) } : origins
        let dropsFirst = dropInKey != nil && newPlanLayout.slots.first?.key == dropInKey
        let plan = StripShiftPlan(from: planLayout, to: newPlanLayout, origins: planOrigins, dropsFirst: dropsFirst, physics: physics)
        update.shiftPlan = mirrored ? plan.mirrored() : plan
        return update
    }
}

extension StripShiftPlan {
    fileprivate init(from old: StripLayout, to new: StripLayout, origins: [String: StripMotionOrigin], dropsFirst: Bool,
                     physics: MotionPhysics) {
        let previous = Dictionary(old.slots.map { ($0.key, $0.geometry) }, uniquingKeysWith: { first, _ in first })
        func projection(_ slot: StripSlotLayout) -> StripProjection { origins[slot.key]?.projection ?? .identity }
        let knownOffsets = new.slots.map { slot in
            (origins[slot.key]?.centerY ?? previous[slot.key]?.centerY).map { $0 - slot.centerY }
        }
        let reshaping = new.slots.contains { slot in
            guard let old = previous[slot.key] else { return false }
            return old.index != slot.geometry.index || old.itemSize != slot.geometry.itemSize || projection(slot) != .identity
        }
        let contacts = zip(new.slots, new.slots.dropFirst()).map { above, below in
            StripClearance(above: above.geometry, below: below.geometry, oldAbove: previous[above.key], oldBelow: previous[below.key],
                           aboveProjection: projection(above), belowProjection: projection(below))
        }
        // Cards that were not displayed line up with the nearest card that was.
        var offsets = knownOffsets.map { $0 ?? 0 }
        if let anchor = knownOffsets.firstIndex(where: { $0 != nil }) {
            for i in (0..<anchor).reversed() {
                offsets[i] = offsets[i + 1] + max(0, contacts[i].minimum(at: 1))
            }
            for i in (anchor + 1)..<offsets.count where knownOffsets[i] == nil {
                offsets[i] = offsets[i - 1] - max(0, contacts[i - 1].minimum(at: 1))
            }
        }
        self.init(physics: physics, offsets: offsets, dropHeight: dropsFirst ? StripShiftPlan.dropHeight * new.sizeScale : 0,
                  reshaping: reshaping, contacts: contacts, velocities: new.slots.map { origins[$0.key]?.velocity ?? 0 })
    }
}

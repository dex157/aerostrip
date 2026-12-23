import CoreGraphics
import Foundation

/// How the cards and their decorations get from what is displayed to the next strip. The value also keeps what the
/// next motion needs to continue this one when it is interrupted.
package struct StripMotion {
    package let presentation: StripPresentation
    /// For each slot of the layout.
    package let cards: [StripCardMotion]
    /// When the tracks start.
    package private(set) var start: TimeInterval
    private var shift: StripShiftPlayback?

    private var layout: StripLayout { presentation.layout }

    /// Nothing on screen.
    package init() {
        (presentation, cards, start, shift) = (.empty, [], 0, nil)
    }

    /// `decorations` has an element for each slot of the next layout.
    package init(_ update: StripUpdate, decorations: [StripCardDecorations], in panel: StripPanelGeometry,
                 previous: StripMotion, at now: TimeInterval) {
        presentation = update.presentation
        start = now
        let next = update.layout
        let continues = update.origins != nil && previous.layout.sharesPanel(with: next)
        shift = continues
            ? StripShiftPlayback(plan: update.shiftPlan, now: now, previous: previous.shift, from: previous.layout, to: next) : nil
        let timeline = StripShiftTimeline(shift, now: now)
        let old = Dictionary(uniqueKeysWithValues: zip(previous.layout.slots, previous.cards).map { ($0.key, (slot: $0, card: $1)) })

        var cards = zip(next.slots, decorations).enumerated().map { index, element in
            let (slot, decorations) = element
            let old = continues ? old[slot.key] : nil
            return StripCardMotion(slot, at: index, timeline: timeline, origin: update.origins?[slot.key], previousSlot: old?.slot.geometry,
                                   previous: old?.card, after: now - previous.start, decorations: decorations, in: panel)
        }
        // Decorations are compared in panel coordinates: a neighboring card can have a different vertical offset at the
        // same instant. The letters come last because each makes way for the icons of all the other cards.
        let icons = cards.map(\.iconFrames.all)
        for index in cards.indices {
            guard let size = decorations[index].letter else { continue }
            cards[index].addLetter(size, previous: update.origins?[next.slots[index].key]?.letter, in: panel) { sample in
                icons.indices.flatMap { $0 == index ? [] : icons[$0][sample] }
            }
        }
        self.cards = cards
    }

    /// Starts the motion, now that its layers are ready.
    package mutating func publish(at time: TimeInterval) {
        guard shift?.publish(at: time) == true else { return }
        start = time
    }

    /// When the first card began to drop in, if it does.
    package var dropStart: TimeInterval? { shift.flatMap { $0.plan.drops ? $0.start : nil } }

    /// Time left until the cards come to rest, or nil when they are.
    package func remainingShift(at now: TimeInterval) -> TimeInterval? {
        shift.map { $0.start + $0.plan.duration - now }.flatMap { $0 > 0 ? $0 : nil }
    }

    // MARK: What is displayed

    /// Where the next motion starts from. Until a layer has been shown, it is at the start of its track.
    package func origins(displayed: [String: StripDisplayedCard], at now: TimeInterval) -> [String: StripMotionOrigin] {
        Dictionary(uniqueKeysWithValues: zip(layout.slots, cards).enumerated().map { index, element in
            let (slot, card) = element
            let shown = displayed[slot.key], first = card.poses.first
            return (slot.key, StripMotionOrigin(centerY: slot.centerY + (shown?.offsetY ?? first.offsetY),
                                                projection: shown?.projection ?? first.projection,
                                                velocity: shift.map { $0.plan.velocity(at: now - $0.start, index: index) } ?? 0,
                                                decorationScale: shown?.decorationScale ?? first.decorationScale,
                                                letter: card.letter?.state(displayedY: shown?.letterY, after: now - start)))
        })
    }

    /// The card displayed under the panel point.
    package func slot(under point: CGPoint, displayed: [String: StripDisplayedCard]) -> StripSlotLayout? {
        let first = Dictionary(uniqueKeysWithValues: zip(layout.slots, cards).map { ($0.key, $1.poses.first) })
        return layout.slot { slot in
            guard let pose = first[slot.key] else { return nil }
            // Undo the translation of the card, then the projection inside it.
            let shown = displayed[slot.key], projection = shown?.projection ?? pose.projection
            return projection.inverse.apply(CGPoint(x: point.x, y: point.y - (shown?.offsetY ?? pose.offsetY)))
        }
    }
}

/// How a card is displayed at one moment, perhaps in the middle of its motion. A value is nil until its layer has
/// been shown.
package struct StripDisplayedCard {
    let offsetY: CGFloat?
    let projection: StripProjection?
    let decorationScale: CGFloat?
    let letterY: CGFloat?

    package init(offsetY: CGFloat?, projection: StripProjection?, decorationScale: CGFloat?, letterY: CGFloat?) {
        self.offsetY = offsetY
        self.projection = projection
        self.decorationScale = decorationScale
        self.letterY = letterY
    }
}

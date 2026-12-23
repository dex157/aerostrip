import CoreGraphics
import Foundation
import StripCore
import Testing
import simd

/// Shows one strip after another at given times, and reads the cards back the way the render server draws them.
private struct Screen {
    static let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
    static let wide = visible, narrow = CGRect(x: 0, y: 0, width: 700, height: 900)

    /// A card as displayed, in panel coordinates.
    struct Card {
        let corners: [CGPoint]
        let icons: [CGPoint]
        let letter: CGPoint
        /// Y of the letter relative to the corner of the card.
        let slide: CGFloat
        let displayed: StripDisplayedCard
    }

    let panel: StripPanelGeometry
    private(set) var motion = StripMotion()

    init(edge: StripEdge = .right, cardHeight: CGFloat = 150, spacing: CGFloat = 8, alignment: StripAlignment = .bottom,
         shrink: StripShrink = .up, marginX: CGFloat = 0) {
        panel = StripPanelGeometry(visibleAX: Self.visible, coordinates: ScreenCoordinateSpace(primaryHeight: Self.visible.height), edge: edge,
                                   metrics: StripMetrics(cardHeight: cardHeight, spacing: spacing, alignment: alignment, shrink: shrink), marginX: marginX)
    }

    /// `badge` is the width of the unread counters on both icons of every card.
    mutating func show(_ keys: String, dropping dropInKey: String? = nil, window: CGRect = wide, badge: CGFloat? = nil,
                       at now: TimeInterval, publishedAfter build: TimeInterval = 0) {
        let stages = keys.map { StripRenderStage(key: String($0), windows: [StripRenderWindow(id: 1, pid: 1, frameAX: window)]) }
        let displayed = Dictionary(uniqueKeysWithValues: cards(at: now).map { ($0, $1.displayed) })
        let update = motion.presentation.update(to: stages, in: panel, dropInKey: dropInKey,
                                                origins: motion.origins(displayed: displayed, at: now), physics: .balanced)
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        let icon = StripIcon(.icon(ink: whole), badge: badge.map { StripImageSize(size: CGSize(width: $0, height: 14), ink: whole) })
        let decorations = StripCardDecorations(rows: [.init([icon, icon], at: .corner)],
                                               letter: StripImageSize(size: CGSize(width: 20, height: 20), ink: whole))
        motion = StripMotion(update, decorations: update.layout.slots.map { _ in decorations }, in: panel, previous: motion, at: now)
        motion.publish(at: now + build)
    }

    func cards(at now: TimeInterval) -> [String: Card] {
        let time = now - motion.start
        return Dictionary(uniqueKeysWithValues: zip(motion.presentation.layout.slots, motion.cards).map { slot, card in
            let y = card.offsetY.value(at: time), scale = card.decorationScale.value(at: time)
            let matrix = card.projection.value(at: time) { simd_linear_combination(1 - $2, $0.matrix, $2, $1.matrix) }
            let projection = matrix.map(StripProjection.init) ?? card.projection.resting
            func onPanel(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale, y: point.y * scale + y) }
            let quad = slot.geometry.panelQuad
            let corners = [quad.bottomLeft, quad.bottomRight, quad.topRight, quad.topLeft].map(projection.apply)
            let icons = card.rows[0]?.icons ?? [], corner = card.letter!.corner.value(at: time), slide = card.letter!.slide.value(at: time)
            return (slot.key, Card(corners: corners.map { CGPoint(x: $0.x, y: $0.y + y) },
                                   icons: icons.map { onPanel($0.center.value(at: time)) },
                                   letter: onPanel(CGPoint(x: corner.x, y: corner.y + slide)), slide: slide,
                                   displayed: StripDisplayedCard(offsetY: y, projection: projection, decorationScale: scale, letterY: slide)))
        })
    }

    subscript(key: String) -> StripCardMotion? {
        zip(motion.presentation.layout.slots, motion.cards).first { $0.0.key == key }?.1
    }
}

extension StripTrack {
    /// Nil once the track is over.
    fileprivate func value<Mixed>(at time: TimeInterval, mix: (Value, Value, Double) -> Mixed) -> Mixed? {
        guard let i = times.firstIndex(where: { $0 > time }) else { return nil }
        let start = max(1, i)
        return mix(moving[start - 1], moving[start], max(0, time - times[start - 1]) / (times[start] - times[start - 1]))
    }
}

extension StripTrack<CGFloat> {
    fileprivate func value(at time: TimeInterval) -> CGFloat { value(at: time) { $0 + ($1 - $0) * $2 } ?? resting }
}

extension StripTrack<CGPoint> {
    fileprivate func value(at time: TimeInterval) -> CGPoint {
        value(at: time) { CGPoint(x: $0.x + ($1.x - $0.x) * $2, y: $0.y + ($1.y - $0.y) * $2) } ?? resting
    }
}

private func distance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
    a.count == b.count ? zip(a, b).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0 : .infinity
}

struct StripMotionTests {
    /// Outer sides of the letters and of the icons next to the screen edge are on one line, at rest and while cards move.
    @Test(arguments: [StripEdge.left, .right], [CGFloat(0), 6, 20, 60])
    func lettersAndIconsShareOneVerticalLine(edge: StripEdge, marginX: CGFloat) throws {
        for (alignment, shrink) in [(StripAlignment.bottom, StripShrink.up), (.bottom, .off), (.top, .down), (.center, .down)] {
            var screen = Screen(edge: edge, alignment: alignment, shrink: shrink, marginX: marginX)
            screen.show("ABCD", at: 0)
            screen.show("ECABD", dropping: "E", at: 1)
            #expect(try #require(screen["E"]).drops && screen.motion.dropStart == 1)
            var lines: [CGFloat] = []
            for card in screen.motion.cards {
                let row = try #require(card.rows[0]), letter = try #require(card.letter)
                let icon = row.icons[edge == .left ? 0 : 1], outward: CGFloat = edge == .left ? -1 : 1
                #expect(card.offsetY.moving.count > 16)
                // The picture takes 80% of an icon, and the letter is 20 points wide.
                for (track, half) in [(icon.center, icon.side * 0.4), (letter.corner, 10 * row.scale)] {
                    lines += zip(track.moving + [track.resting], card.decorationScale.moving + [card.decorationScale.resting])
                        .map { ($0.x + outward * half) * $1 }
                }
            }
            #expect(lines.max()! - lines.min()! < 0.01)
        }
    }

    /// Nothing displayed jumps when a new card drops in while the others are still moving.
    @Test(arguments: [0.05, 0.12, 0.3], [StripAlignment.bottom, .top])
    func interruptedShiftContinuesFromTheDisplayedCards(time: TimeInterval, alignment: StripAlignment) throws {
        var screen = Screen(alignment: alignment)
        screen.show("ABCD", at: 0)
        screen.show("EABCD", dropping: "E", at: 1)
        let before = screen.cards(at: 1 + time)
        #expect(distance(before["E"]!.corners, screen.cards(at: 9)["E"]!.corners) > 1)
        screen.show("FEABC", dropping: "F", at: 1 + time, publishedAfter: 0.01)
        // A moving card cannot wait for the layers to be built.
        #expect(screen.motion.start == 1 + time)
        let after = screen.cards(at: 1 + time)
        for key in ["E", "A", "B", "C"] {
            let old = try #require(before[key]), new = try #require(after[key])
            #expect(distance(old.corners, new.corners) < 0.001)
            #expect(distance(old.icons, new.icons) < 0.001)
            #expect(distance([old.letter], [new.letter]) < 0.001)
        }
    }

    /// A letter that is sliding away from an icon goes on with its speed.
    @Test func interruptedLetterKeepsItsPlaceAndVelocity() throws {
        // Letters reach the icons of the card above only when the cards are close together.
        var screen = Screen(spacing: 0, shrink: .off)
        screen.show("ABCDEF", at: 0)
        screen.show("GABCDEF", dropping: "G", at: 1)
        let step = 1.0 / 120
        var sliding = 0
        for time in stride(from: 1.02, to: 1.4, by: 0.02) {
            let before = screen.cards(at: time), earlier = screen.cards(at: time - step)
            var next = screen
            next.show("HGABCDE", dropping: "H", at: time)
            let after = next.cards(at: time), later = next.cards(at: time + step)
            for (key, card) in after {
                guard let old = before[key] else { continue }
                #expect(abs(card.slide - old.slide) < 0.001)
                let speed = (old.slide - earlier[key]!.slide) / step
                guard abs(speed) > 40, abs(card.slide) > 1 else { continue }
                sliding += 1
                #expect((later[key]!.slide - card.slide) / step / speed > 0.3, "\(key) at \(time)")
            }
        }
        #expect(sliding > 0)
    }

    @Test func shiftFromRestStartsWhenItsLayersAreReady() {
        var screen = Screen()
        screen.show("ABC", at: 0)
        #expect(screen.motion.remainingShift(at: 0) == nil)
        screen.show("DABC", dropping: "D", at: 1, publishedAfter: 0.01)
        #expect(screen.motion.start == 1.01 && screen.motion.dropStart == 1.01)
    }

    /// A window can change its shape in flight. The card keeps its clock and turns into the new shape on the way.
    @Test func shapeChangesInFlight() throws {
        var screen = Screen()
        screen.show("ABCD", at: 0)
        screen.show("EABCD", dropping: "E", at: 1)
        let end = 1 + (try #require(screen.motion.remainingShift(at: 1)))
        let before = screen.cards(at: 1.1)
        screen.show("EABCD", window: Screen.narrow, at: 1.1, publishedAfter: 0.01)
        #expect(abs(1.1 + (try #require(screen.motion.remainingShift(at: 1.1))) - end) < 1e-9)
        #expect(screen.motion.dropStart == 1)
        let after = screen.cards(at: 1.1), rest = screen.cards(at: end)
        for (slot, card) in zip(screen.motion.presentation.layout.slots, screen.motion.cards) {
            #expect(distance(before[slot.key]!.corners, after[slot.key]!.corners) < 0.001)
            #expect(distance(before[slot.key]!.corners, rest[slot.key]!.corners) > 1)
            #expect(card.projection.moves && card.projection.resting == .identity)
        }
    }

    /// Redrawing the same strip in flight does not disturb it.
    @Test func resumedShiftFollowsTheSamePath() {
        var screen = Screen()
        screen.show("ABCD", at: 0)
        screen.show("EABCD", dropping: "E", at: 1)
        let undisturbed = screen
        screen.show("EABCD", at: 1.1, publishedAfter: 0.01)
        for time in [1.1, 1.15, 1.2, 1.3, 1.5] {
            let expected = undisturbed.cards(at: time)
            for (key, card) in screen.cards(at: time) {
                #expect(distance(card.corners, expected[key]!.corners) < 0.2 && distance(card.icons, expected[key]!.icons) < 0.2)
            }
        }
    }

    /// Icons make room for a wider badge once, even if the strip is redrawn meanwhile.
    @Test func iconSpacingContinuesAcrossRedraws() throws {
        var screen = Screen()
        screen.show("ABC", badge: 14, at: 0)
        screen.show("ABC", badge: 30, at: 1)
        let undisturbed = screen
        let before = screen.cards(at: 1.2)["A"]!.icons
        #expect(distance(before, undisturbed.cards(at: 9)["A"]!.icons) > 0.5)
        screen.show("ABC", badge: 30, at: 1.2)
        #expect(distance(before, screen.cards(at: 1.2)["A"]!.icons) < 0.001)
        let end = try #require(screen["A"]?.rows[0]?.icons.last?.center.times.last)
        #expect(abs(1.2 + end - 1.4) < 1e-9)

        // Badges that become narrow again turn the icons back from where they are.
        let turning = screen.cards(at: 1.3)["A"]!.icons
        screen.show("ABC", badge: 14, at: 1.3)
        #expect(distance(turning, screen.cards(at: 1.3)["A"]!.icons) < 0.001)
        #expect(distance(screen.cards(at: 9)["A"]!.icons, before) > 0.1)
    }

    /// Before the first frame a card is displayed where its motion starts.
    @Test func cardsNotYetShownAreAtTheStart() throws {
        var screen = Screen()
        screen.show("ABC", at: 0)
        screen.show("DABC", dropping: "D", at: 1)
        let shown = screen.motion.origins(displayed: screen.cards(at: 1).mapValues(\.displayed), at: 1)
        let unshown = screen.motion.origins(displayed: [:], at: 1)
        #expect(shown.count == 4 && shown == unshown)
    }
}

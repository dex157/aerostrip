import CoreGraphics
import StripCore
import Testing

/// Presents one strip after another, as the app does.
private struct Strip {
    static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    var metrics = StripMetrics()
    var physics = MotionPhysics.balanced
    private(set) var presentation = StripPresentation.empty

    var slots: [StripSlotLayout] { presentation.layout.slots }

    mutating func show(_ keys: [String], origins: [String: StripMotionOrigin] = [:]) -> StripUpdate {
        let panel = StripPanelGeometry(visibleAX: Self.screen, coordinates: ScreenCoordinateSpace(primaryHeight: Self.screen.height),
                                       edge: .right, metrics: metrics)
        let stages = keys.enumerated().map { index, key in
            StripRenderStage(key: key, windows: [StripRenderWindow(id: WindowID(index), pid: 1, frameAX: Self.screen)])
        }
        let update = presentation.update(to: stages, in: panel, dropInKey: keys.first, origins: origins, physics: physics)
        presentation = update.presentation
        return update
    }
}

struct StripPresentationTests {
    @Test func capacityUsesCurrentShrinkOnFirstFrame() {
        let keys = (1...10).map(String.init)
        for (shrink, count) in [(StripShrink.down, 7), (.off, 5), (.up, 7)] {
            var strip = Strip(metrics: StripMetrics(shrink: shrink))
            #expect(strip.show(keys).layout.slots.count == count)
            let scales = strip.slots.map(\.geometry.decorationScale)
            #expect(scales.firstIndex(of: 1) == (shrink == .up ? count - 1 : 0))
            #expect(scales.allSatisfy { $0 == 1 } == (shrink == .off))
            #expect(strip.show(keys).layout.slots.count == count)
        }
    }

    @Test func topAlignmentMirrorsLayoutAndDrop() throws {
        func drop(_ alignment: StripAlignment, _ shrink: StripShrink) throws -> (plan: StripShiftPlan, slots: [StripSlotLayout]) {
            var strip = Strip(metrics: StripMetrics(alignment: alignment, shrink: shrink))
            _ = strip.show(["B"])
            return (try #require(strip.show(["A", "B"]).shiftPlan), strip.slots)
        }
        let (bottom, slots) = try drop(.bottom, .down)
        let (top, topSlots) = try drop(.top, .up)
        try #require(slots.count == 2 && topSlots.count == 2)
        #expect(bottom.offset(at: 0.1, index: 0) > 0)
        #expect(slots[0].geometry.itemSize.width > slots[1].geometry.itemSize.width)
        for (i, slot) in slots.enumerated() {
            let mirrored = topSlots[i]
            #expect(mirrored.centerY == Strip.screen.height - slot.centerY)
            #expect(mirrored.geometry.itemSize == slot.geometry.itemSize)
            #expect(top.offset(at: 0.1, index: i) == -bottom.offset(at: 0.1, index: i))
        }
    }

    /// The top card springs whether the cards below had to move or were already in place.
    @Test(arguments: [["X", "B", "C"], ["X", "A", "C"], ["X"]])
    func landedCardSpringsWithTheRow(keys: [String]) throws {
        var strip = Strip(metrics: StripMetrics(alignment: .bottom, shrink: .off),
                          physics: MotionPhysics(mass: 1, dampingRatio: 0.55, stiffness: 1296))
        _ = strip.show(["A", "B", "C"])
        let plan = try #require(strip.show(keys).shiftPlan)
        #expect(plan.drops)
        let times = Array(stride(from: 0, to: plan.duration, by: 1.0 / 120))
        let dip = try #require(times.map { plan.offset(at: $0, index: 0) }.min())
        #expect(dip < -3 && dip > -20)
        // It is no heavier than a card that moves one place down: it slows down before its place.
        let landing = try #require(times.first { plan.offset(at: $0, index: 0) <= 0 })
        let top = try #require(times.map { -plan.velocity(at: $0, index: 0) }.max())
        #expect(-plan.velocity(at: landing, index: 0) < top * 0.7)
        #expect(keys.indices.allSatisfy { plan.offset(at: plan.duration, index: $0) == 0 })
    }

    /// In the middle of the fall, and while the landed card gives way.
    @Test(arguments: [0.5, 1.05])
    func interruptedDropCarriesPositionAndVelocity(part: Double) throws {
        var strip = Strip()
        _ = strip.show(["A"])
        let first = try #require(strip.show(["B"]).shiftPlan)
        var stopped = strip
        let landing = try #require(stride(from: 0, to: first.duration, by: 1.0 / 120).first { first.offset(at: $0, index: 0) <= 0 })
        let time = landing * part
        #expect(first.velocity(at: time, index: 0) < 0)
        let y = strip.slots[0].centerY + first.offset(at: time, index: 0)
        let origin = StripMotionOrigin(centerY: y, velocity: first.velocity(at: time, index: 0))
        let next = try #require(strip.show(["C", "B"], origins: ["B": origin]).shiftPlan)
        #expect(abs(strip.slots[1].centerY + next.offset(at: 0, index: 1) - y) < 0.001)
        #expect(next.offset(at: next.duration, index: 1) == 0)

        let fromRest = try #require(stopped.show(["C", "B"], origins: ["B": StripMotionOrigin(centerY: y)]).shiftPlan)
        #expect(next.velocity(at: 0, index: 1) < fromRest.velocity(at: 0, index: 1))
    }

    /// Each new card appears while the previous ones are still in the air.
    @Test(arguments: [0.03, 0.1, 0.25])
    func rapidSwitchesDoNotStackCardsUpwards(gap: Double) throws {
        var strip = Strip(metrics: StripMetrics(alignment: .bottom, shrink: .off),
                          physics: MotionPhysics(mass: 1, dampingRatio: 0.55, stiffness: 1296))
        _ = strip.show(["B", "C"])
        var origins: [String: StripMotionOrigin] = [:]
        var ceiling: CGFloat?
        for keys in [["A", "C"], ["B", "A"], ["C", "B"], ["A", "C"], ["B", "A"], ["C", "B"], ["A", "C"], ["B", "A"]] {
            let plan = try #require(strip.show(keys, origins: origins).shiftPlan)
            func centerY(_ index: Int, at time: Double) -> CGFloat { strip.slots[index].centerY + plan.offset(at: time, index: index) }
            let highest = ceiling ?? centerY(0, at: 0)
            ceiling = highest
            for index in keys.indices {
                #expect(stride(from: 0, through: gap, by: 1.0 / 120).allSatisfy { centerY(index, at: $0) <= highest + 0.001 })
                // A card that is already visible goes on from where it was.
                if let origin = origins[keys[index]] { #expect(abs(centerY(index, at: 0) - origin.centerY) < 0.001) }
            }
            origins = Dictionary(uniqueKeysWithValues: keys.indices.dropLast().map {
                (keys[$0], StripMotionOrigin(centerY: centerY($0, at: gap), velocity: plan.velocity(at: gap, index: $0)))
            })
        }
    }

    @Test func cardsTouchTheScreenEdgePlusMargin() throws {
        for edge in [StripEdge.left, .right] {
            let panel = StripPanelGeometry(visibleAX: Strip.screen, coordinates: ScreenCoordinateSpace(primaryHeight: Strip.screen.height),
                                           edge: edge, metrics: StripMetrics(), marginX: 10)
            let stage = StripRenderStage(key: "A", windows: [StripRenderWindow(id: 1, pid: 1, frameAX: Strip.screen)])
            let layout = StripPresentation.empty.update(to: [stage], in: panel, dropInKey: nil, origins: nil, physics: .balanced).layout
            let card = try #require(layout.slots.first).hitRect.offsetBy(dx: layout.panelFrameAppKit.minX, dy: 0)
            // The border of the card, 1 pt wide, does not count.
            #expect(abs((edge == .left ? card.minX : Strip.screen.maxX - card.maxX) - 9) < 0.001)
        }
    }

    @Test func pressIsAClickUntilThePointerMovesAway() throws {
        var strip = Strip()
        let layout = strip.show(["A"]).layout
        let card = try #require(layout.slots.first).hitRect
        #expect(layout.slot(at: CGPoint(x: card.midX, y: card.midY))?.key == "A")
        #expect(layout.slot(at: CGPoint(x: card.midX, y: card.maxY + 50)) == nil)
        var press = StripPress(on: "A", pointer: .zero)
        press.drag(to: CGPoint(x: 5, y: 0))
        #expect(press.clickedKey == "A")
        press.drag(to: CGPoint(x: 7, y: 0))
        press.drag(to: .zero)
        #expect(press.clickedKey == nil)
    }
}

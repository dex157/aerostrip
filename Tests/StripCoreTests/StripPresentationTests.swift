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

    @Test(arguments: [StripEdge.left, .right], [StripAlignment.center, .top, .bottom])
    func newCardIsAboveOrBelowTheCards(edge: StripEdge, alignment: StripAlignment) throws {
        let panel = StripPanelGeometry(visibleAX: Strip.screen, coordinates: ScreenCoordinateSpace(primaryHeight: Strip.screen.height),
                                       edge: edge, metrics: StripMetrics(alignment: alignment))
        func layout(_ count: Int) -> StripLayout {
            let stages = (0..<count).map { StripRenderStage(key: "\($0)", windows: [StripRenderWindow(id: 1, pid: 1, frameAX: Strip.screen)]) }
            return StripPresentation.empty.update(to: stages, in: panel, dropInKey: nil, origins: nil, physics: .balanced).layout
        }
        let cards = layout(3), band = cards.clickCaptureRect, inner = cards.slots.map { edge == .left ? $0.hitRect.maxX : -$0.hitRect.minX }.max()!
        // The inner side of the widest card. The new one can be narrower.
        let x = abs(inner) + (edge == .left ? -1 : 1)
        func newCard(_ y: CGFloat) -> StripQuad? { cards.newCard(at: CGPoint(x: x, y: y), in: panel) }
        let above = newCard(Strip.screen.height - 1), below = newCard(1)
        // There is no room between a column and the end of the screen it is pinned to.
        #expect((above == nil) == (alignment == .top))
        #expect((below == nil) == (alignment == .bottom))
        if let above { #expect((edge == .left ? above.bottomLeft : above.bottomRight).y > band.maxY) }
        if let below { #expect((edge == .left ? below.topLeft : below.topRight).y < band.minY) }
        #expect(newCard(band.midY) == nil)
        // Beside the column.
        let outside = edge == .left ? panel.frameAppKit.width + 1 : -1
        #expect(cards.newCard(at: CGPoint(x: outside, y: Strip.screen.height - 1), in: panel) == nil)
        #expect(layout(0).newCard(at: CGPoint(x: x, y: 10), in: panel) != nil)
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

    @Test func aPressThatMovesAwayCarriesItsWindow() {
        var press = StripPress(on: "A", window: 3, pointer: .zero)
        #expect(press.carriedWindow == nil)
        press.drag(to: CGPoint(x: 0, y: 7))
        press.drag(to: .zero)
        #expect(press.carriedWindow == 3 && press.clickedKey == nil)
    }

    @Test(arguments: [StripEdge.left, .right])
    func windowsAreFoundThroughThePerspectiveOfTheCard(edge: StripEdge) throws {
        let panel = StripPanelGeometry(visibleAX: Strip.screen, coordinates: ScreenCoordinateSpace(primaryHeight: Strip.screen.height),
                                       edge: edge, metrics: StripMetrics())
        // One on the left, and an accordion of two on the right.
        let frames = [CGRect(x: 0, y: 0, width: 700, height: 900), CGRect(x: 720, y: 0, width: 700, height: 860),
                      CGRect(x: 720, y: 40, width: 700, height: 860)]
        let windows = frames.enumerated().map { StripRenderWindow(id: WindowID($0), pid: 1, frameAX: $1) }
        let layout = StripPresentation.empty.update(to: [StripRenderStage(key: "A", windows: windows)], in: panel, dropInKey: nil,
                                                    origins: nil, physics: .balanced).layout
        let slot = try #require(layout.slots.first), scale = slot.geometry.itemSize.width / 1420
        func window(atX x: CGFloat, y: CGFloat) -> WindowID? {
            slot.window(at: slot.geometry.homography.apply(CGPoint(x: x * scale, y: slot.geometry.itemSize.height - y * scale)))?.id
        }
        #expect(window(atX: 10, y: 10) == 0 && window(atX: 690, y: 890) == 0)
        #expect(window(atX: 730, y: 20) == 1)
        #expect(window(atX: 730, y: 60) == 2 && window(atX: 1410, y: 890) == 2)
        // The gap.
        #expect(window(atX: 710, y: 450) == 2)
        #expect(layout.columnContains(CGPoint(x: slot.hitRect.midX, y: 1)))
        #expect(!layout.columnContains(CGPoint(x: edge == .left ? slot.hitRect.maxX + 20 : slot.hitRect.minX - 20, y: slot.centerY)))
    }
}

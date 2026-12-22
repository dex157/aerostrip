import CoreGraphics
import StripCore
import Testing

/// Presents one strip after another, as the app does.
private struct Strip {
    static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    var metrics = StripMetrics()
    private(set) var presentation = StripPresentation.empty

    var slots: [StripSlotLayout] { presentation.layout.slots }

    mutating func show(_ keys: [String], origins: [String: StripMotionOrigin] = [:]) -> StripUpdate {
        let panel = StripPanelGeometry(visibleAX: Self.screen, coordinates: ScreenCoordinateSpace(primaryHeight: Self.screen.height),
                                       edge: .right, metrics: metrics)
        let stages = keys.enumerated().map { index, key in
            StripRenderStage(key: key, windows: [StripRenderWindow(id: WindowID(index), pid: 1, frameAX: Self.screen)])
        }
        let update = presentation.update(to: stages, in: panel, dropInKey: keys.first, origins: origins, physics: .balanced)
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

    @Test func interruptedDropCarriesPositionAndVelocity() throws {
        var strip = Strip()
        _ = strip.show(["A"])
        let first = try #require(strip.show(["B"]).shiftPlan)
        var stopped = strip
        let time = first.duration / 2
        let y = strip.slots[0].centerY + first.offset(at: time, index: 0)
        let origin = StripMotionOrigin(centerY: y, velocity: first.velocity(at: time, index: 0))
        let next = try #require(strip.show(["C", "B"], origins: ["B": origin]).shiftPlan)
        #expect(abs(strip.slots[1].centerY + next.offset(at: 0, index: 1) - y) < 0.001)
        #expect(next.offset(at: next.duration, index: 1) == 0)

        let fromRest = try #require(stopped.show(["C", "B"], origins: ["B": StripMotionOrigin(centerY: y)]).shiftPlan)
        #expect(next.velocity(at: 0, index: 1) < fromRest.velocity(at: 0, index: 1))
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

import Foundation
import StripCore
import Testing

final class StripPresenterTests: StripGestureActions {
    func switchTo(_ key: String) {}

    private let presenter = StandaloneStripPresenter(metrics: .workspacePreview)
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private func show(_ keys: [String], origins: [String: StripMotionOrigin] = [:]) -> StripRenderModel {
        let placement = presenter.placement(display: DisplayInfo(frameAX: screen, visibleFrameAX: screen),
                                            coordinates: ScreenCoordinateSpace(primaryHeight: screen.height),
                                            onLeft: false, baseWidth: 150)
        let stages = keys.enumerated().map { index, key in
            StripRenderStage(key: key, badgeText: key, windows: [
                StripRenderWindow(id: WindowID(index), pid: 1, frameAX: screen)
            ])
        }
        return presenter.present(stages: stages, placement: placement, dropInKey: keys.first, origins: origins,
                                 physics: .balanced, interaction: StripInteraction(actions: self)).model
    }

    @Test func iconsStayOnTheirOwnCard() throws {
        _ = show((1...5).map(String.init))
        #expect(presenter.layout.slots.count == 5)
        for slot in presenter.layout.slots {
            let quad = slot.geometry.panelQuad // bottom left, bottom right, top right, top left
            let anchors = StripDecorationAnchors(slot: slot.geometry, content: slot.unionRect)
            let icon = try #require(anchors.iconCenter(distance: 10, halfSize: 17))
            for x in [icon.x - 17, icon.x + 17] {
                func edge(_ a: CGPoint, _ b: CGPoint) -> CGFloat { a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x) }
                #expect(icon.y - 17 >= edge(quad[0], quad[1]) - 0.01)
                #expect(icon.y + 17 <= edge(quad[3], quad[2]) + 0.01)
            }
            // A card lower than the icon keeps it at the middle.
            let large = try #require(anchors.iconCenter(distance: 10, halfSize: 500))
            #expect(abs(large.y - (quad[1].y + quad[2].y) / 2) < 0.01)
        }
    }

    @Test func capacityUsesCurrentShrinkOnFirstFrame() {
        let keys = (1...10).map(String.init)
        for (shrink, count) in [(StripShrink.down, 7), (.off, 5), (.up, 7)] {
            presenter.shrink = shrink
            #expect(show(keys).stages.count == count)
            let scales = presenter.layout.slots.map(\.geometry.decorationScale)
            #expect(scales.firstIndex(of: 1) == (shrink == .up ? count - 1 : 0))
            #expect(scales.allSatisfy { $0 == 1 } == (shrink == .off))
            #expect(show(keys).stages.count == count)
        }
    }

    @Test func topAlignmentMirrorsLayoutAndDrop() throws {
        func drop(_ alignment: StripAlignment, _ shrink: StripShrink) throws -> StripShiftPlan {
            var metrics = StripMetrics.workspacePreview
            metrics.alignment = alignment
            presenter.setMetrics(metrics)
            presenter.shrink = shrink
            _ = show(["B"])
            return try #require(show(["A", "B"]).shiftPlan)
        }
        let bottom = try drop(.bottom, .down)
        let slots = presenter.layout.slots
        let top = try drop(.top, .up)
        try #require(slots.count == 2 && presenter.layout.slots.count == 2)
        #expect(bottom.offset(at: 0.1, index: 0) > 0)
        #expect(slots[0].geometry.itemSize.width > slots[1].geometry.itemSize.width)
        for (i, slot) in slots.enumerated() {
            let mirrored = presenter.layout.slots[i]
            #expect(mirrored.centerY == screen.height - slot.centerY)
            #expect(mirrored.geometry.itemSize == slot.geometry.itemSize)
            #expect(top.offset(at: 0.1, index: i) == -bottom.offset(at: 0.1, index: i))
        }
    }

    @Test func interruptedDropCarriesPositionAndVelocity() throws {
        _ = show(["A"])
        let first = try #require(show(["B"]).shiftPlan)
        let time = first.duration / 2
        let y = presenter.layout.slots[0].centerY + first.offset(at: time, index: 0)
        let origin = StripMotionOrigin(centerY: y, velocity: first.velocity(at: time, index: 0))
        let next = try #require(show(["C", "B"], origins: ["B": origin]).shiftPlan)
        #expect(abs(presenter.layout.slots[1].centerY + next.offset(at: 0, index: 1) - y) < 0.001)
        #expect(next.offset(at: next.duration, index: 1) == 0)

        presenter.reset()
        _ = show(["B"])
        let stopped = try #require(show(["C", "B"], origins: ["B": StripMotionOrigin(centerY: y)]).shiftPlan)
        #expect(next.velocity(at: 0, index: 1) < stopped.velocity(at: 0, index: 1))
    }
}

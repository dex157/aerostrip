import QuartzCore
import StripCore
import Testing
@testable import AeroStrip

struct StripDrawingTests {
    /// Outer sides of the letters and of the icons next to the screen edge are on one line, at rest and while cards move.
    @Test(arguments: [StripEdge.left, .right], [CGFloat(0), 6, 20, 60])
    func lettersAndIconsShareOneVerticalLine(edge: StripEdge, marginX: CGFloat) throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), ink = CGRect(x: -9, y: -9, width: 18, height: 18)
        for (alignment, shrink) in [(StripAlignment.bottom, StripShrink.up), (.bottom, .off), (.top, .down), (.center, .down)] {
            let panel = StripPanelGeometry(visibleAX: screen, coordinates: ScreenCoordinateSpace(primaryHeight: screen.height), edge: edge,
                                           metrics: StripMetrics(cardHeight: 120, spacing: 8, perspective: 0.84, alignment: alignment,
                                                                 shrink: shrink), marginX: marginX)
            func stages(_ keys: [String]) -> [StripRenderStage] {
                keys.map { StripRenderStage(key: $0, windows: [StripRenderWindow(id: 1, pid: -1, frameAX: screen)]) }
            }
            let area = panel.visibleArea(clearance: 4)
            let first = StripPresentation.empty.update(to: stages(["A", "B", "C", "D"]), in: panel, dropInKey: nil, origins: nil,
                                                       physics: .balanced)
            let origins = Dictionary(uniqueKeysWithValues: first.layout.slots.map { ($0.key, StripMotionOrigin(centerY: $0.centerY)) })
            let second = first.presentation.update(to: stages(["E", "C", "A", "B", "D"]), in: panel, dropInKey: "E", origins: origins,
                                                   physics: .balanced)
            let timeline = StripShiftTimeline(StripShiftPlayback(plan: second.shiftPlan, now: 0, previous: nil, from: first.layout,
                                                                 to: second.layout), now: 0)
            #expect(timeline.times.count > 16)
            var lines: [CGFloat] = []
            for (index, slot) in second.layout.slots.enumerated() {
                let old = first.layout.slots.first { $0.key == slot.key }
                let shift = StripSlotShift(slot: slot.geometry, fromCenterY: old?.centerY ?? slot.centerY + 144,
                                           previousSlot: old?.geometry, previousProjection: .identity)
                let poses = StripCardPoses(slot, at: index, timeline: timeline, shift: shift, startScale: old?.geometry.decorationScale)
                let row = try #require(StripIconRow.corner(badgeWidths: [nil, nil], onLeft: panel.onLeft, poses: poses, scale: 1.12,
                                                           area: area, timeline: timeline, previous: nil, after: 0))
                let icon = row.iconPath(panel.onLeft ? 0 : 1).all, half = row.iconSide * 0.4
                for (pose, center) in zip(poses.all, icon) {
                    let letter = StripLetterPose(on: pose, ink: ink, iconScale: 1.12, area: area, own: []).position
                    let frames = [ink.offsetBy(dx: letter.x, dy: letter.y),
                                  CGRect(x: center.x - half, y: center.y - half, width: 2 * half, height: 2 * half)].map(pose.panelFrame)
                    lines += frames.map { panel.onLeft ? $0.minX : $0.maxX }
                }
            }
            #expect(lines.max()! - lines.min()! < 0.01)
        }
    }

    /// The same for the letters as they are drawn, with and without snapshots, whatever the glyph.
    @Test(arguments: [StripEdge.left, .right], [CGFloat(0), 20])
    func drawnLettersShareOneVerticalLine(edge: StripEdge, marginX: CGFloat) throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = StripPanelGeometry(visibleAX: screen, coordinates: ScreenCoordinateSpace(primaryHeight: screen.height), edge: edge,
                                       metrics: StripMetrics(alignment: .bottom, shrink: .up), marginX: marginX)
        let keys = ["W", "I", "10", "mail"]
        let stages = keys.map { StripRenderStage(key: $0, windows: [StripRenderWindow(id: 1, pid: -1, frameAX: screen)]) }
        let update = StripPresentation.empty.update(to: stages, in: panel, dropInKey: nil, origins: nil, physics: .balanced)
        var lines: [CGFloat] = []
        for snapshotsEnabled in [true, false] {
            let style = StripStyle(snapshotsEnabled: snapshotsEnabled, animations: false, reduceMotion: false, badges: [:])
            var drawing = StripDrawing(update, in: panel, style: style, scale: 2, previous: DrawnStrip(), displayed: [:],
                                       now: 0, icons: AppIconCache(), snapshots: WindowSnapshots())
            drawing.drawCards()
            for key in keys {
                let slot = try #require(drawing.drawn.slots[key]), letter = try #require(slot.letter).layer
                let badge = try #require(BadgeImage.label(key, scale: drawing.rasterScale, maxWidth: 1000))
                let frame = letter.convert(badge.ink(in: letter.bounds.size), to: slot.preview)
                lines.append(edge == .left ? frame.minX : frame.maxX)
            }
        }
        // Layers of different scales round to half a pixel at most.
        #expect(lines.max()! - lines.min()! < 0.5)
    }

    @Test(arguments: [StripEdge.left, .right], [CGFloat(0), 40])
    func lettersStayOnTheScreen(edge: StripEdge, marginX: CGFloat) throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = StripPanelGeometry(visibleAX: screen, coordinates: ScreenCoordinateSpace(primaryHeight: screen.height),
                                       edge: edge, metrics: StripMetrics(), marginX: marginX)
        let keys = ["A", "B", "a workspace with a name wider than the strip"]
        let stages = keys.map { StripRenderStage(key: $0, windows: [StripRenderWindow(id: 1, pid: -1, frameAX: screen)]) }
        let update = StripPresentation.empty.update(to: stages, in: panel, dropInKey: nil, origins: nil, physics: .balanced)
        for snapshotsEnabled in [true, false] {
            let style = StripStyle(snapshotsEnabled: snapshotsEnabled, animations: false, reduceMotion: false, badges: [:])
            var drawing = StripDrawing(update, in: panel, style: style, scale: 2, previous: DrawnStrip(), displayed: [:],
                                       now: 0, icons: AppIconCache(), snapshots: WindowSnapshots())
            drawing.drawCards()
            for key in keys {
                let slot = try #require(drawing.drawn.slots[key]), letter = try #require(slot.letter).layer
                let frame = letter.convert(letter.bounds, to: slot.preview).offsetBy(dx: panel.frameAppKit.minX, dy: 0)
                #expect(frame.minX > max(screen.minX, panel.frameAppKit.minX) && frame.maxX < min(screen.maxX, panel.frameAppKit.maxX))
            }
        }
    }
}

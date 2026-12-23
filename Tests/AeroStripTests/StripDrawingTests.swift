import QuartzCore
import StripCore
import Testing
@testable import AeroStrip

struct StripDrawingTests {
    /// Outer sides of the drawn letters are on one line, with and without snapshots, whatever the glyph.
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
            var drawing = StripDrawing(update, in: panel, style: style, scale: 2, previous: DrawnStrip(),
                                       now: 0, icons: AppIconCache(), snapshots: WindowSnapshots())
            drawing.drawCards()
            for key in keys {
                let slot = try #require(drawing.drawn.slots[key]), letter = try #require(slot.letter)
                let badge = try #require(BadgeImage.label(key, scale: 2 * panel.imageScale, maxWidth: 1000))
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
            var drawing = StripDrawing(update, in: panel, style: style, scale: 2, previous: DrawnStrip(),
                                       now: 0, icons: AppIconCache(), snapshots: WindowSnapshots())
            drawing.drawCards()
            for key in keys {
                let slot = try #require(drawing.drawn.slots[key]), letter = try #require(slot.letter)
                let frame = letter.convert(letter.bounds, to: slot.preview).offsetBy(dx: panel.frameAppKit.minX, dy: 0)
                #expect(frame.minX > max(screen.minX, panel.frameAppKit.minX) && frame.maxX < min(screen.maxX, panel.frameAppKit.maxX))
            }
        }
    }
}

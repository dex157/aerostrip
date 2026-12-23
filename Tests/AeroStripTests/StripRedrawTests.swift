import Foundation
import StripCore
import Testing
@testable import AeroStrip

struct StripRedrawTests {
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private static let resized = CGRect(x: 0, y: 0, width: 1440, height: 800)
    private static let halfWindow = CGRect(x: 0, y: 0, width: 720, height: 900)

    /// What is asked for. The defaults are what `drawn` shows.
    private struct Request {
        var keys = ["A", "B"]
        var window = StripRedrawTests.screen
        var screen = StripRedrawTests.screen
        var style = StripStyle(snapshotsEnabled: false, animations: true, reduceMotion: false, badges: [:])
        var scale: CGFloat = 2

        var panel: StripPanelGeometry {
            StripPanelGeometry(visibleAX: screen, coordinates: ScreenCoordinateSpace(primaryHeight: 900), edge: .right,
                               metrics: StripMetrics())
        }
        var decorations: [StripCardDecorations] { keys.map { _ in StripCardDecorations(rows: [], letter: nil) } }

        func update(from presentation: StripPresentation, dropInKey: String? = nil,
                    origins: [String: StripMotionOrigin]? = nil) -> StripUpdate {
            let stages = keys.map { StripRenderStage(key: $0, windows: [StripRenderWindow(id: 1, pid: -1, frameAX: window)]) }
            return presentation.update(to: stages, in: panel, dropInKey: dropInKey, origins: origins, physics: .balanced)
        }
    }

    /// Card A drops in above B at time 0.
    private let drawn: DrawnStrip
    private let end: TimeInterval

    init() throws {
        let before = Request(keys: ["B"]), request = Request()
        let previous = StripMotion(before.update(from: .empty), decorations: before.decorations, in: before.panel, previous: StripMotion(), at: 0)
        let update = request.update(from: previous.presentation, dropInKey: "A", origins: [:])
        let motion = StripMotion(update, decorations: request.decorations, in: request.panel, previous: previous, at: 0)
        #expect(motion.dropStart == 0)
        drawn = DrawnStrip(motion: motion, style: request.style, scale: request.scale, isComplete: true)
        end = try #require(motion.remainingShift(at: 0))
    }

    private func redraw(_ request: Request, of drawn: DrawnStrip? = nil, at now: TimeInterval) -> StripRedraw {
        let drawn = drawn ?? self.drawn
        return drawn.redraw(as: request.update(from: drawn.presentation).layout, style: request.style, scale: request.scale, at: now)
    }

    @Test func theSameStripIsKeptOnceItIsAtRest() {
        #expect(redraw(Request(), at: end / 4) == .wait(end - end / 4))
        #expect(redraw(Request(), at: end) == .keep)
    }

    @Test func changesInsideTheCardsWaitForTheShiftToEnd() {
        let still = StripStyle(snapshotsEnabled: false, animations: true, reduceMotion: true, badges: [:])
        let moved = Self.screen.offsetBy(dx: 1440, dy: 0)
        for request in [Request(window: Self.halfWindow), Request(screen: moved), Request(style: still), Request(scale: 1)] {
            #expect(redraw(request, at: end / 2) == .wait(end / 2))
            #expect(redraw(request, at: end) == .draw)
        }
    }

    @Test func otherCardsAndContentNeverWait() {
        let badged = StripStyle(snapshotsEnabled: false, animations: true, reduceMotion: false, badges: ["/Applications/Mail.app": "1"])
        let snapshots = StripStyle(snapshotsEnabled: true, animations: true, reduceMotion: false, badges: [:])
        for request in [Request(keys: ["C", "A", "B"]), Request(keys: ["B", "A"]), Request(keys: ["B"]), Request(style: badged),
                        Request(style: snapshots), Request(screen: Self.resized)] {
            #expect(redraw(request, at: end / 2) == .draw)
        }
    }

    @Test func anUnfinishedStripIsDrawnAgain() {
        var unfinished = drawn
        unfinished.isComplete = false
        for time in [end / 2, end] { #expect(redraw(Request(), of: unfinished, at: time) == .draw) }
        #expect(redraw(Request(), of: DrawnStrip(), at: 0) == .draw)
    }
}

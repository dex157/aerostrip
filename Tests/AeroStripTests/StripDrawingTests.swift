import AppKit
import StripCore
import Testing
@testable import AeroStrip

struct StripDrawingTests {
    /// Outer sides of the drawn letters are on one line, whatever the kind of card and the glyph.
    @Test(arguments: [StripEdge.left, .right], [CGFloat(0), 20])
    func drawnLettersShareOneVerticalLine(edge: StripEdge, marginX: CGFloat) throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = StripPanelGeometry(visibleAX: screen, coordinates: ScreenCoordinateSpace(primaryHeight: screen.height), edge: edge,
                                       metrics: StripMetrics(alignment: .bottom, shrink: .up), marginX: marginX)
        let keys = ["W", "I", "10", "mail"]
        let stages = keys.map { StripRenderStage(key: $0, windows: [StripRenderWindow(id: 1, pid: -1, frameAX: screen)]) }
        var lines: [CGFloat] = []
        for cards in CardKind.allCases {
            let drawn = draw(stages, in: panel, cards: cards)
            for key in keys {
                let slot = try #require(drawn.slots[key]), letter = try #require(slot.letter)
                let badge = try #require(BadgeImage.letter(key, scale: 2 * panel.imageScale, maxWidth: 1000))
                let size = letter.bounds.size, ink = badge.visibleUnitRect.applying(CGAffineTransform(scaleX: size.width, y: size.height))
                let frame = letter.convert(ink, to: slot.preview)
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
        for cards in CardKind.allCases {
            let drawn = draw(stages, in: panel, cards: cards)
            for key in keys {
                let slot = try #require(drawn.slots[key]), letter = try #require(slot.letter)
                let frame = letter.convert(letter.bounds, to: slot.preview).offsetBy(dx: panel.frameAppKit.minX, dy: 0)
                #expect(frame.minX > max(screen.minX, panel.frameAppKit.minX) && frame.maxX < min(screen.maxX, panel.frameAppKit.maxX))
            }
        }
    }
}

/// Draws the cards at rest.
struct StripMotionEndTests {
    /// The click band holds the place of a card that left until the shift ends, even if no other card moves.
    @Test func motionEndsWithTheShiftWhenTheRemainingCardsAreStill() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = StripPanelGeometry(visibleAX: screen, coordinates: ScreenCoordinateSpace(primaryHeight: screen.height), edge: .right,
                                       metrics: StripMetrics(cardHeight: 120, perspective: 0, alignment: .bottom, shrink: .off))
        let style = StripStyle(cards: .icons, animations: true, reduceMotion: false, badges: [:])
        func show(_ keys: [String], after previous: DrawnStrip, at now: TimeInterval) -> (drawn: DrawnStrip, end: TimeInterval?) {
            let stages = keys.map { StripRenderStage(key: $0, windows: [StripRenderWindow(id: 1, pid: -1, frameAX: screen)]) }
            let update = previous.presentation.update(to: stages, in: panel, dropInKey: nil, origins: previous.motionOrigins(at: now),
                                                      physics: .balanced)
            var drawing = StripDrawing(update, in: panel, style: style, scale: 2, previous: previous, now: now, icons: AppIconCache(),
                                       snapshots: WindowSnapshots())
            drawing.drawCards()
            let end = drawing.startAnimations(at: now)
            return (drawing.drawn, end)
        }
        let first = show(["B", "C"], after: DrawnStrip(), at: 0)
        #expect(first.end == nil)
        let second = show(["C"], after: first.drawn, at: 1)
        let remaining = try #require(second.drawn.motion.remainingShift(at: 1))
        #expect(second.drawn.motion.cards.allSatisfy { !$0.offsetY.moves && !$0.projection.moves })
        #expect(second.end == 1 + remaining)
    }
}

/// A snapshot is cropped to the frame the window will have, and never distorted.
@Test func aSnapshotOfAnotherSizeShowsItsTopLeftCorner() {
    let window = CGSize(width: 1600, height: 1000)
    #expect(ThumbnailLayer.shownPart(of: window, in: window) == CGRect(x: 0, y: 0, width: 1, height: 1))
    #expect(ThumbnailLayer.shownPart(of: window, in: CGSize(width: 800, height: 1000)) == CGRect(x: 0, y: 0, width: 0.5, height: 1))
    #expect(ThumbnailLayer.shownPart(of: CGSize(width: 800, height: 1000), in: window) == CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
}

@Test func onlyTheMarkedCardHasAnOutline() throws {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let panel = StripPanelGeometry(visibleAX: screen, coordinates: ScreenCoordinateSpace(primaryHeight: 900), edge: .right,
                                   metrics: StripMetrics())
    let stages = ["A", "B"].map { StripRenderStage(key: $0, windows: [StripRenderWindow(id: 1, pid: -1, frameAX: screen)]) }
    let drawn = draw(stages, in: panel, cards: .blanks)
    let first = try #require(drawn.slots["A"]), second = try #require(drawn.slots["B"])
    first.mark(true)
    #expect(first.item.borderWidth > 0 && second.item.borderWidth == 0)
    first.mark(false)
    #expect(first.item.borderWidth == 0 && first.item.cornerRadius == 0)
}

private func draw(_ stages: [StripRenderStage], in panel: StripPanelGeometry, cards: CardKind, badges: [String: String] = [:],
                  icons: [ProcessID: AppIcon] = [:], snapshots: WindowSnapshots = WindowSnapshots()) -> DrawnStrip {
    let update = StripPresentation.empty.update(to: stages, in: panel, dropInKey: nil, origins: nil, physics: .balanced)
    let style = StripStyle(cards: cards, animations: false, reduceMotion: false, badges: badges)
    var drawing = StripDrawing(update, in: panel, style: style, scale: 2, previous: DrawnStrip(), now: 0,
                               icons: AppIconCache(icons), snapshots: snapshots)
    drawing.drawCards()
    return drawing.drawn
}

/// What each kind of card shows of its windows and apps.
struct CardContentTests {
    private static let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1), blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
    private static let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

    private let panel = StripPanelGeometry(visibleAX: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                           coordinates: ScreenCoordinateSpace(primaryHeight: 900), edge: .left, metrics: StripMetrics())

    /// An icon at the scale `draw` asks for, with a mark if it has a `background`.
    private func icon(_ app: String, framed: Bool, background: CGColor? = nil) throws -> AppIcon {
        let context = try #require(makeBitmap(width: 8, height: 8)), mark = try #require(makeBitmap(width: 4, height: 4)?.makeImage())
        return AppIcon(scale: 2 * panel.imageScale, framed: framed, bitmap: try #require(context.makeImage()),
                       visibleUnitRect: CGRect(x: 0, y: 0, width: 1, height: 1), applicationURL: URL(fileURLWithPath: app),
                       artwork: background.map { WindowIconArtwork(mark: mark, background: $0, isNearWhite: $0 == Self.white) })
    }

    /// A card with a window for each process: side by side, or in an accordion.
    private func stage(_ pids: [ProcessID], accordion: Bool = false) -> StripRenderStage {
        StripRenderStage(key: "A", windows: pids.enumerated().map { index, pid in
            let x = CGFloat(index) * (accordion ? 30 : 300), width: CGFloat = accordion ? 1380 : 300
            return StripRenderWindow(id: WindowID(index + 1), pid: pid, frameAX: CGRect(x: x, y: 0, width: width, height: 900))
        })
    }

    /// The layer with the windows of the only card, and the layers that hold what is inside them.
    private func windows(_ drawn: DrawnStrip) throws -> (card: CALayer, contents: [CALayer]) {
        let card = try #require(drawn.slots["A"]?.preview.sublayers?.first)
        return (card, try (card.sublayers ?? []).map { try #require($0.sublayers?.first) })
    }

    private func decorations(_ drawn: DrawnStrip) throws -> [CALayer] { try #require(drawn.slots["A"]).icons.sublayers ?? [] }

    private func images(_ layers: [CALayer]) -> [CGImage] { layers.map { $0.contents as! CGImage } }

    @Test(arguments: [CardKind.snapshots, .blanks])
    func cardWithThumbnailsShowsUpToFourAppsWithTheirBadges(cards: CardKind) throws {
        let icons = try Dictionary(uniqueKeysWithValues: (1...5).map { pid in
            (ProcessID(pid), try icon("/\(pid).app", framed: false))
        })
        // The first app has two windows, the fifth has no place in the row.
        let drawn = draw([stage([1, 1, 2, 3, 4, 5])], in: panel, cards: cards,
                         badges: ["/1.app": "1", "/3.app": "3", "/5.app": "5"], icons: icons)
        let layers = try decorations(drawn), shown = images(layers)
        #expect(drawn.isComplete)
        #expect(layers.count == 6)
        // A badge follows its icon.
        for (index, pid) in [(0, 1), (2, 2), (3, 3), (5, 4)] { #expect(shown[index] === icons[ProcessID(pid)]?.bitmap) }
        #expect(layers.allSatisfy { $0.shadowOpacity == CardStyle.shadowOpacity })
    }

    /// The front window covers the others, but not their icons.
    @Test func anIconStandsForTheWindowOfItsApp() throws {
        let icons = try Dictionary(uniqueKeysWithValues: (1...2).map { (ProcessID($0), try icon("/\($0).app", framed: false)) })
        let drawn = draw([stage([1, 2], accordion: true)], in: panel, cards: .snapshots, icons: icons)
        let slot = try #require(drawn.layout.slots.first), layers = try #require(drawn.slots["A"])
        #expect(layers.apps.map(\.pid) == [1, 2])
        // The first icon is in front of the second, which starts at its right side.
        let frames = layers.apps.map { $0.icon.convert($0.icon.bounds, to: layers.foreground) }
        #expect(drawn.window(at: CGPoint(x: frames[0].midX, y: frames[0].midY), on: slot)?.pid == 1)
        #expect(drawn.window(at: CGPoint(x: frames[1].maxX - 1, y: frames[1].midY), on: slot)?.pid == 2)
        #expect(drawn.window(at: CGPoint(x: slot.hitRect.midX, y: slot.centerY), on: slot)?.pid == 2)
    }

    @Test func snapshotCardShowsSnapshotsOnItsOwnBackground() throws {
        let stage = stage([1, 2]), request = UUID(), image = try #require(makeBitmap(width: 1, height: 1)?.makeImage())
        var snapshots = WindowSnapshots()
        _ = snapshots.begin(request, stages: [stage], periodic: false)
        _ = snapshots.publish(WindowSnapshot(image: image, windowSize: stage.windows[0].frameAX.size), for: 1, request: request)
        let drawn = draw([stage], in: panel, cards: .snapshots, snapshots: snapshots)
        let (card, contents) = try windows(drawn)
        #expect(card.backgroundColor != nil)
        #expect(contents[0].contents as AnyObject? === image && contents[0].backgroundColor == nil)
        #expect(contents[1].contents == nil && contents[1].backgroundColor == ThumbnailLayer.placeholder)
        #expect(contents[0] === drawn.thumbnails[1]?.layer && contents[1] === drawn.thumbnails[2]?.layer)

        // A blank card is the same without the snapshot.
        let blank = try windows(draw([stage], in: panel, cards: .blanks, snapshots: snapshots))
        #expect(blank.card.backgroundColor == card.backgroundColor)
        #expect(blank.contents.allSatisfy { $0.contents == nil && $0.backgroundColor == ThumbnailLayer.placeholder })
    }

    @Test func iconCardFillsEachWindowAndBadgesAnAppOnce() throws {
        let icons = [1: try icon("/1.app", framed: true, background: Self.red), 2: try icon("/2.app", framed: true, background: Self.white),
                     3: try icon("/3.app", framed: true)] as [ProcessID: AppIcon]
        let drawn = draw([stage([1, 1, 2, 3])], in: panel, cards: .icons, badges: ["/1.app": "1"], icons: icons)
        let (card, contents) = try windows(drawn), layers = try decorations(drawn), shown = images(layers)
        #expect(drawn.isComplete && drawn.thumbnails.isEmpty)
        #expect(card.backgroundColor == nil)
        #expect(contents.map(\.backgroundColor) == [Self.red, Self.red, Self.white, ThumbnailLayer.placeholder])
        #expect(contents.allSatisfy { $0.contents == nil })
        // The mark and its badge, the same mark alone, a mark on white, and a whole icon without a mark.
        #expect(layers.count == 5)
        #expect(shown[0] === icons[1]?.artwork?.mark && shown[2] === icons[1]?.artwork?.mark)
        #expect(shown[3] === icons[2]?.artwork?.mark && shown[4] === icons[3]?.bitmap)
        #expect(layers.map { $0.shadowOpacity > 0 } == [true, true, true, false, true])
    }

    @Test func accordionSharesOneBackdropOnlyBetweenDifferentApps() throws {
        let icons = [1: try icon("/1.app", framed: true, background: Self.red),
                     2: try icon("/2.app", framed: true, background: Self.blue)] as [ProcessID: AppIcon]
        let mixed = try windows(draw([stage([1, 2], accordion: true)], in: panel, cards: .icons, icons: icons)).contents
        let backdrops = images(mixed)
        #expect(backdrops[0] === backdrops[1])
        // Together the parts cover the backdrop from side to side.
        #expect(mixed[0].contentsRect.minX == 0 && mixed[1].contentsRect.minX > 0)
        #expect(abs(mixed[1].contentsRect.maxX - 1) < 1e-9 && mixed[0].contentsRect.maxX < 1)

        let same = try windows(draw([stage([1, 1], accordion: true)], in: panel, cards: .icons, icons: icons)).contents
        #expect(same.allSatisfy { $0.contents == nil && $0.backgroundColor == Self.red })
    }

    /// Process -1 does not exist, so its icon cannot be loaded.
    @Test(arguments: CardKind.allCases)
    func missingIconLeavesTheCardIncomplete(cards: CardKind) throws {
        let icons = [1: try icon("/1.app", framed: cards == .icons)] as [ProcessID: AppIcon]
        let drawn = draw([stage([1, -1])], in: panel, cards: cards, icons: icons)
        #expect(!drawn.isComplete)
        #expect(images(try decorations(drawn)).map { $0 === icons[1]?.bitmap } == [true])
        #expect(try windows(drawn).contents.count == 2)
    }
}

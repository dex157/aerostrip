import CoreGraphics
import Foundation
import StripCore
import Testing

/// The strip's decorations at rest: an icon in the corner of each card, and its letter.
struct StripDecorationTests {
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private static let letterSize = CGSize(width: 16, height: 16)

    private struct Card {
        let slot: StripSlotLayout
        let icon: CGRect
        let letter: CGRect

        func height(of edge: (left: CGPoint, right: CGPoint), at x: CGFloat) -> CGFloat {
            edge.left.y + (edge.right.y - edge.left.y) * (x - edge.left.x) / (edge.right.x - edge.left.x)
        }
        func bottom(at x: CGFloat) -> CGFloat { height(of: slot.geometry.panelQuad.bottomEdge, at: x) }
        func top(at x: CGFloat) -> CGFloat { height(of: slot.geometry.panelQuad.topEdge, at: x) }
    }

    private func cards(_ edge: StripEdge, size: CGFloat,
                       alignment: StripAlignment = .bottom) throws -> (cards: [Card], panel: StripPanelGeometry) {
        let panel = StripPanelGeometry(visibleAX: Self.screen, coordinates: ScreenCoordinateSpace(primaryHeight: Self.screen.height),
                                       edge: edge, metrics: StripMetrics(cardHeight: size, alignment: alignment))
        let stages = (1...5).map { StripRenderStage(key: String($0), windows: [StripRenderWindow(id: 1, pid: 1, frameAX: Self.screen)]) }
        let update = StripPresentation.empty.update(to: stages, in: panel, dropInKey: nil, origins: nil, physics: .balanced)
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        let decorations = StripCardDecorations(rows: [.init([StripIcon(.icon(ink: whole), badge: nil)], at: .corner)],
                                               letter: StripImageSize(size: Self.letterSize, ink: whole))
        let motion = StripMotion(update, decorations: update.layout.slots.map { _ in decorations }, in: panel, previous: StripMotion(), at: 0)
        let cards = try zip(update.layout.slots, motion.cards).map { slot, card in
            let row = try #require(card.rows[0]), letter = try #require(card.letter), scale = card.decorationScale.resting
            func frame(_ center: CGPoint, _ size: CGSize) -> CGRect {
                CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
                    .applying(CGAffineTransform(scaleX: scale, y: scale))
            }
            let corner = letter.corner.resting, side = row.icons[0].side
            return Card(slot: slot, icon: frame(row.icons[0].center.resting, CGSize(width: side, height: side)),
                        letter: frame(CGPoint(x: corner.x, y: corner.y + letter.slide.resting),
                                      CGSize(width: Self.letterSize.width * row.scale, height: Self.letterSize.height * row.scale)))
        }
        return (cards, panel)
    }

    @Test(arguments: [StripEdge.left, .right], [StripAlignment.bottom, .center, .top])
    func letterHangsOverTheIcon(edge: StripEdge, alignment: StripAlignment) throws {
        for card in try cards(edge, size: 150, alignment: alignment).cards {
            // Both are in the corners next to the screen edge.
            let middle = card.slot.hitRect.midX
            #expect((card.icon.midX < middle) == (edge == .left) && (card.letter.midX < middle) == (edge == .left))
            // The rounded tile almost touches the edge, so the corner of its box can be a little outside.
            let gap = [card.letter.minX, card.letter.maxX].map { card.top(at: $0) - card.letter.maxY }.min()!
            #expect(gap > -2 && gap < 2, "gap \(gap)")
        }
    }

    @Test(arguments: [StripEdge.left, .right])
    func iconsStayOnTheScreenAndOnTheirOwnCard(edge: StripEdge) throws {
        let (cards, panel) = try cards(edge, size: 150)
        #expect(cards.count == 5)
        let area = panel.decorationArea
        for card in cards {
            // The picture of an icon is a rounded square inside a transparent margin.
            let picture = card.icon.insetBy(dx: card.icon.width * 0.1, dy: card.icon.width * 0.1)
            #expect(picture.minX >= area.lowerBound - 0.01 && picture.maxX <= area.upperBound + 0.01)
            let radius = picture.width * 0.22
            for angle in stride(from: 0, to: 2 * CGFloat.pi, by: .pi / 16) {
                let centers = picture.insetBy(dx: radius, dy: radius)
                let x = (cos(angle) < 0 ? centers.minX : centers.maxX) + radius * cos(angle)
                let y = (sin(angle) < 0 ? centers.minY : centers.maxY) + radius * sin(angle)
                #expect(y > card.bottom(at: x) && y < card.top(at: x))
            }
        }
    }

    /// The icon stops at the middle of a card too low for both, and the letter rises above it.
    @Test func letterKeepsOffTheIconOnALowCard() throws {
        for card in try cards(.right, size: 48).cards {
            let quad = card.slot.geometry.panelQuad
            #expect(card.icon.midY <= (quad.bottomRight.y + quad.topRight.y) / 2 + 0.01)
            #expect(card.letter.midY <= quad.topRight.y + 0.01)
            #expect(card.letter.minY > card.icon.maxY || abs(card.letter.midY - quad.topRight.y) < 0.01)
        }
    }
}

import CoreGraphics
import StripCore
import Testing

struct WindowCarryTests {
    private static let frame = CGRect(x: 100, y: 100, width: 600, height: 400)
    private static let title = CGPoint(x: 400, y: 110)

    /// Whether a press on the title bar carries the window when the pointer moves by `pointer` and the window by `window`.
    private func carries(pointer: CGVector, window: CGVector, resizedBy change: CGFloat = 0) throws -> Bool {
        var carry = try #require(WindowCarry(at: Self.title, in: [DesktopWindowEntry(id: 1, boundsAX: Self.frame)]))
        var frame = Self.frame.offsetBy(dx: window.dx, dy: window.dy)
        frame.size.width += change
        carry.observe(frame, at: CGPoint(x: Self.title.x + pointer.dx, y: Self.title.y + pointer.dy))
        return carry.isConfirmed
    }

    @Test func aCarriedWindowFollowsThePointer() throws {
        #expect(try carries(pointer: CGVector(dx: 300, dy: 40), window: CGVector(dx: 300, dy: 40)))
        // It lags a little behind.
        #expect(try carries(pointer: CGVector(dx: 300, dy: 40), window: CGVector(dx: 260, dy: 35)))
        // It stops at the menu bar.
        #expect(try carries(pointer: CGVector(dx: 300, dy: -100), window: CGVector(dx: 300, dy: -60)))
    }

    @Test func otherDragsDoNotCarryTheWindow() throws {
        // Selected text.
        #expect(try !carries(pointer: CGVector(dx: 300, dy: 0), window: .zero))
        // A window resized by its left edge.
        #expect(try !carries(pointer: CGVector(dx: 100, dy: 0), window: CGVector(dx: 100, dy: 0), resizedBy: -100))
        // The press brought the window to the front of its accordion.
        #expect(try !carries(pointer: CGVector(dx: 48, dy: 0), window: CGVector(dx: 30, dy: 0)))
        #expect(try !carries(pointer: CGVector(dx: 300, dy: 0), window: CGVector(dx: -30, dy: 0)))
    }

    @Test func aCarryStaysConfirmed() throws {
        var carry = try #require(WindowCarry(at: Self.title, in: [DesktopWindowEntry(id: 1, boundsAX: Self.frame)]))
        let pointer = CGPoint(x: Self.title.x + 300, y: Self.title.y)
        carry.observe(Self.frame.offsetBy(dx: 300, dy: 0), at: pointer)
        carry.observe(Self.frame, at: pointer)
        #expect(carry.isConfirmed)
        let checksAgain = carry.needsCheck(at: CGPoint(x: 2000, y: 0))
        #expect(!checksAgain)
    }

    @Test func thePressIsOnTheFrontWindow() {
        let entries = [DesktopWindowEntry(id: 1, boundsAX: CGRect(x: 0, y: 0, width: 50, height: 50)),
                       DesktopWindowEntry(id: 2, boundsAX: Self.frame), DesktopWindowEntry(id: 3, boundsAX: Self.frame)]
        #expect(WindowCarry(at: Self.title, in: entries)?.window == 2)
        #expect(WindowCarry(at: CGPoint(x: 1000, y: 1000), in: entries) == nil)
    }

    @Test func checksGetRarerWithTheDistance() throws {
        var carry = try #require(WindowCarry(at: Self.title, in: [DesktopWindowEntry(id: 1, boundsAX: Self.frame)]))
        let checked = (0...1000).filter { carry.needsCheck(at: CGPoint(x: Self.title.x + CGFloat($0), y: Self.title.y)) }
        #expect(checked == [48, 96, 192, 384, 768])
    }
}

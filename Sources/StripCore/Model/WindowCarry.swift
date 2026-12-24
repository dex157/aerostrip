import CoreGraphics

/// A press on a window of another app, once the pointer moves with the button down. It looks the same whether the user
/// carries the window, resizes it or selects text in it: the window is carried when it follows the pointer.
package struct WindowCarry: Equatable, Sendable {
    /// How far the pointer moves, in points, before the first check. A press can also shift a window by itself, when it
    /// brings the window to the front of an accordion.
    private static let firstCheck: CGFloat = 48
    /// The part of the pointer's way a carried window covers at least. It lags behind, and it stops at the menu bar.
    private static let followedPart: CGFloat = 0.75

    package let window: WindowID
    package private(set) var isConfirmed = false
    private let startAX: CGPoint
    private let frameAX: CGRect
    private var nextCheck = Self.firstCheck

    /// `entries` are the windows on the screen, front to back. Nil when there is none under the pointer.
    package init?(at pointerAX: CGPoint, in entries: [DesktopWindowEntry]) {
        guard let entry = entries.first(where: { $0.boundsAX.contains(pointerAX) }) else { return nil }
        window = entry.id
        startAX = pointerAX
        frameAX = entry.boundsAX
    }

    /// Whether to look where the window is now and pass that to `observe`. The distance between the checks doubles, so that
    /// a long selection of text does not cause many.
    package mutating func needsCheck(at pointerAX: CGPoint) -> Bool {
        let distance = hypot(pointerAX.x - startAX.x, pointerAX.y - startAX.y)
        guard !isConfirmed, distance >= nextCheck else { return false }
        while nextCheck <= distance { nextCheck *= 2 }
        return true
    }

    /// Takes the frame of the window, read when the pointer was at `pointerAX` or a little later.
    package mutating func observe(_ frame: CGRect, at pointerAX: CGPoint) {
        guard abs(frame.width - frameAX.width) <= 2, abs(frame.height - frameAX.height) <= 2 else { return }
        let pointer = CGVector(dx: pointerAX.x - startAX.x, dy: pointerAX.y - startAX.y)
        let along = (frame.minX - frameAX.minX) * pointer.dx + (frame.minY - frameAX.minY) * pointer.dy
        let way = pointer.dx * pointer.dx + pointer.dy * pointer.dy
        isConfirmed = isConfirmed || (way > 0 && along >= way * Self.followedPart)
    }
}

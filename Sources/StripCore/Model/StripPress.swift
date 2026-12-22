import CoreGraphics

/// A press on a card, from mouse down to mouse up. It is a click until the pointer moves too far.
package struct StripPress: Equatable, Sendable {
    /// Distance in points beyond which a press is no longer a click.
    private static let dragThreshold: CGFloat = 6

    private let key: String
    private let start: CGPoint
    private var moved = false

    /// `key` is the pressed card, `pointer` is in screen coordinates.
    package init(on key: String, pointer: CGPoint) {
        self.key = key
        start = pointer
    }

    package mutating func drag(to pointer: CGPoint) {
        moved = moved || hypot(pointer.x - start.x, pointer.y - start.y) > Self.dragThreshold
    }

    /// The card this press clicks when the button is released now.
    package var clickedKey: String? { moved ? nil : key }
}

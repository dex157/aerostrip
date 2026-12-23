import Foundation

/// A property of the strip from now until it comes to rest.
package struct StripTrack<Value> {
    /// The value at each of `times`. Empty when nothing moves.
    package let moving: [Value]
    package let resting: Value
    /// Seconds from the start of the motion.
    package let times: [TimeInterval]

    /// The value before the first frame is shown.
    var first: Value { moving.first ?? resting }
    var all: [Value] { moving + [resting] }
    /// The same times, with a single one at rest.
    var ticks: [TimeInterval] { times.isEmpty ? [0] : times }

    func map<Other>(_ transform: (Value) -> Other) -> StripTrack<Other> {
        StripTrack<Other>(moving: moving.map(transform), resting: transform(resting), times: times)
    }

    /// `other` must have the same times.
    func combined<Other, Result>(with other: StripTrack<Other>, _ transform: (Value, Other) -> Result) -> StripTrack<Result> {
        StripTrack<Result>(moving: zip(moving, other.moving).map(transform), resting: transform(resting, other.resting), times: times)
    }
}

extension StripTrack where Value: Equatable {
    package var moves: Bool { moving.contains { $0 != resting } }
}

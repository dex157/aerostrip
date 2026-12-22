import CoreGraphics
import Foundation
import StripCore
import Testing
@testable import AeroStrip

struct WindowSnapshotsTests {
    private static let size = CGSize(width: 800, height: 600)
    private let window = StripRenderWindow(id: 1, pid: 2, frameAX: CGRect(origin: .zero, size: size))
    private var card: StripRenderStage { StripRenderStage(key: "A", windows: [window]) }

    private func makeSnapshot() throws -> WindowSnapshot {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        return WindowSnapshot(image: try #require(context.makeImage()), windowSize: Self.size)
    }

    @Test func captureOnEntryAndTimerOnly() throws {
        var store = WindowSnapshots()
        let snapshot = try makeSnapshot()
        let first = UUID(), timer = UUID(), next = UUID()
        let entering = store.begin(first, stages: [card], periodic: false)
        #expect(entering == [window])
        let inFlight = store.begin(UUID(), stages: [card], periodic: true)
        #expect(inFlight.isEmpty)
        let accepted = store.publish(snapshot, for: 1, request: first)
        #expect(accepted)
        let settled = store.begin(UUID(), stages: [card], periodic: false)
        #expect(settled.isEmpty)
        let onTimer = store.begin(timer, stages: [card], periodic: true)
        #expect(onTimer == [window])
        let afterLeaving = store.begin(UUID(), stages: [], periodic: false)
        #expect(afterLeaving.isEmpty)
        let returning = store.begin(next, stages: [card], periodic: false)
        #expect(returning == [window])
        let late = store.publish(snapshot, for: 1, request: timer)
        #expect(!late)
        store.finish(next)
        #expect(store.thumbnailImage(for: 1, matching: Self.size) === snapshot.image)
        let afterFailure = store.begin(UUID(), stages: [card], periodic: false)
        #expect(afterFailure == [window])
    }

    /// Pausing capture finishes its requests: a screenshot already in flight must not be published afterwards.
    @Test func finishedRequestsCannotPublish() throws {
        var store = WindowSnapshots()
        let snapshot = try makeSnapshot()
        let paused = UUID(), resumed = UUID()
        _ = store.begin(paused, stages: [card], periodic: false)
        store.finish(paused)
        #expect(!store.pending(1, for: paused))
        let late = store.publish(snapshot, for: 1, request: paused)
        #expect(!late)
        #expect(store.thumbnailImage(for: 1, matching: Self.size) == nil)
        let targets = store.begin(resumed, stages: [card], periodic: false)
        #expect(targets == [window])
        let accepted = store.publish(snapshot, for: 1, request: resumed)
        #expect(accepted)
    }
}

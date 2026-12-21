import CoreGraphics
import Foundation
import StripCore
import Testing
@testable import AeroStrip

struct CardTests {
    let frame = CGRect(x: 0, y: 0, width: 800, height: 600)

    @Test func captureOnEntryAndTimerOnly() throws {
        let store = WindowSnapshotStore()
        let window = StripRenderWindow(id: 1, pid: 2, frameAX: frame)
        let card = StripRenderStage(key: "A", badgeText: "A", windows: [window])
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let snapshot = WindowSnapshot(image: try #require(context.makeImage()), windowSize: frame.size)
        let first = UUID(), timer = UUID(), next = UUID()
        #expect(store.begin(first, stages: [card], periodic: false) == [window])
        #expect(store.begin(UUID(), stages: [card], periodic: true).isEmpty)
        #expect(store.publish(snapshot, for: 1, request: first))
        #expect(store.begin(UUID(), stages: [card], periodic: false).isEmpty)
        #expect(store.begin(timer, stages: [card], periodic: true) == [window])
        #expect(store.begin(UUID(), stages: [], periodic: false).isEmpty)
        #expect(store.begin(next, stages: [card], periodic: false) == [window])
        #expect(!store.publish(snapshot, for: 1, request: timer))
        store.finish(next)
        #expect(store.thumbnailImage(for: 1, matching: frame.size) === snapshot.image)
        #expect(store.begin(UUID(), stages: [card], periodic: false) == [window])
    }

    @Test func intervalCanDisablePeriodicCapture() {
        #expect(AeroStripConfig.parse("[snapshots]\ninterval = 0").snapshotInterval == 0)
        #expect(AeroStripConfig.parse("[snapshots]\ninterval = 5").snapshotInterval == 5)
    }

    @Test func accordionUsesFocusedWindowAndIgnoresFloatingWindows() throws {
        var history = WorkspaceLayout()
        history.accordionPadding = 50
        let windows = (1...4).map { AeroWindow(id: UInt32($0), workspace: "A", layout: "v_accordion", pid: 1) }
            + [AeroWindow(id: 5, workspace: "A", layout: "floating", pid: 1)]
        let entries = windows.map { DesktopWindowEntry(id: $0.id, boundsAX: frame) }
        history.record(windows, entries: entries, current: "B", screens: [frame])
        let event = try JSONDecoder().decode(AeroEvent.self, from: Data(#"{"_event":"focus-changed","windowId":2,"workspace":"A"}"#.utf8))
        history.focused["A"] = event.windowId
        let cards = history.windows(windows, at: .zero)
        #expect(cards.last?.id == 2)
        #expect(cards.map(\.frameAX.minY) == [0, 100, 50, 0, 50])
    }

    @Test(arguments: ["v_accordion", "h_accordion", "v_tiles", "h_tiles"])
    func hiddenLayoutAndMeasuredFrames(layout: String) {
        var history = WorkspaceLayout()
        history.accordionPadding = 50
        let windows = [1, 2].map { AeroWindow(id: UInt32($0), workspace: "A", layout: layout, pid: 1) }
        let parked = windows.map { DesktopWindowEntry(id: $0.id, boundsAX: frame.offsetBy(dx: 790, dy: 590)) }
        history.record(windows, entries: parked, current: "B", screens: [frame])
        let cards = history.windows(windows, at: .zero)
        let vertical = layout.hasPrefix("v_")
        let step: CGFloat = layout.hasSuffix("accordion") ? 50 : (vertical ? frame.height : frame.width)
        #expect(cards.last?.frameAX.origin == CGPoint(x: vertical ? 0 : step, y: vertical ? step : 0))

        let moved = frame.offsetBy(dx: 30, dy: 60)
        let visible = [DesktopWindowEntry(id: 2, boundsAX: moved), DesktopWindowEntry(id: 1, boundsAX: frame)]
        history.focused["A"] = 1
        history.record(windows, entries: visible, current: "A", screens: [frame])
        history.record(windows, entries: parked, current: "B", screens: [frame])
        let saved = history.windows(windows, at: .zero)
        #expect(saved.map(\.id) == [2, 1])
        #expect(saved.map(\.frameAX) == [moved, frame])
    }
}

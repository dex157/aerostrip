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

    @Test func cardHeightCanGoDownTo32Points() {
        #expect(AeroStripConfig.parse("[strip]\nsize = 20").size == 32)
        #expect(AeroStripConfig.parse("[strip]\nsize = 32").size == 32)
        #expect(AeroStripConfig.parse("[strip]\nsize = 48").size == 48)
        #expect(AeroStripConfig.parse("[strip]\nsize = 76").size == 76)
    }

    @Test func intervalCanDisablePeriodicCapture() {
        #expect(AeroStripConfig.parse("[snapshots]\ninterval = 0").snapshotInterval == 0)
        #expect(AeroStripConfig.parse("[snapshots]\ninterval = 5").snapshotInterval == 5)
    }

    @Test func snapshotsCanBeDisabledIndependentlyOfTheTimer() {
        #expect(AeroStripConfig.parse(AeroStripConfig.defaultText).snapshotsEnabled)
        #expect(AeroStripConfig.parse("[snapshots]\ninterval = 0").snapshotsEnabled)
        let config = AeroStripConfig.parse("[snapshots]\nenabled = false\ninterval = 5")
        #expect(!config.snapshotsEnabled)
        #expect(config.metrics.minimumWindowSide > 0)
        #expect(AeroStripConfig().metrics.minimumWindowSide == 0)
        #expect(config.snapshotInterval == 5)
        #expect(config.animations)
    }

    @Test func stoppingCaptureDiscardsCachedAndPendingSnapshots() throws {
        let store = WindowSnapshotStore()
        let capture = MacOSWindowCapture(store: store)
        let window = StripRenderWindow(id: 1, pid: 2, frameAX: frame)
        let card = StripRenderStage(key: "A", badgeText: "A", windows: [window])
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let snapshot = WindowSnapshot(image: try #require(context.makeImage()), windowSize: frame.size)
        let first = UUID(), pending = UUID(), resumed = UUID()
        #expect(store.begin(first, stages: [card], periodic: false) == [window])
        #expect(store.publish(snapshot, for: 1, request: first))
        #expect(store.begin(pending, stages: [card], periodic: true) == [window])
        capture.stop()
        #expect(store.thumbnailImage(for: 1, matching: frame.size) == nil)
        #expect(!store.pending(1, for: pending))
        #expect(store.begin(resumed, stages: [card], periodic: false) == [window])
        #expect(!store.publish(snapshot, for: 1, request: pending))
        #expect(store.publish(snapshot, for: 1, request: resumed))
    }

    @Test(arguments: [true, false])
    func separatesMarkFromLightAndColoredBackgrounds(white: Bool) throws {
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let visible = CGRect(x: 0, y: 0, width: 1, height: 1)
        context.setFillColor(CGColor(red: white ? 0.96 : 0, green: white ? 0.96 : 0.5, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        #expect(WindowIconArtwork.extract(from: context, visible: visible) == nil)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 24, width: 24, height: 16))
        let artwork = try #require(WindowIconArtwork.extract(from: context, visible: visible))
        #expect(artwork.isNearWhite == white)
        #expect(artwork.mark.width == 26 && artwork.mark.height == 18)
    }

    @Test func narrowIconTilesBorrowSpaceWithoutBreakingRowsOrAccordions() {
        let stacked: [ClosedRange<CGFloat>] = [0...7, 9...120, 11...120, 0...120]
        #expect(fitWindowEdges(stacked, minimum: 40) == [0...40, 42...120, 44...120, 0...120])
        #expect(fitWindowEdges([0...111, 113...120], minimum: 40) == [0...78, 80...120])
        #expect(fitWindowEdges([0...10, 10...25, 25...90], minimum: 40) == [0...30, 30...60, 60...90])
        #expect(fitWindowEdges([0...49, 51...120], minimum: 40) == [0...49, 51...120])
        #expect(fitWindowEdges(stacked, minimum: 0) == stacked)
    }

    @Test func onlyOverlappingWindowsShareCenteredIcons() {
        let top = frame.offsetBy(dx: 0, dy: -610)
        let right = frame.offsetBy(dx: 800, dy: 0)
        #expect(windowIconGroups([frame, right, top]) == [[0], [1], [2]])
        #expect(windowIconGroups([top, frame, frame.offsetBy(dx: 0, dy: 30), frame.offsetBy(dx: 0, dy: 60)]) == [[0], [1, 2, 3]])
        #expect(windowIconGroups([frame, frame.offsetBy(dx: 30, dy: 0), right, right]) == [[0, 1], [2, 3]])
        #expect(windowIconGroups(Array(repeating: frame, count: 5)) == [[0, 1, 2, 3, 4]])
    }

    @Test func windowIconsAreOptIn() {
        #expect(!AeroStripConfig.parse("").iconsFollowWindows)
        #expect(!AeroStripConfig.parse(AeroStripConfig.defaultText).iconsFollowWindows)
        #expect(AeroStripConfig.parse("[strip]\nicons-follow-windows = true").iconsFollowWindows)
    }

    @Test func iconStepsFollowTilesRegardlessOfDrawOrder() {
        let left = frame.offsetBy(dx: -800, dy: 0)
        let top = CGRect(x: 0, y: 0, width: 800, height: 200)
        let bottom = CGRect(x: 0, y: 210, width: 800, height: 390)
        #expect(windowIconPositions([left]) == [.zero])
        #expect(windowIconPositions([frame, left]) == [CGPoint(x: 1, y: 0), .zero])
        #expect(windowIconPositions([bottom, left, top]) == [
            CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 1)
        ])
        #expect(windowIconPositions([bottom, top, top.offsetBy(dx: -800, dy: 0), bottom.offsetBy(dx: -800, dy: 0)]) == [
            CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1), .zero
        ])
    }

    @Test func separateTileAboveVerticalAccordion() {
        let positions = windowIconPositions([frame.offsetBy(dx: 0, dy: 60), frame.offsetBy(dx: 0, dy: -610),
                                             frame, frame.offsetBy(dx: 0, dy: 30)])
        #expect(positions.allSatisfy { $0.x == 0 })
        let y = positions.map(\.y)
        #expect(y[0] == 0 && y[0] < y[3] && y[3] < y[2] && y[2] < y[1])
        #expect(y[1] - y[2] > y[2] - y[3])
        #expect(windowIconPositions([frame, frame]) == [.zero, CGPoint(x: 1, y: 0)])
        let horizontal = windowIconPositions([frame.offsetBy(dx: 30, dy: 0), frame])
        #expect(horizontal[0].x > 0 && horizontal[0].x < 1 && horizontal[0].y == 0 && horizontal[1] == .zero)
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

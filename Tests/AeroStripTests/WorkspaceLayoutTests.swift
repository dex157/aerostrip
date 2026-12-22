import CoreGraphics
import Foundation
import StripCore
import Testing
@testable import AeroStrip

struct WorkspaceLayoutTests {
    private let frame = CGRect(x: 0, y: 0, width: 800, height: 600)

    @Test func accordionUsesFocusedWindowAndIgnoresFloatingWindows() {
        var history = WorkspaceLayout()
        history.accordionPadding = 50
        let windows = (1...4).map { AeroWindow(id: UInt32($0), workspace: "A", layout: .accordion(.vertical), pid: 1) }
            + [AeroWindow(id: 5, workspace: "A", layout: .other("floating"), pid: 1)]
        let entries = windows.map { DesktopWindowEntry(id: $0.id, boundsAX: frame) }
        history.record(windows, entries: entries, current: "B", screens: [frame])
        history.focused["A"] = 2
        let cards = history.windows(windows, in: .zero)
        #expect(cards.last?.id == 2)
        #expect(cards.map(\.frameAX.minY) == [0, 100, 50, 0, 50])
    }

    @Test(arguments: [AeroLayout.accordion(.vertical), .accordion(.horizontal), .tiles(.vertical), .tiles(.horizontal)])
    func hiddenLayoutAndMeasuredFrames(layout: AeroLayout) {
        var history = WorkspaceLayout()
        history.accordionPadding = 50
        let windows = [1, 2].map { AeroWindow(id: UInt32($0), workspace: "A", layout: layout, pid: 1) }
        let parked = windows.map { DesktopWindowEntry(id: $0.id, boundsAX: frame.offsetBy(dx: 790, dy: 590)) }
        history.record(windows, entries: parked, current: "B", screens: [frame])
        let cards = history.windows(windows, in: .zero)
        let vertical = layout.axis == .vertical
        let step: CGFloat = layout.isAccordion ? 50 : (vertical ? frame.height : frame.width)
        #expect(cards.last?.frameAX.origin == CGPoint(x: vertical ? 0 : step, y: vertical ? step : 0))

        let moved = frame.offsetBy(dx: 30, dy: 60)
        let visible = [DesktopWindowEntry(id: 2, boundsAX: moved), DesktopWindowEntry(id: 1, boundsAX: frame)]
        history.focused["A"] = 1
        history.record(windows, entries: visible, current: "A", screens: [frame])
        history.record(windows, entries: parked, current: "B", screens: [frame])
        let saved = history.windows(windows, in: .zero)
        #expect(saved.map(\.id) == [2, 1])
        #expect(saved.map(\.frameAX) == [moved, frame])
    }

    @Test func unseenTilesFormColumnsFromTheirSizes() {
        let sizes: [(AeroLayout, CGSize)] = [
            (.tiles(.vertical), CGSize(width: 845, height: 460)), (.tiles(.horizontal), CGSize(width: 709, height: 1057)),
            (.tiles(.vertical), CGSize(width: 845, height: 589)),
        ]
        #expect(packedOrigins(sizes, root: .tiles(.horizontal), available: CGSize(width: 1600, height: 1103)) == [
            .zero, CGPoint(x: 845, y: 0), CGPoint(x: 0, y: 460)
        ])
        let rows: [(AeroLayout, CGSize)] = [
            (.tiles(.vertical), CGSize(width: 1600, height: 500)), (.tiles(.horizontal), CGSize(width: 800, height: 500)),
            (.tiles(.horizontal), CGSize(width: 800, height: 500)),
        ]
        #expect(packedOrigins(rows, root: .tiles(.vertical), available: CGSize(width: 1600, height: 1103)) == [
            .zero, CGPoint(x: 0, y: 500), CGPoint(x: 800, y: 500)
        ])
        // Two full columns of the same width.
        let columns = Array(repeating: (AeroLayout.tiles(.vertical), CGSize(width: 800, height: 500)), count: 4)
        #expect(packedOrigins(columns, root: .tiles(.horizontal), available: CGSize(width: 1600, height: 1103)) == [
            .zero, CGPoint(x: 0, y: 500), CGPoint(x: 800, y: 0), CGPoint(x: 800, y: 500)
        ])
    }

    @Test func positionsSurviveARestartUnlessTheWindowWasResized() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tiles = AeroLayout.tiles(.horizontal)
        let windows = [1, 2].map { AeroWindow(id: UInt32($0), workspace: "A", layout: tiles, pid: 1, rootLayout: tiles) }
        let left = CGRect(x: 0, y: 0, width: 500, height: 600), right = CGRect(x: 500, y: 0, width: 300, height: 600)
        // The first window in the list is on the right: the order cannot be guessed.
        var before = WorkspaceLayout()
        before.focused["A"] = 1
        before.record(windows, entries: [DesktopWindowEntry(id: 1, boundsAX: right), DesktopWindowEntry(id: 2, boundsAX: left)],
                      current: "A", screens: [frame])
        let cache = WorkspaceLayoutCache(directory: directory)
        cache.save(before.saved)

        let saved = cache.load()
        #expect(saved == before.saved)
        func framesAfterRestart(firstWidth: CGFloat) -> [WindowID: CGRect] {
            var after = WorkspaceLayout(restoring: saved)
            after.record(windows, entries: [
                DesktopWindowEntry(id: 1, boundsAX: CGRect(x: 799, y: 599, width: firstWidth, height: 600)),
                DesktopWindowEntry(id: 2, boundsAX: CGRect(x: 799, y: 599, width: 500, height: 600)),
            ], current: "B", screens: [frame])
            return Dictionary(uniqueKeysWithValues: after.windows(windows, in: frame).map { ($0.id, $0.frameAX) })
        }
        #expect(framesAfterRestart(firstWidth: 300) == [1: right, 2: left])
        #expect(framesAfterRestart(firstWidth: 200)[1]?.width == 200)
    }
}

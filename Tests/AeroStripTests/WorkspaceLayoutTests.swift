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

    /// AeroSpace lays out a hidden workspace only when it is shown.
    @Test func aWindowMovedToAHiddenWorkspaceGetsAShareOfIt() throws {
        let screen = CGRect(x: 0, y: 0, width: 1700, height: 1100), whole = CGRect(x: 8, y: 46, width: 1592, height: 1000)
        let tiles = AeroLayout.tiles(.horizontal)
        let windows = [1, 2].map { AeroWindow(id: UInt32($0), workspace: "A", layout: tiles, pid: 1, rootLayout: tiles) }
        var history = WorkspaceLayout()
        history.record([windows[0]], entries: [DesktopWindowEntry(id: 1, boundsAX: whole)], current: "A", screens: [screen])
        let parked = windows.map { DesktopWindowEntry(id: $0.id, boundsAX: whole.offsetBy(dx: 1690, dy: 1050)) }
        history.record(windows, entries: parked, current: "B", screens: [screen])
        let cards = Dictionary(uniqueKeysWithValues: history.windows(windows, in: screen).map { ($0.id, $0) })
        #expect(cards[1]?.frameAX == CGRect(x: 8, y: 46, width: 796, height: 1000))
        #expect(cards[2]?.frameAX == CGRect(x: 804, y: 46, width: 796, height: 1000))
        // The snapshots are taken at the size the windows still have.
        #expect(cards.values.allSatisfy { $0.windowSize == whole.size })
    }

    @Test(arguments: [AeroLayout.Axis.vertical, .horizontal])
    func aWindowMovedToAHiddenAccordionGoesToItsEnd(axis: AeroLayout.Axis) throws {
        let screen = CGRect(x: 0, y: 0, width: 1700, height: 1100), whole = CGRect(x: 8, y: 46, width: 1592, height: 1000)
        let accordion = AeroLayout.accordion(axis)
        let windows = [1, 2].map { AeroWindow(id: UInt32($0), workspace: "A", layout: accordion, pid: 1, rootLayout: accordion) }
        var history = WorkspaceLayout()
        history.record([windows[0]], entries: [DesktopWindowEntry(id: 1, boundsAX: whole)], current: "A", screens: [screen])
        let added = CGRect(x: 1699, y: 1099, width: 700, height: 1000)
        history.focused["A"] = 2
        history.record(windows, entries: [DesktopWindowEntry(id: 1, boundsAX: whole.offsetBy(dx: 1691, dy: 1050)),
                                          DesktopWindowEntry(id: 2, boundsAX: added)], current: "B", screens: [screen])
        let cards = history.windows(windows, in: screen)
        // An edge of the first window stays in sight.
        #expect(cards.map(\.id) == [1, 2])
        #expect(cards.map(\.frameAX) == (axis == .vertical
            ? [CGRect(x: 8, y: 46, width: 1592, height: 970), CGRect(x: 8, y: 76, width: 1592, height: 970)]
            : [CGRect(x: 8, y: 46, width: 1562, height: 1000), CGRect(x: 38, y: 46, width: 1562, height: 1000)]))
        #expect(cards.last?.windowSize == added.size)
    }

    /// How much space there is, is known from another workspace.
    @Test func theFirstWindowsOfAWorkspaceShareAllOfIt() {
        let screen = CGRect(x: 0, y: 0, width: 1700, height: 1100), whole = CGRect(x: 8, y: 46, width: 1592, height: 1000)
        func frames(_ layout: AeroLayout, widths: [CGFloat]) -> [CGRect] {
            let added = widths.indices.map { AeroWindow(id: UInt32($0 + 2), workspace: "B", layout: layout, pid: 1, rootLayout: layout) }
            let other = AeroWindow(id: 1, workspace: "A", layout: .tiles(.horizontal), pid: 1)
            var history = WorkspaceLayout()
            let entries = zip(added, widths).map {
                DesktopWindowEntry(id: $0.id, boundsAX: CGRect(x: 1699, y: 1099, width: $1, height: 1000))
            }
            history.record([other] + added, entries: [DesktopWindowEntry(id: 1, boundsAX: whole)] + entries, current: "A", screens: [screen])
            return history.windows(added, in: screen).map(\.frameAX).sorted { $0.minX < $1.minX }
        }
        #expect(frames(.tiles(.horizontal), widths: [792]) == [whole])
        #expect(frames(.accordion(.vertical), widths: [792]) == [whole])
        #expect(frames(.tiles(.horizontal), widths: [1592, 792]).map(\.width) == [796, 796])
    }

    @Test func onlyParkedWindowsOfAWorkspaceWithANewWindowAreResized() {
        let screen = CGRect(x: 0, y: 0, width: 1700, height: 1100), whole = CGRect(x: 8, y: 46, width: 1592, height: 1000)
        let tiles = AeroLayout.tiles(.horizontal), corner = whole.offsetBy(dx: 1691, dy: 1050)
        let windows = [1, 2].map { AeroWindow(id: UInt32($0), workspace: "A", layout: tiles, pid: 7, rootLayout: tiles) }
        var history = WorkspaceLayout()
        func resizes(_ windows: [AeroWindow], at frame: CGRect) -> [WindowResize] {
            history.record(windows, entries: windows.map { DesktopWindowEntry(id: $0.id, boundsAX: frame) }, current: "B", screens: [screen])
            return history.resizes(windows, card: history.windows(windows, in: screen))
        }
        history.record([windows[0]], entries: [DesktopWindowEntry(id: 1, boundsAX: whole)], current: "A", screens: [screen])
        #expect(resizes([windows[0]], at: corner).isEmpty)
        let half = CGSize(width: 796, height: 1000)
        #expect(resizes(windows, at: corner).sorted { $0.id < $1.id }
            == [1, 2].map { WindowResize(id: $0, pid: 7, parkedAX: corner, size: half) })
        // They have taken the size.
        #expect(resizes(windows, at: CGRect(origin: corner.origin, size: half)).isEmpty)
        // The workspace is on another display.
        #expect(resizes(windows, at: whole).isEmpty)
    }

    @Test func aWindowIsFoundByItsFrameOnlyWhenItIsTheOnlyOne() {
        let other = frame.offsetBy(dx: 0, dy: 20)
        #expect(indexOfWindow(at: frame, in: [nil, other, frame]) == 2)
        #expect(indexOfWindow(at: frame, in: [frame, other, frame]) == nil)
        #expect(indexOfWindow(at: frame, in: [other]) == nil)
    }

    @Test func tilesShrinkTogetherToMakeRoom() {
        // An accordion in the left half, and one window in the right half.
        let left = [CGRect(x: 0, y: 0, width: 446, height: 570), CGRect(x: 0, y: 30, width: 446, height: 570)]
        let frames = retiled(left + [CGRect(x: 454, y: 0, width: 446, height: 600)], adding: 1, along: .horizontal)
        #expect(frames.map(\.minX) == [0, 0, 304, 604])
        #expect(frames.map(\.width) == [296, 296, 292, 296])
        #expect(frames.map(\.height) == [570, 570, 600, 600])
        // All rows get lower by the same amount.
        let rows = [CGRect(x: 0, y: 0, width: 500, height: 600), CGRect(x: 0, y: 600, width: 500, height: 300)]
        #expect(retiled(rows, adding: 1, along: .vertical).map(\.height) == [450, 150, 300])
    }

    @Test func tilesGrowTogetherWhenOneLeaves() {
        let tiles = [CGRect(x: 0, y: 0, width: 396, height: 600), CGRect(x: 604, y: 0, width: 196, height: 600)]
        let frames = retiled(tiles, removing: CGRect(x: 404, y: 0, width: 192, height: 600), along: .horizontal)
        #expect(frames == [CGRect(x: 0, y: 0, width: 496, height: 600), CGRect(x: 504, y: 0, width: 296, height: 600)])
        #expect(retiled([], removing: tiles[0], along: .horizontal).isEmpty)
    }

    /// Window 1 is on the left, windows 2 and 3 share the right half.
    @Test(arguments: [AeroLayout.tiles(.vertical), .accordion(.vertical)])
    func windowsTakeThePlaceOfOneThatLeftAHiddenWorkspace(nested: AeroLayout) {
        let screen = CGRect(x: 0, y: 0, width: 1700, height: 1100), corner = CGPoint(x: 1699, y: 1099), root = AeroLayout.tiles(.horizontal)
        func window(_ id: WindowID, _ layout: AeroLayout, root: AeroLayout = root, in workspace: String = "A") -> AeroWindow {
            AeroWindow(id: id, workspace: workspace, layout: layout, pid: 1, rootLayout: root)
        }
        let left = CGRect(x: 8, y: 8, width: 792, height: 1000), right = left.offsetBy(dx: 800, dy: 0)
        let halves = nested.isAccordion
            ? [CGRect(x: 808, y: 8, width: 792, height: 970), CGRect(x: 808, y: 38, width: 792, height: 970)]
            : [CGRect(x: 808, y: 8, width: 792, height: 496), CGRect(x: 808, y: 512, width: 792, height: 496)]
        let frames: [WindowID: CGRect] = [1: left, 2: halves[0], 3: halves[1]]
        func after(_ windows: [AeroWindow]) -> (frames: [WindowID: CGRect], resized: Set<WindowID>) {
            let before = [window(1, root), window(2, nested), window(3, nested)]
            var history = WorkspaceLayout()
            history.record(before, entries: before.map { DesktopWindowEntry(id: $0.id, boundsAX: frames[$0.id]!) }, current: "A", screens: [screen])
            history.record(windows, entries: windows.map {
                DesktopWindowEntry(id: $0.id, boundsAX: CGRect(origin: corner, size: frames[$0.id]!.size))
            }, current: "B", screens: [screen])
            let group = windows.filter { $0.workspace == "A" }, cards = history.windows(group, in: screen)
            return (Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0.frameAX) }), Set(history.resizes(group, card: cards).map(\.id)))
        }
        // The nested container goes with its second window: the last one becomes a tile of the workspace.
        let one = after([window(1, root), window(2, root), window(3, root, in: "B")])
        #expect(one.frames == [1: left, 2: right] && one.resized == [2])
        // It is the only one left, so it becomes the root.
        let two = after([window(1, root, in: "B"), window(2, nested, root: nested), window(3, nested, root: nested)])
        #expect(two.frames == [2: halves[0], 3: halves[1]].mapValues { CGRect(x: 8, y: $0.minY, width: 1592, height: $0.height) })
        #expect(two.resized == [2, 3])
        let last = after([window(3, root)])
        #expect(last.frames == [3: left.union(right)] && last.resized == [3])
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

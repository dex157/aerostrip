import CoreGraphics
import Foundation
import StripCore
import Testing
@testable import AeroStrip

struct StripStateTests {
    private static let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
    private let now = Date(timeIntervalSince1970: 0)

    /// One window per workspace, with workspace A focused and no read running.
    private func makeState(_ workspaces: [String] = ["A", "B", "C"]) -> StripState {
        var state = StripState()
        state.start(at: "A")
        state.configure(bindings: ["main": ["alt-b": "workspace B", "alt-tab": "workspace-back-and-forth",
                                           "alt-m": "move-node-to-workspace B"]], config: "")
        _ = observe(workspaces, in: &state)
        return state
    }

    private func observe(_ workspaces: [String], layout: AeroLayout = .tiles(.horizontal),
                         in state: inout StripState) -> [StripState.Effect] {
        let windows = workspaces.enumerated().map { AeroWindow(id: UInt32($0), workspace: $1, layout: layout, pid: 1) }
        return state.observe(windows, entries: windows.map { DesktopWindowEntry(id: $0.id, boundsAX: Self.screen) },
                             display: Self.screen, screens: [Self.screen])
    }

    /// AeroSpace did not answer.
    private func failRead(in state: inout StripState) -> [StripState.Effect] {
        state.observe(nil, entries: [], display: Self.screen, screens: [Self.screen])
    }

    private func cards(_ state: StripState, capacity: Int = 10) -> [String] {
        state.stages(in: Self.screen, capacity: capacity).map(\.key)
    }

    private func press(_ binding: String) -> AeroEvent { .bindingTriggered(mode: "main", binding: binding) }

    @Test func cardsAreTheUnfocusedWorkspacesWithWindowsMostRecentFirst() throws {
        var state = makeState()
        #expect(cards(state) == ["B", "C"])
        let effects = state.handle(.focusedWorkspaceChanged(from: "A", to: "C"), now: now)
        #expect(effects == [.render(dropIn: "A"), .readWindows, .refresh(after: 0.3)])
        #expect(cards(state) == ["A", "B"])
        #expect(cards(state, capacity: 1) == ["A"])
        // A new workspace goes to the end.
        _ = observe(["A", "0", "B", "C"], in: &state)
        #expect(cards(state) == ["A", "B", "0"])
    }

    /// AeroSpace restarted, and the user switched before AeroStrip was subscribed again.
    @Test func aNewSubscriptionReportsASwitchThatWasMissed() {
        var state = makeState()
        let missed = state.handle(.focusedWorkspaceChanged(from: "C", to: "C"), now: now)
        #expect(missed == [.render(dropIn: "A"), .readWindows, .refresh(after: 0.3)])
        #expect(state.current == "C" && cards(state) == ["A", "B"])
        let same = state.handle(.focusedWorkspaceChanged(from: "C", to: "C"), now: now)
        #expect(!same.contains { if case .render = $0 { true } else { false } })
        #expect(cards(state) == ["A", "B"])
    }

    @Test func leavingAnEmptyWorkspaceDropsNoCard() throws {
        var state = makeState(["B", "C"])
        let effects = state.handle(.focusedWorkspaceChanged(from: "A", to: "B"), now: now)
        #expect(effects.first == .render())
        #expect(cards(state) == ["C"])
    }

    @Test func keyPressShowsTheSwitchBeforeTheReport() throws {
        var state = makeState()
        let pressed = state.handle(press("alt-b"), now: now)
        #expect(pressed == [.render(dropIn: "A"), .checkPrediction(try #require(state.prediction), after: 1.05)])
        #expect(cards(state) == ["A", "C"])
        // The report changes nothing: the switch is already on screen.
        let reported = state.handle(.focusedWorkspaceChanged(from: "A", to: "B"), now: now)
        #expect(reported == [.readWindows, .refresh(after: 0.3)])
        #expect(state.prediction == nil)
        let back = state.handle(press("alt-tab"), now: now)
        #expect(back.first == .render(dropIn: "B"))
        #expect(state.current == "A")
        // Bindings that do more than switch wait for AeroSpace.
        let moved = state.handle(press("alt-m"), now: now)
        #expect(moved.isEmpty)
    }

    @Test func wrongPredictionFallsBackToWhatAeroSpaceReports() throws {
        var state = makeState()
        _ = state.handle(press("alt-b"), now: now)
        let first = try #require(state.prediction)
        _ = state.handle(press("alt-tab"), now: now.addingTimeInterval(0.5))
        // A newer key press is not undone by the check of the older one.
        let outdated = state.expire(first, focused: "C")
        #expect(outdated.isEmpty)
        #expect(state.current == "A")
        let expired = state.expire(try #require(state.prediction), focused: "C")
        #expect(expired == [.render()])
        #expect(state.current == "C")
        #expect(cards(state) == ["B", "A"])
    }

    @Test func fullScreenFollowsTheWindowList() {
        var state = makeState()
        let entering = observe(["A"], layout: .nativeFullScreen, in: &state)
        #expect(entering == [.hideStrip, .render()] && state.fullScreen)
        let staying = observe(["A"], layout: .nativeFullScreen, in: &state)
        #expect(staying == [.render()])
        let leaving = observe(["A"], in: &state)
        #expect(leaving == [.showStrip, .render()] && !state.fullScreen)
    }

    @Test func onlyWindowsKnownToAeroSpaceCanBeMoved() {
        let state = makeState()
        #expect(state.manages(2) && !state.manages(3))
    }

    @Test func aCarriedWindowGoesWhereItIsLetGo() throws {
        // Windows 0, 1 and 2 are in A, B and C, and A is focused.
        let state = makeState()
        let panel = StripPanelGeometry(visibleAX: Self.screen, coordinates: ScreenCoordinateSpace(primaryHeight: 600), edge: .left,
                                       metrics: StripMetrics())
        let quad = try #require(StripLayout.empty.newCard(at: CGPoint(x: 50, y: 0), in: panel))
        #expect(state.destination(of: 1, at: .card("C"), fromCard: true) == "C")
        #expect(state.destination(of: 1, at: .newCard("D", quad), fromCard: true) == "D")
        #expect(state.destination(of: 1, at: .desktop, fromCard: true) == "A")
        // Back on its own card, between the cards, or unknown to AeroSpace.
        #expect(state.destination(of: 1, at: .card("B"), fromCard: true) == nil)
        #expect(state.destination(of: 1, at: nil, fromCard: true) == nil)
        #expect(state.destination(of: 9, at: .card("B"), fromCard: true) == nil)
        // A window that is carried by itself stays on the desktop.
        #expect(state.destination(of: 0, at: .card("B"), fromCard: false) == "B")
        #expect(state.destination(of: 0, at: .desktop, fromCard: false) == nil)
    }

    @Test func aNewCardIsForAnEmptyWorkspaceThatAKeyLeadsTo() {
        var state = makeState(["A", "C"])
        #expect(state.workspaceBesideCards(for: 0) == "B")
        // Every workspace with a key has windows.
        _ = observe(["A", "B", "1", "3"], in: &state)
        #expect(state.workspaceBesideCards(for: 0) == "2")
        state.configure(bindings: ["main": ["a": "workspace 10", "b": "workspace 9", "c": "move-node-to-workspace 4", "d": "workspace 3"]],
                        config: "")
        #expect(state.workspaceBesideCards(for: 0) == "9")
    }

    @Test func besideTheCardsAWindowGoesWhereAeroSpaceOpensIt() {
        var state = StripState()
        state.start(at: "A")
        state.configure(config: """
            [[on-window-detected]]
            if.app-id = 'mail'
            run = 'move-node-to-workspace V'
            """)
        let windows = [("A", "mail"), ("V", "mail"), ("A", "editor")].enumerated().map { id, window in
            AeroWindow(id: UInt32(id), workspace: window.0, layout: .tiles(.horizontal), pid: 1, appID: window.1)
        }
        _ = state.observe(windows, entries: [], display: Self.screen, screens: [Self.screen])
        #expect(state.workspaceBesideCards(for: 0) == "V")
        // It is there already, or there is no rule.
        #expect(state.workspaceBesideCards(for: 1) == "1")
        #expect(state.workspaceBesideCards(for: 2) == "1")
    }

    @Test func aWindowMovedToAHiddenWorkspaceIsInFront() {
        var state = StripState()
        state.start(at: "A")
        func read(_ workspaces: [WindowID: String]) -> [WindowID]? {
            let windows = workspaces.sorted { $0.key < $1.key }.map {
                AeroWindow(id: $0.key, workspace: $0.value, layout: .accordion(.vertical), pid: 1, rootLayout: .accordion(.vertical))
            }
            _ = state.observe(windows, entries: windows.map { DesktopWindowEntry(id: $0.id, boundsAX: Self.screen) },
                              display: Self.screen, screens: [Self.screen])
            return state.stages(in: Self.screen, capacity: 10).first { $0.key == "B" }?.windows.map(\.id)
        }
        _ = state.handle(.focusChanged(workspace: "B", window: 2), now: now)
        #expect(read([1: "A", 2: "B", 3: "B"])?.last == 2)
        #expect(read([1: "B", 2: "B", 3: "B"])?.last == 1)
        // It stays there until something else is focused.
        #expect(read([1: "B", 2: "B", 3: "B"])?.last == 1)
    }

    @Test func aHiddenWindowIsAskedForASizeOnce() {
        let corner = Self.screen.offsetBy(dx: 799, dy: 599), tiles = AeroLayout.tiles(.horizontal)
        let windows = [("A", 0), ("B", 1), ("B", 2)].map { AeroWindow(id: $1, workspace: $0, layout: tiles, pid: 1, rootLayout: tiles) }
        var state = StripState()
        func read(_ windows: [AeroWindow], current: String) {
            state.start(at: current)
            _ = state.observe(windows, entries: windows.map {
                DesktopWindowEntry(id: $0.id, boundsAX: $0.workspace == current ? Self.screen : corner)
            }, display: Self.screen, screens: [Self.screen])
        }
        func resized() -> [WindowID] {
            state.resizeWindows(on: state.stages(in: Self.screen, capacity: 10)).flatMap { effect in
                if case let .resize(windows) = effect { windows.map(\.id).sorted() } else { [WindowID]() }
            }
        }
        read(Array(windows.prefix(2)), current: "B")
        read(Array(windows.prefix(2)), current: "A")
        #expect(resized().isEmpty)
        read(windows, current: "A")
        #expect(resized() == [1, 2])
        // The apps refuse.
        read(windows, current: "A")
        #expect(resized().isEmpty)
    }

    // MARK: Refreshing

    @Test func requestsDuringAReadCollapseIntoOneMore() {
        var state = makeState()
        let first = state.refresh()
        #expect(first == [.readWindows])
        let meanwhile = state.refresh() + state.handle(.windowDetected, now: now)
        #expect(meanwhile.isEmpty)
        let read = observe(["A", "B"], in: &state)
        #expect(read == [.render(), .readWindows])
        let last = observe(["A", "B"], in: &state)
        #expect(last == [.render()])
        let next = state.refresh()
        #expect(next == [.readWindows])
    }

    @Test func aFailedReadKeepsTheCardsAndTheRequestsMadeMeanwhile() {
        var state = makeState()
        _ = state.refresh()
        let failed = failRead(in: &state)
        #expect(failed.isEmpty)
        #expect(cards(state) == ["B", "C"])
        _ = state.refresh() + state.refresh()
        let failedAgain = failRead(in: &state)
        #expect(failedAgain == [.readWindows])
    }

    @Test func aTickMakesACaptureDueUntilAReadSucceeds() {
        var state = makeState()
        let ticked = state.tick()
        #expect(ticked == [.readWindows, .loadBindings])
        // The bindings do not wait for a slow read.
        let tickedAgain = state.tick()
        #expect(tickedAgain == [.loadBindings])
        let failed = failRead(in: &state)
        #expect(failed == [.readWindows])
        let read = observe(["A", "B"], in: &state)
        #expect(read == [.render(periodicCapture: true)])
        let next = observe(["A", "B"], in: &state)
        #expect(next == [.render()])
    }

    @Test func aSpaceChangeReadsTheWindowsTwice() {
        var state = makeState()
        let changed = state.spaceChanged()
        #expect(changed == [.readWindows, .refresh(after: 0.5)])
    }

    @Test func aWakePlacesTheStripWithoutWaitingForARead() {
        var state = makeState()
        let woken = state.screensChanged()
        #expect(woken == [.render(), .readWindows, .placeStrip(after: 1)])
        // The second look comes while `aerospace` still does not answer.
        let later = state.placeStrip()
        #expect(later == [.render()])
        let failed = failRead(in: &state)
        #expect(failed == [.readWindows])
    }
}

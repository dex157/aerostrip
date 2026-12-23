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
                                           "alt-m": "move-node-to-workspace B"]], accordionPadding: 30)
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

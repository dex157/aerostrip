import CoreGraphics
import Foundation
import StripCore

/// What AeroStrip knows about the workspaces, and whether that is being read again. It changes only through the
/// transitions below. They never read the system: they take what was read, and return what to do next.
struct StripState {
    enum Effect: Equatable {
        /// The strip's display left a macOS full-screen Space.
        case showStrip
        /// It entered one: remove the strip and pause capture.
        case hideStrip
        /// Redraw from the state as it is. `dropIn` is the workspace whose card drops into the strip.
        /// `periodicCapture` also renews the snapshots, if the settings ask for that.
        case render(dropIn: String? = nil, periodicCapture: Bool = false)
        /// Read the windows from AeroSpace and WindowServer now, and pass the result to `observe`.
        case readWindows
        /// Read AeroSpace's bindings and pass them to `configure`.
        case loadBindings
        /// Call `refresh` after a delay.
        case refresh(after: TimeInterval)
        /// Call `placeStrip` after a delay.
        case placeStrip(after: TimeInterval)
        /// Ask AeroSpace where it is if this predicted switch has not been reported by then.
        case checkPrediction(Prediction, after: TimeInterval)
    }

    /// A switch started from a key press, before AeroSpace reports it.
    struct Prediction: Equatable {
        let from: String
        let to: String
        let deadline: Date
    }

    private enum Reading { case idle, running, runningAgain }

    /// Bindings by mode, to tell from a key press where AeroSpace is about to switch.
    private(set) var bindings: [String: [String: String]] = [:]
    private(set) var layout: WorkspaceLayout
    private(set) var current: String?
    /// The strip's display shows a macOS full-screen Space: the strip is hidden and capture is paused.
    private(set) var fullScreen = false
    private(set) var prediction: Prediction?
    /// Workspaces in strip order, the one left last first.
    private var recent: [String] = []
    /// The last window list, used at once when switching workspaces.
    private var windows: [AeroWindow] = []
    private var reading = Reading.idle
    /// The timer has ticked since the last successful read.
    private var periodicCaptureDue = false

    init(layout: WorkspaceLayout = WorkspaceLayout()) { self.layout = layout }

    // MARK: Cards

    /// The cards to show, most recent first.
    func stages(in screen: CGRect, capacity: Int) -> [StripRenderStage] {
        let byWorkspace = Dictionary(grouping: windows, by: \.workspace)
        let stages = recent.lazy.filter { $0 != current }.compactMap { key -> StripRenderStage? in
            let windows = layout.windows(byWorkspace[key] ?? [], in: screen)
            return windows.isEmpty ? nil : StripRenderStage(key: key, windows: windows)
        }
        return Array(stages.prefix(capacity))
    }

    // MARK: Transitions

    mutating func start(at workspace: String?) { current = workspace }

    /// Takes what AeroSpace's config says. Without bindings, which it cannot always report, the known ones stay.
    mutating func configure(bindings: [String: [String: String]] = [:], accordionPadding: CGFloat) {
        if !bindings.isEmpty { self.bindings = bindings }
        layout.accordionPadding = accordionPadding
    }

    /// Something changed: the windows have to be read anew. One read at a time: requests made during a read collapse
    /// into one more after it.
    mutating func refresh() -> [Effect] {
        guard reading == .idle else { reading = .runningAgain; return [] }
        reading = .running
        return [.readWindows]
    }

    /// Takes the result of a read. `windows` is nil when AeroSpace did not answer: what is known stays, and a periodic
    /// capture waits for the next read. `display` is the strip's display, `screens` are all of them.
    mutating func observe(_ windows: [AeroWindow]?, entries: [DesktopWindowEntry], display: CGRect?, screens: [CGRect]) -> [Effect] {
        let again = reading == .runningAgain
        reading = .idle
        var effects: [Effect] = []
        if let windows {
            effects = update(windows, entries: entries, display: display, screens: screens)
            effects.append(.render(periodicCapture: periodicCaptureDue))
            periodicCaptureDue = false
        }
        return again ? effects + refresh() : effects
    }

    private mutating func update(_ windows: [AeroWindow], entries: [DesktopWindowEntry], display: CGRect?, screens: [CGRect]) -> [Effect] {
        let wasFullScreen = fullScreen
        self.windows = windows
        layout.record(windows, entries: entries, current: current, screens: screens)
        fullScreen = display.map { showsNativeFullScreen(on: $0, windows: windows, entries: entries) } ?? false
        rankNewWorkspaces()
        return fullScreen == wasFullScreen ? [] : [fullScreen ? .hideStrip : .showStrip]
    }

    mutating func spaceChanged() -> [Effect] {
        // AeroSpace can notice a window entering full screen after the Space has changed.
        refresh() + [.refresh(after: 0.5)]
    }

    /// The screens changed or woke up. macOS can move windows a little after it reports that, so check once more.
    mutating func screensChanged() -> [Effect] { placeStrip() + [.placeStrip(after: 1)] }

    /// Puts the strip in its place at once: right after a wake `aerospace` can be slow or not answer at all.
    mutating func placeStrip() -> [Effect] { [.render()] + refresh() }

    /// The timer polls for what no event reports.
    mutating func tick() -> [Effect] {
        periodicCaptureDue = true
        return refresh() + [.loadBindings]
    }

    mutating func handle(_ event: AeroEvent, now: Date) -> [Effect] {
        switch event {
        case let .bindingTriggered(mode, binding):
            guard let target = target(mode: mode, binding: binding), let from = current, target != from else { return [] }
            let prediction = Prediction(from: from, to: target, deadline: now.addingTimeInterval(1))
            self.prediction = prediction
            return switchWorkspace(from: from, to: target) + [.checkPrediction(prediction, after: 1.05)]
        case let .focusChanged(workspace, window):
            if let workspace, let window { layout.focused[workspace] = window }
            return refresh()
        case let .focusedWorkspaceChanged(from, to):
            guard let to else { return refresh() }
            // Sample the arrived workspace again once AeroSpace has laid its windows out.
            let refreshes = refresh() + [.refresh(after: 0.3)]
            let expected = prediction.map { $0.to == to && $0.from == from && now < $0.deadline } ?? false
            prediction = nil
            // A new subscription starts with a change from the workspace to itself. Switches may have been missed before it.
            let left = from == to ? current : from ?? current
            // An expected switch is on screen since the key was pressed.
            return expected ? refreshes : switchWorkspace(from: left ?? "", to: to) + refreshes
        case .windowDetected:
            return refresh()
        }
    }

    /// A key press can be wrong, for example when another app took the key: fall back to what AeroSpace reports.
    /// `checked` is the prediction the report was requested for; a newer one stays.
    mutating func expire(_ checked: Prediction, focused: String?) -> [Effect] {
        guard prediction == checked else { return [] }
        prediction = nil
        current = focused ?? current
        rankNewWorkspaces()
        return [.render()]
    }

    /// Shows the switch at once from the cached window list: the card of `from` drops into the strip.
    private mutating func switchWorkspace(from: String, to: String) -> [Effect] {
        guard from != to else { return [] }
        if !from.isEmpty { recent = [from] + recent.filter { $0 != from } }
        current = to
        rankNewWorkspaces()
        return [.render(dropIn: windows.contains { $0.workspace == from } ? from : nil)]
    }

    private mutating func rankNewWorkspaces() {
        recent += Set(windows.map(\.workspace)).subtracting(recent).filter { $0 != current }.sorted()
    }

    /// The workspace a binding switches to, when that is all it does: `workspace NAME` or
    /// `workspace-back-and-forth`. Bindings that also move windows wait for AeroSpace.
    private func target(mode: String?, binding: String?) -> String? {
        guard let mode, let binding, let command = bindings[mode]?[binding]?.trimmingCharacters(in: .whitespaces) else { return nil }
        if command == "workspace-back-and-forth" { return recent.first }
        let parts = command.split(separator: " ")
        guard parts.count == 2, parts[0] == "workspace", !parts[1].hasPrefix("-") else { return nil }
        return String(parts[1])
    }
}

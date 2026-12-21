// AeroStrip: a stage strip on top of the AeroSpace window manager.
// AeroSpace manages the windows (workspace = stage; hidden windows sit in a screen corner) and switches
// instantly. AeroStrip only draws the strip: one card per non-empty, unfocused
// workspace, most recent on top. After a switch the card of the workspace just left drops in from above.
// Clicking a card focuses its workspace.
import AppKit
import StripCore

final class AeroStripController: StripGestureActions {
    private let env = MacOSStripEnvironment()
    private let settings = AeroStripSettings()
    private let store = WindowSnapshotStore()
    private let capture: MacOSWindowCapture
    private let visual: MacOSWorkspaceVisualAdapter
    private let presenter: StandaloneStripPresenter
    private var interaction: StripInteraction!
    private var subscription: AeroSubscription?

    private var current: String?
    private var mru: [String] = []
    /// Window frames seen while their workspace was focused. AeroSpace moves hidden windows into a corner,
    /// so the arrangement on a card comes from here.
    private var frames: [WindowID: CGRect] = [:]
    private var zOrder: [WindowID: Int] = [:]
    private var renderScheduled = false
    /// Measured after a render at rest; reset when the strip geometry changes.
    private var edgeTrim: CGFloat = 0
    /// At margin-x = 0 the cards go this far past the screen edge, so their border does not show.
    private let cardOvershoot: CGFloat = 1
    /// Closest a stage letter or app icon may come to the screen edge.
    private let decorationClearance: CGFloat = 4
    /// The last AeroSpace window list and WindowServer entries. A workspace switch draws from them at once:
    /// switching does not change which windows belong to which workspace.
    private var aeroWindows: [AeroWindow] = []
    private var entries: [DesktopWindowEntry] = []
    private var refreshing = false
    private var refreshAgain = false
    /// Bindings by mode, to tell from a key press where AeroSpace is about to switch.
    private var bindings: [String: [String: String]] = [:]
    /// A switch started from a key press, before AeroSpace reports it.
    private var predicted: (from: String, to: String, deadline: Date)?

    init() {
        capture = MacOSWindowCapture(store: store)
        visual = MacOSWorkspaceVisualAdapter(env: env, store: store, settings: settings)
        presenter = StandaloneStripPresenter(metrics: settings.stripPreviewMetrics)
        presenter.shrink = settings.config.shrink
        interaction = StripInteraction(actions: self)
        visual.interaction = interaction
        visual.onDockBadgesChanged = { [weak self] in self?.refresh() }
    }

    func start() {
        visual.showStrip()
        current = Aero.focusedWorkspace()
        aeroWindows = Aero.windows() ?? []
        entries = MacOSStripEnvironment.windowList()
        render(dropIn: nil)
        loadBindings()
        subscription = AeroSubscription { [weak self] in self?.handle($0) }
        subscription?.start()
        startSnapshotTimer()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        configWatcher = ConfigWatcher { [weak self] in self?.reloadConfig() }
    }

    private var snapshotTimer: Timer?
    private var configWatcher: ConfigWatcher?

    private func startSnapshotTimer() {
        snapshotTimer?.invalidate()
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: settings.windowSnapshotInterval, repeats: true) { [weak self] _ in
            self?.refresh()
            self?.loadBindings()
        }
    }

    private func loadBindings() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let bindings = Aero.bindings()
            DispatchQueue.main.async { if !bindings.isEmpty { self?.bindings = bindings } }
        }
    }

    /// Reads AeroSpace and WindowServer off the main thread, then redraws.
    private func refresh() {
        guard !refreshing else { refreshAgain = true; return }
        refreshing = true
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let windows = Aero.windows()
            let entries = MacOSStripEnvironment.windowList()
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false
                if let windows {
                    self.aeroWindows = windows
                    self.entries = entries
                    self.render(dropIn: nil)
                }
                if self.refreshAgain { self.refreshAgain = false; self.refresh() }
            }
        }
    }

    /// Applies a saved `aerostrip.toml`. A new edge or width rebuilds the strip panel in its new place.
    private func reloadConfig() {
        let config = AeroStripConfig.load()
        guard config != settings.config else { return }
        let old = settings.config
        settings.config = config
        Log.info("config", "reloaded \(AeroStripConfig.url.path)")
        if old.snapshotInterval != config.snapshotInterval { startSnapshotTimer() }
        if old.edge != config.edge || old.marginX != config.marginX || old.marginY != config.marginY || old.shadows != config.shadows
            || old.metrics != config.metrics || old.shrink != config.shrink {
            presenter.shrink = config.shrink
            visual.hideStrip()
            presenter.setMetrics(config.metrics)
            edgeTrim = 0
            visual.showStrip()
        }
        render(dropIn: nil)
    }

    private func handle(_ event: AeroEvent) {
        Log.debug("aero", "event \(event.event) \(event.mode ?? "") \(event.binding ?? "") \(event.prevWorkspace ?? "") → \(event.workspace ?? "")")
        switch event.event {
        case "binding-triggered":
            if let target = predictedTarget(mode: event.mode, binding: event.binding), let from = current, target != from {
                predicted = (from, target, Date().addingTimeInterval(1))
                switchStrip(from: from, to: target)
                // No report within a second: the press did not switch; redraw from what AeroSpace says.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { [weak self] in
                    guard let self, self.predicted != nil else { return }
                    self.render(dropIn: nil)
                }
            }
        case "focused-workspace-changed":
            guard let to = event.workspace else { refresh(); return }
            if let guess = predicted, guess.to == to, guess.from == event.prevWorkspace, Date() < guess.deadline {
                // Already shown when the key was pressed.
                predicted = nil
            } else {
                predicted = nil
                switchStrip(from: event.prevWorkspace ?? current ?? "", to: to)
            }
            // Sample the arrived workspace again once AeroSpace has laid its windows out.
            refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
        default:
            refresh()
        }
    }

    /// The workspace a binding switches to, when that is all it does: `workspace NAME` or
    /// `workspace-back-and-forth`. Bindings that also move windows wait for AeroSpace.
    private func predictedTarget(mode: String?, binding: String?) -> String? {
        guard let mode, let binding, let command = bindings[mode]?[binding]?.trimmingCharacters(in: .whitespaces) else { return nil }
        if command == "workspace-back-and-forth" { return mru.first }
        let parts = command.split(separator: " ")
        guard parts.count == 2, parts[0] == "workspace", !parts[1].hasPrefix("-") else { return nil }
        return String(parts[1])
    }

    /// Shows the switch at once from the cached window list: the card of `from` drops into the strip.
    private func switchStrip(from: String, to: String) {
        guard from != to else { return }
        let fromHasWindows = aeroWindows.contains { $0.workspace == from }
        if !from.isEmpty {
            mru.removeAll { $0 == from }
            mru.insert(from, at: 0)
        }
        current = to
        render(dropIn: fromHasWindows ? from : nil)
    }

    /// Redraws the strip. While the strip is still shifting, a redraw that would not change the order waits for
    /// the shift to end, so snapshot updates never cut the drop short.
    private func render(dropIn: String?) {
        let windows = aeroWindows
        // A key press can be wrong (another app took the key): fall back to what AeroSpace reports.
        if let guess = predicted, Date() >= guess.deadline {
            predicted = nil
            current = Aero.focusedWorkspace() ?? current
        }
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        let currentIDs = Set(windows.filter { $0.workspace == current }.map { WindowID($0.id) })
        // The workspace event arrives before AeroSpace brings the windows back from the hiding corner. A frame
        // counts only once the window is mostly on screen; otherwise its card would stack every window there.
        let screens = NSScreen.screens.map { env.coordinates.toAX($0.frame) }
        let isPlaced = { (frame: CGRect) -> Bool in
            let area = frame.width * frame.height
            let shown = screens.reduce(CGFloat(0)) { sum, screen in
                let part = screen.intersection(frame)
                return part.isNull ? sum : sum + part.width * part.height
            }
            return area > 0 && shown >= area * 0.6
        }
        for (index, entry) in entries.enumerated() where currentIDs.contains(entry.id) && isPlaced(entry.boundsAX) {
            frames[entry.id] = entry.boundsAX
            zOrder[entry.id] = index
        }

        let byWorkspace = Dictionary(grouping: windows, by: \.workspace)
        let stageKeys = Set(byWorkspace.keys).subtracting([current].compactMap { $0 })
        for key in stageKeys.sorted() where !mru.contains(key) { mru.append(key) }
        guard let screen = env.primaryDisplay() else { return }
        // `margin-x` moves the strip in from the screen edge it sits on; `margin-y` keeps it off the top and bottom.
        let marginX = settings.config.marginX, marginY = settings.config.marginY
        var visible = screen.visibleFrameAX
        // `edgeTrim` is the gap between the cards and the panel edge: pushing it past the screen edge puts the
        // cards margin-x away from it.
        let shift = marginX - edgeTrim
        visible.size.width -= shift
        if settings.stripEdge == .left { visible.origin.x += shift }
        visible = visible.insetBy(dx: 0, dy: min(marginY, visible.height / 4))
        let display = DisplayInfo(id: screen.id, name: screen.name, frameAX: screen.frameAX, visibleFrameAX: visible,
                                  backingScaleFactor: screen.backingScaleFactor, isPrimary: screen.isPrimary)
        let stages: [StripRenderStage] = mru.filter { stageKeys.contains($0) }.compactMap { key in
            // A workspace not seen on screen yet: its windows sit in AeroSpace's hiding corner, mostly off
            // screen. Keep their sizes and lay them out left to right, as AeroSpace tiles by default.
            var nextX = display.visibleFrameAX.minX
            let wins: [StripRenderWindow] = (byWorkspace[key] ?? []).compactMap { w in
                let id = WindowID(w.id)
                let frame: CGRect
                if let seen = frames[id] {
                    frame = seen
                } else if let size = byID[id]?.boundsAX.size {
                    frame = CGRect(origin: CGPoint(x: nextX, y: display.visibleFrameAX.minY), size: size)
                    nextX += size.width
                } else {
                    return nil
                }
                guard frame.width > 1, frame.height > 1 else { return nil }
                return StripRenderWindow(id: id, pid: ProcessID(w.pid), frameAX: frame)
            }
            // Back to front: the frontmost window when the workspace was last focused is drawn last.
            let sorted = wins.sorted { (zOrder[$0.id] ?? Int.max) > (zOrder[$1.id] ?? Int.max) }
            return sorted.isEmpty ? nil : StripRenderStage(key: key, badgeText: key, windows: sorted)
        }

        let placement = presenter.placement(display: display, coordinates: env.coordinates,
                                            onLeft: settings.stripEdge == .left, baseWidth: settings.stripWidth)
        let shown = Array(stages.prefix(placement.capacity))
        let orderChanged = shown.map(\.key) != presenter.layout.slots.map(\.key)
        if dropIn == nil, !orderChanged, let remaining = visual.remainingStripShift, remaining > 0 {
            scheduleRender(after: remaining)
        } else {
            let (model, layout) = presenter.present(
                stages: shown, placement: placement, dropInKey: dropIn,
                origins: settings.stripAnimationsEnabled ? visual.stripMotionOrigins() : nil,
                physics: settings.motionPhysics, swayStrength: 1,
                interaction: interaction
            )
            visual.renderStrip(model, layout: layout)
            alignDecorationsToEdge()
        }

        // Fresh snapshots of what is on screen now, so the card that drops on the next switch shows it.
        let shownIDs = Set(shown.flatMap { $0.windows.map(\.id) })
        let targets = (Array(currentIDs) + shownIDs.filter { !capture.hasSnapshot(for: $0) }).compactMap { id in
            byID[id].map { WindowCaptureTarget(id: id, size: (frames[id] ?? $0.boundsAX).size) }
        }
        capture.pruneSnapshots(keeping: Set(windows.map { WindowID($0.id) }))
        guard !targets.isEmpty else { return }
        capture.captureWindows(targets, shouldPublish: { _, _ in true }) { [weak self] written in
            DispatchQueue.main.async {
                guard let self, !written.isDisjoint(with: shownIDs) else { return }
                self.scheduleRender(after: self.visual.remainingStripShift ?? 0)
            }
        }
    }

    /// Puts the cards' outer edge at the screen edge (plus margin-x, minus `cardOvershoot`), then moves the stage
    /// letters and app icons inward just enough to keep `decorationClearance` from the screen edge.
    private func alignDecorationsToEdge() {
        let onLeft = settings.stripEdge == .left
        let layout = presenter.layout
        let panel = layout.panelFrameAppKit
        // Gaps are measured inside the panel, so they do not change when the panel moves.
        let cardGap = layout.slots.map { slot -> CGFloat in
            let quad = slot.geometry.screenQuad
            return onLeft ? min(quad.leftX, quad.rightX) - panel.minX : panel.maxX - max(quad.leftX, quad.rightX)
        }.min()
        visual.shiftDecorations(inward: 0, onLeft: onLeft)
        if let decorationGap = visual.decorationGapToScreenEdge(onLeft: onLeft) {
            let fromScreenEdge = decorationGap - edgeTrim + settings.config.marginX
            visual.shiftDecorations(inward: max(0, decorationClearance - fromScreenEdge), onLeft: onLeft)
        }
        // Only at rest: rebuilding the panel would cut a drop short.
        if let remaining = visual.remainingStripShift, remaining > 0 { return }
        guard let cardGap, abs(cardGap + cardOvershoot - edgeTrim) > 0.5 else { return }
        Log.debug("strip", String(format: "cards %.1f pt inside the panel edge; moving the panel out by that", cardGap))
        edgeTrim = cardGap + cardOvershoot
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.visual.hideStrip()
            self.presenter.reset()
            self.visual.showStrip()
            self.render(dropIn: nil)
        }
    }

    private func scheduleRender(after delay: TimeInterval) {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(delay, 0) + 0.05) { [weak self] in
            self?.renderScheduled = false
            self?.refresh()
        }
    }

    // MARK: StripGestureActions

    func switchTo(_ key: String) { Aero.focus(workspace: key) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = AeroStripController()
controller.start()
app.run()

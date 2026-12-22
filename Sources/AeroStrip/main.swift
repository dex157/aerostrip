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
    private let layoutCache = WorkspaceLayoutCache()
    private var workspaceLayout: WorkspaceLayout
    private var periodicCapture = false
    private var renderScheduled = false
    /// Measured after a render at rest; reset when the strip geometry changes.
    private var edgeTrim: CGFloat = 0
    /// At margin-x = 0 the cards go this far past the screen edge, so their border does not show.
    private let cardOvershoot: CGFloat = 1
    /// Closest a stage letter or app icon may come to the screen edge.
    private let decorationClearance: CGFloat = 4
    /// Use the last window list immediately when switching workspaces.
    private var aeroWindows: [AeroWindow] = []
    /// The strip's display shows a macOS full-screen Space: the strip is hidden and capture is paused.
    private var fullScreen = false
    private var refreshing = false
    private var refreshAgain = false
    /// Bindings by mode, to tell from a key press where AeroSpace is about to switch.
    private var bindings: [String: [String: String]] = [:]
    /// A switch started from a key press, before AeroSpace reports it.
    private var predicted: (from: String, to: String, deadline: Date)?

    init() {
        workspaceLayout = WorkspaceLayout(restoring: layoutCache.load())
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
        workspaceLayout.accordionPadding = Aero.accordionPadding()
        updateWindows(Aero.windows() ?? [], entries: MacOSStripEnvironment.windowList())
        render(dropIn: nil)
        loadBindings()
        subscription = AeroSubscription { [weak self] in self?.handle($0) }
        subscription?.start()
        if settings.config.snapshotsEnabled { MacOSWindowCapture.requestAccess() }
        startSnapshotTimer()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refresh()
            // AeroSpace can notice a window entering full screen after the Space has changed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.refresh() }
        }
        configWatcher = ConfigWatcher { [weak self] in self?.reloadConfig() }
    }

    private var snapshotTimer: Timer?
    private var configWatcher: ConfigWatcher?

    private func startSnapshotTimer() {
        snapshotTimer?.invalidate()
        periodicCapture = false
        if !settings.config.snapshotsEnabled { Log.debug("preview", "Window capture disabled, showing framed icons") }
        // Keep polling geometry, missing snapshots and bindings even with periodic capture disabled.
        let interval = settings.config.snapshotsEnabled ? settings.windowSnapshotInterval : 0
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: interval > 0 ? interval : 3, repeats: true) { [weak self] _ in
            self?.periodicCapture = interval > 0
            self?.refresh()
            self?.loadBindings()
        }
    }

    private func loadBindings() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let bindings = Aero.bindings()
            let padding = Aero.accordionPadding()
            DispatchQueue.main.async {
                if !bindings.isEmpty { self?.bindings = bindings }
                self?.workspaceLayout.accordionPadding = padding
            }
        }
    }

    private func updateWindows(_ windows: [AeroWindow], entries: [DesktopWindowEntry]) {
        aeroWindows = windows
        workspaceLayout.record(windows, entries: entries, current: current,
                               screens: NSScreen.screens.map { env.coordinates.toAX($0.frame) })
        layoutCache.save(workspaceLayout.saved)
        store.prune(keeping: windows)
        let covered = env.primaryDisplay().map { showsNativeFullScreen(on: $0.frameAX, windows: windows, entries: entries) } ?? false
        guard covered != fullScreen else { return }
        fullScreen = covered
        Log.debug("strip", covered ? "full screen: strip hidden, capture paused" : "full screen ended")
        if covered { capture.pause() }
        rebuildStrip()
    }

    /// Recreates the panel; the next render draws the cards in place.
    private func rebuildStrip() {
        visual.hideStrip()
        presenter.reset()
        if !fullScreen { visual.showStrip() }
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
                    self.updateWindows(windows, entries: entries)
                    self.render(dropIn: nil, periodic: self.periodicCapture)
                    self.periodicCapture = false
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
        if old.snapshotsEnabled && !config.snapshotsEnabled { capture.stop() }
        if !old.snapshotsEnabled && config.snapshotsEnabled { MacOSWindowCapture.requestAccess() }
        if old.snapshotInterval != config.snapshotInterval || old.snapshotsEnabled != config.snapshotsEnabled {
            startSnapshotTimer()
        }
        if old.edge != config.edge || old.marginX != config.marginX || old.marginY != config.marginY
            || old.metrics != config.metrics || old.shrink != config.shrink {
            presenter.shrink = config.shrink
            presenter.setMetrics(config.metrics)
            edgeTrim = 0
            rebuildStrip()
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
        case "focus-changed":
            if let workspace = event.workspace, let id = event.windowId { workspaceLayout.focused[workspace] = id }
            refresh()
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
    private func render(dropIn: String?, periodic: Bool = false) {
        let windows = aeroWindows
        // A key press can be wrong (another app took the key): fall back to what AeroSpace reports.
        if let guess = predicted, Date() >= guess.deadline {
            predicted = nil
            current = Aero.focusedWorkspace() ?? current
        }
        let byWorkspace = Dictionary(grouping: windows, by: \.workspace)
        let stageKeys = Set(byWorkspace.keys).subtracting([current].compactMap { $0 })
        for key in stageKeys.sorted() where !mru.contains(key) { mru.append(key) }
        guard !fullScreen, let screen = env.primaryDisplay() else { return }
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
        let placement = presenter.placement(display: display, coordinates: env.coordinates,
                                            onLeft: settings.stripEdge == .left, baseWidth: settings.stripWidth)
        var shown: [StripRenderStage] = []
        for key in mru where stageKeys.contains(key) {
            let windows = workspaceLayout.windows(byWorkspace[key] ?? [], in: display.visibleFrameAX)
            guard !windows.isEmpty else { continue }
            shown.append(StripRenderStage(key: key, badgeText: key, windows: windows))
            if shown.count == placement.capacity { break }
        }

        let orderChanged = !shown.elementsEqual(presenter.layout.slots) { $0.key == $1.key }
        if dropIn == nil, !orderChanged, visual.renderedStyle?.snapshotsEnabled == settings.config.snapshotsEnabled,
           let remaining = visual.remainingStripShift, remaining > 0 {
            scheduleRender(after: remaining)
        } else {
            let (model, layout) = presenter.present(
                stages: shown, placement: placement, dropInKey: dropIn,
                origins: settings.stripAnimationsEnabled ? visual.stripMotionOrigins() : nil,
                physics: settings.motionPhysics, interaction: interaction
            )
            visual.renderStrip(model, layout: layout, snapshotsEnabled: settings.config.snapshotsEnabled)
            alignDecorationsToEdge()
        }

        guard settings.config.snapshotsEnabled else { return }
        capture.update(shown, periodic: periodic) { [weak self] id in
            self?.visual.refreshThumbnails(for: id)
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
            self.rebuildStrip()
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
LaunchCheck.waitForAeroSpace { controller.start() }
app.run()

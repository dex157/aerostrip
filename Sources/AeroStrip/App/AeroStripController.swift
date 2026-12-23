import AppKit
import StripCore

/// Connects the system to the strip: reads what changed, passes it to `StripState` and carries out the effects.
final class AeroStripController {
    /// One background read of the windows at a time. Requests made meanwhile collapse into one more read.
    private enum Refresh { case idle, running, runningAgain }

    private let configFile: ConfigFile
    private let layoutCache: WorkspaceLayoutCache
    private var capture = WindowCapture()
    private let icons = AppIconCache()

    private var config: AeroStripConfig
    private var state: StripState
    private var badges: [String: String] = [:]
    /// Nil while the strip is hidden.
    private var view: StripView?

    private var refreshPhase = Refresh.idle
    private var renderScheduled = false
    private var periodicCaptureDue = false

    private var subscription: AeroSubscription?
    private var configWatcher: ConfigWatcher?
    private var badgeMonitor: DockBadgeMonitor?
    private var snapshotTimer: Timer?

    init(configFile: ConfigFile, layoutCache: WorkspaceLayoutCache) {
        self.configFile = configFile
        self.layoutCache = layoutCache
        config = configFile.load()
        state = StripState(layout: WorkspaceLayout(restoring: layoutCache.load()))
    }

    func start() {
        rebuildStrip()
        state.start(at: Aero.focusedWorkspace())
        state.configure(accordionPadding: Aero.accordionPadding())
        observe(Aero.windows() ?? [], entries: Desktop.windowList())
        render()
        loadBindings()
        subscription = AeroSubscription { [weak self] in self?.handle($0) }
        if config.snapshotsEnabled { WindowCapture.requestAccess() }
        startSnapshotTimer()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.screensChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.screensChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // AeroSpace can notice a window entering full screen after the Space has changed.
            self?.perform([.refresh(after: 0), .refresh(after: 0.5)])
        }
        configWatcher = ConfigWatcher(file: configFile.url) { [weak self] in self?.reloadConfig() }
    }

    // MARK: Events

    private func handle(_ event: AeroEvent) {
        Log.debug("aero", "event \(event)")
        perform(state.handle(event, now: Date()))
    }

    private func perform(_ effects: [StripState.Effect]) {
        for effect in effects {
            switch effect {
            case .showStrip:
                Log.debug("strip", "full screen ended")
                rebuildStrip()
            case .hideStrip:
                Log.debug("strip", "full screen: strip hidden, capture paused")
                capture.pause()
                rebuildStrip()
            case let .render(dropIn): render(dropIn: dropIn)
            case .refresh(after: 0): refresh()
            case let .refresh(delay): later(delay) { $0.refresh() }
            case let .checkPrediction(prediction, delay): later(delay) { $0.check(prediction) }
            }
        }
    }

    /// Puts the strip in its place at once: right after a wake `aerospace` can be slow or not answer at all.
    /// macOS can move windows a little after it reports the change, so check once more.
    private func screensChanged() {
        render()
        refresh()
        later(1) {
            $0.render()
            $0.refresh()
        }
    }

    private func later(_ delay: TimeInterval, _ action: @escaping (AeroStripController) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self.map(action) }
    }

    /// Reads in the background, because `aerospace` can take a while, and delivers on the main queue.
    private func read<T>(_ qos: DispatchQoS.QoSClass, _ work: @escaping () -> T, then deliver: @escaping (AeroStripController, T) -> Void) {
        DispatchQueue.global(qos: qos).async { [weak self] in
            let result = work()
            DispatchQueue.main.async { self.map { deliver($0, result) } }
        }
    }

    private func check(_ prediction: StripState.Prediction) {
        guard state.prediction == prediction else { return }
        read(.userInteractive, Aero.focusedWorkspace) { controller, focused in
            controller.perform(controller.state.expire(prediction, focused: focused))
        }
    }

    private func loadBindings() {
        read(.utility, { (Aero.bindings(), Aero.accordionPadding()) }) { controller, loaded in
            controller.state.configure(bindings: loaded.0, accordionPadding: loaded.1)
        }
    }

    private func startSnapshotTimer() {
        snapshotTimer?.invalidate()
        periodicCaptureDue = false
        if !config.snapshotsEnabled { Log.debug("preview", "Window capture disabled, showing framed icons") }
        // Keep polling geometry, missing snapshots and bindings even with periodic capture disabled.
        let captures = config.snapshotsEnabled && config.snapshotInterval > 0
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: captures ? config.snapshotInterval : 3, repeats: true) { [weak self] _ in
            self?.periodicCaptureDue = captures
            self?.refresh()
            self?.loadBindings()
        }
    }

    /// Applies a saved `aerostrip.toml`. New geometry rebuilds the strip in its new place.
    private func reloadConfig() {
        let old = config
        config = configFile.load()
        guard config != old else { return }
        Log.info("config", "reloaded \(configFile.url.path)")
        if old.snapshotsEnabled && !config.snapshotsEnabled {
            capture.pause()
            capture = WindowCapture()
        }
        if !old.snapshotsEnabled && config.snapshotsEnabled { WindowCapture.requestAccess() }
        if old.snapshotInterval != config.snapshotInterval || old.snapshotsEnabled != config.snapshotsEnabled {
            startSnapshotTimer()
        }
        if !config.hasSameGeometry(as: old) { rebuildStrip() }
        render()
    }

    // MARK: Windows

    /// Reads AeroSpace and WindowServer off the main thread, then redraws.
    private func refresh() {
        guard refreshPhase == .idle else { refreshPhase = .runningAgain; return }
        refreshPhase = .running
        read(.userInteractive, { (Aero.windows(), Desktop.windowList()) }) { controller, result in
            let again = controller.refreshPhase == .runningAgain
            controller.refreshPhase = .idle
            if let windows = result.0 {
                controller.observe(windows, entries: result.1)
                controller.render(periodic: controller.periodicCaptureDue)
                controller.periodicCaptureDue = false
            }
            if again { controller.refresh() }
        }
    }

    private func observe(_ windows: [AeroWindow], entries: [DesktopWindowEntry]) {
        let effects = state.observe(windows, entries: entries, display: Desktop.primaryDisplay()?.frameAX,
                                    screens: Desktop.screenFrames())
        layoutCache.save(state.layout.saved)
        capture.prune(keeping: windows)
        perform(effects)
    }

    // MARK: Strip

    /// Recreates the panel, or only removes it in full screen. The next render draws the cards in place.
    private func rebuildStrip() {
        // Remove the old panel before the new one appears.
        view = nil
        if !state.fullScreen { view = StripView(icons: icons) { Aero.focus(workspace: $0) } }
        badgeMonitor = state.fullScreen ? nil : badgeMonitor ?? DockBadgeMonitor { [weak self] badges in
            guard let self, self.badges != badges else { return }
            self.badges = badges
            self.refresh()
        }
    }

    /// Redraws the strip. While the strip is still shifting, a redraw that would not change the order waits for
    /// the shift to end, so snapshot updates never cut the drop short.
    private func render(dropIn: String? = nil, periodic: Bool = false) {
        guard let view, let display = Desktop.primaryDisplay() else { return }
        let panel = StripPanelGeometry(visibleAX: display.visibleFrameAX, coordinates: display.coordinates, edge: config.edge,
                                       metrics: config.metrics, marginX: config.marginX, marginY: config.marginY)
        let stages = state.stages(in: panel.stripAreaAX, capacity: panel.capacity)
        let style = StripStyle(snapshotsEnabled: config.snapshotsEnabled, animations: config.animations,
                               reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, badges: badges)
        if dropIn == nil, let remaining = view.remainingShift, view.shows(stages.map(\.key), in: style) {
            scheduleRender(after: remaining)
        } else {
            view.present(stages, in: panel, style: style, dropInKey: dropIn, physics: config.physics, snapshots: capture.snapshots)
        }
        guard config.snapshotsEnabled else { return }
        capture.update(stages, periodic: periodic) { [weak self] id, snapshots in
            self?.view?.refreshThumbnails(from: snapshots, for: id)
        }
    }

    private func scheduleRender(after delay: TimeInterval) {
        guard !renderScheduled else { return }
        renderScheduled = true
        later(delay + 0.05) {
            $0.renderScheduled = false
            $0.refresh()
        }
    }
}

import AppKit
import StripCore

/// Connects the system to the strip: reads what changed, passes it to `StripState` and carries out the effects.
final class AeroStripController {
    private let configFile: ConfigFile
    private let layoutCache: WorkspaceLayoutCache
    private var capture = WindowCapture()
    private let icons = AppIconCache()

    private var config: AeroStripConfig
    private var state: StripState
    private var badges: [String: String] = [:]
    /// Nil while the strip is hidden.
    private var view: StripView?

    private var subscription: AeroSubscription?
    private var configWatcher: ConfigWatcher?
    private var badgeMonitor: DockBadgeMonitor?
    private var carryMonitor: WindowCarryMonitor?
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
        state.configure(config: Aero.configText())
        observe(Aero.windows(), entries: Desktop.windowList())
        loadBindings()
        subscription = AeroSubscription { [weak self] in self?.handle($0) }
        if config.badgesEnabled { DockAccess.request() }
        if config.cards == .snapshots { WindowCapture.requestAccess() }
        startSnapshotTimer()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.send { $0.screensChanged() } }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.send { $0.screensChanged() } }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.send { $0.spaceChanged() } }
        carryMonitor = WindowCarryMonitor { [weak self] in self?.handle($0, fromCard: false) }
        configWatcher = ConfigWatcher(file: configFile.url) { [weak self] in self?.reloadConfig() }
    }

    // MARK: Events

    private func handle(_ event: AeroEvent) {
        Log.debug("aero", "event \(event)")
        send { $0.handle(event, now: Date()) }
    }

    private func handle(_ event: CarryEvent, fromCard: Bool) {
        guard let view else { return }
        func aim(_ window: WindowID, _ pointer: CGPoint) -> (target: CarryTarget?, workspace: String?) {
            let target = view.carryTarget(at: pointer, newKey: state.workspaceBesideCards(for: window))
            return (target, state.destination(of: window, at: target, fromCard: fromCard))
        }
        switch event {
        case let .moved(window, pointer):
            guard state.manages(window) else { return }
            let (target, workspace) = aim(window, pointer)
            view.showCarry(to: workspace == nil ? nil : target)
        case let .released(window, pointer):
            guard let workspace = aim(window, pointer).workspace else { view.endCarry(); return }
            Log.debug("carry", "window \(window) to workspace \(workspace)")
            let focuses = workspace == state.current
            // Until AeroSpace has taken the window away, it would cover the strip again.
            read(.userInteractive, { Aero.move(window, to: workspace, focuses: focuses) }) { controller, _ in
                controller.view?.endCarry()
                // Read the windows again once AeroSpace has laid them out.
                controller.send { $0.refresh() + [.refresh(after: 0.3)] }
            }
        }
    }

    private func send(_ transition: (inout StripState) -> [StripState.Effect]) { perform(transition(&state)) }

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
            case let .render(dropIn, periodicCapture): render(dropIn: dropIn, periodicCapture: periodicCapture)
            case .readWindows: readWindows()
            case .loadBindings: loadBindings()
            case let .refresh(delay): later(delay) { $0.send { $0.refresh() } }
            case let .placeStrip(delay): later(delay) { $0.send { $0.placeStrip() } }
            case let .resize(windows): resize(windows)
            case let .checkPrediction(prediction, delay): later(delay) { $0.check(prediction) }
            }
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
            controller.send { $0.expire(prediction, focused: focused) }
        }
    }

    private func loadBindings() {
        read(.utility, { (Aero.bindings(), Aero.configText()) }) { controller, loaded in
            controller.state.configure(bindings: loaded.0, config: loaded.1)
        }
    }

    private func startSnapshotTimer() {
        snapshotTimer?.invalidate()
        if config.cards != .snapshots { Log.debug("preview", "Window capture disabled, showing \(config.cards.rawValue)") }
        // Keep polling geometry, missing snapshots and bindings even with periodic capture disabled.
        let interval = config.capturesPeriodically ? config.snapshotInterval : 3
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.send { $0.tick() }
        }
    }

    /// Applies a saved `aerostrip.toml`.
    private func reloadConfig() {
        let old = config
        config = configFile.load()
        guard config != old else { return }
        Log.info("config", "reloaded \(configFile.url.path)")
        if old.cards == .snapshots && config.cards != .snapshots {
            capture.pause()
            capture = WindowCapture()
        }
        if !old.badgesEnabled && config.badgesEnabled { DockAccess.request() }
        if old.cards != .snapshots && config.cards == .snapshots { WindowCapture.requestAccess() }
        if old.snapshotInterval != config.snapshotInterval || old.cards != config.cards {
            startSnapshotTimer()
        }
        monitorBadges()
        render()
    }

    // MARK: Windows

    private func readWindows() {
        read(.userInteractive, { (Aero.windows(), Desktop.windowList()) }) { controller, result in
            controller.observe(result.0, entries: result.1)
        }
    }

    private func resize(_ windows: [WindowResize]) {
        guard AXIsProcessTrusted() else { return }
        read(.userInitiated, { windows.forEach { $0.apply() } }) { controller, _ in
            // Let the apps draw themselves before the capture.
            controller.perform([.refresh(after: 0.4)])
        }
    }

    private func observe(_ windows: [AeroWindow]?, entries: [DesktopWindowEntry]) {
        let effects = state.observe(windows, entries: entries, display: Desktop.primaryDisplay()?.frameAX,
                                    screens: Desktop.screenFrames())
        if let windows {
            layoutCache.save(state.layout.saved)
            capture.prune(keeping: windows)
        }
        perform(effects)
    }

    // MARK: Strip

    /// Recreates the panel, or only removes it in full screen. The next render draws the cards in place.
    private func rebuildStrip() {
        // Remove the old panel before the new one appears.
        view = nil
        if !state.fullScreen {
            view = StripView(icons: icons, onSettled: { [weak self] in self?.send { $0.refresh() } },
                             onClick: { Aero.focus(workspace: $0) }, onCarry: { [weak self] in self?.handle($0, fromCard: true) })
        }
        monitorBadges()
    }

    /// Reads the badges only while they are shown.
    private func monitorBadges() {
        guard config.badgesEnabled, !state.fullScreen else { badgeMonitor = nil; return }
        badgeMonitor = badgeMonitor ?? DockBadgeMonitor { [weak self] badges in
            guard let self, self.badges != badges else { return }
            self.badges = badges
            self.send { $0.refresh() }
        }
    }

    private func render(dropIn: String? = nil, periodicCapture: Bool = false) {
        guard let view, let display = Desktop.primaryDisplay() else { return }
        let panel = StripPanelGeometry(visibleAX: display.visibleFrameAX, coordinates: display.coordinates, edge: config.edge,
                                       metrics: config.metrics, marginX: config.marginX, marginY: config.marginY)
        let stages = state.stages(in: panel.stripAreaAX, capacity: panel.capacity)
        let style = StripStyle(cards: config.cards, animations: config.animations,
                               reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                               badges: config.badgesEnabled ? badges : [:])
        view.present(stages, in: panel, style: style, dropInKey: dropIn, physics: config.physics, snapshots: capture.snapshots)
        guard config.cards == .snapshots else { return }
        send { $0.resizeWindows(on: stages) }
        capture.update(stages, periodic: periodicCapture && config.capturesPeriodically) { [weak self] id, snapshots in
            self?.view?.refreshThumbnails(from: snapshots, for: id)
        }
    }
}

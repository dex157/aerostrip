import AppKit
import StripCore

/// Where a carried window goes when it is let go.
enum CarryTarget: Equatable {
    case card(String)
    /// A card for a workspace that has none, with its outline on the panel.
    case newCard(String, StripQuad)
    /// Anywhere outside the column of the cards.
    case desktop
}

/// The strip's panel and the cards drawn on it. It exists while the strip is shown.
final class StripView {
    private let panel: NSPanel
    private let icons: AppIconCache
    private let band = ClickBand()
    private let onSettled: () -> Void
    private let onClick: (String) -> Void
    private let onCarry: (CarryEvent) -> Void
    private var drawn = DrawnStrip()
    private var settling: Timer?
    private var press: StripPress?
    /// Shown while a window is carried from its card.
    private var carried: CarriedWindowPanel?
    /// The panel's place at the last `present`.
    private var geometry: StripPanelGeometry?
    private let newCard = NewCardLayer()
    /// Where the carried window would go now, as it is marked.
    private var carryTarget: CarryTarget?

    /// `onSettled` is called when the cards come to rest after a `present` that had to wait for it. What that one
    /// brought can be out of date by then, so present the strip anew. `onClick` receives the key of the clicked card.
    /// `onCarry` is called while a window is carried from its card.
    init(icons: AppIconCache, onSettled: @escaping () -> Void, onClick: @escaping (String) -> Void,
         onCarry: @escaping (CarryEvent) -> Void) {
        self.icons = icons
        self.onSettled = onSettled
        self.onClick = onClick
        self.onCarry = onCarry
        let mouse = StripMouseView()
        mouse.wantsLayer = true
        panel = makeStripPanel(contentView: mouse)
        mouse.catchesClick = { [weak self] in self?.catchesClick(at: $0) ?? false }
        mouse.onMouseDown = { [weak self] in self?.mouseDown(at: $0) }
        mouse.onMouseDragged = { [weak self] in self?.mouseDragged(to: NSEvent.mouseLocation) }
        mouse.onMouseUp = { [weak self] in self?.mouseUp() }
        panel.orderFrontRegardless()
    }

    deinit {
        settling?.invalidate()
        panel.orderOut(nil)
    }

    // MARK: Drawing

    /// Shows the cards. A changed order moves them to their new places, and `dropInKey` drops in from above.
    /// Changes that would cut a motion short are not drawn: `onSettled` asks for them again when it ends.
    func present(_ stages: [StripRenderStage], in geometry: StripPanelGeometry, style: StripStyle, dropInKey: String?,
                 physics: MotionPhysics, snapshots: WindowSnapshots) {
        // macOS can move the panel by itself when a display wakes up or changes.
        panel.setFrame(geometry.frameAppKit, display: false)
        self.geometry = geometry
        let now = CACurrentMediaTime()
        let update = drawn.presentation.update(to: stages, in: geometry, dropInKey: dropInKey,
                                               origins: style.movesCards ? drawn.motionOrigins(at: now) : nil, physics: physics)
        switch drawn.redraw(as: update.layout, style: style, scale: panel.backingScaleFactor, at: now) {
        case .draw: draw(update, in: geometry, style: style, snapshots: snapshots, at: now)
        case let .wait(remaining): settle(after: remaining)
        case .keep: refreshThumbnails(from: snapshots)
        }
    }

    private func settle(after remaining: TimeInterval) {
        settling?.invalidate()
        // A little later than the motion ends, so that the next `present` finds the cards at rest.
        settling = Timer.scheduledTimer(withTimeInterval: remaining + 0.05, repeats: false) { [weak self] _ in self?.onSettled() }
    }

    private func draw(_ update: StripUpdate, in geometry: StripPanelGeometry, style: StripStyle, snapshots: WindowSnapshots,
                      at now: CFTimeInterval) {
        guard let root = panel.contentView?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var drawing = StripDrawing(update, in: geometry, style: style, scale: panel.backingScaleFactor, previous: drawn,
                                   now: now, icons: icons, snapshots: snapshots)
        drawing.drawCards()
        root.sublayers = band.layers + drawing.cardLayers + [newCard.layer]
        let published = CACurrentMediaTime()
        let end = drawing.startAnimations(at: published)
        band.move(to: update.layout.clickCaptureRect, at: published, holdingUntil: end)
        drawn = drawing.drawn
        markCarryTarget()
        CATransaction.commit()
        Log.debug("workspace", String(format: "CA strip: rows %d, build %.1f ms, commit %.1f ms", update.layout.slots.count,
                                      (published - now) * 1000, (CACurrentMediaTime() - published) * 1000))
    }

    /// Only the leaf changes. Keep the projection, clip, stacking and fade clocks intact.
    func refreshThumbnails(from snapshots: WindowSnapshots, for id: WindowID? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for window in drawn.layout.slots.flatMap(\.windows) where id == nil || window.id == id {
            guard let thumbnail = drawn.thumbnails[window.id] else { continue }
            let image = snapshots.thumbnailImage(for: window.id, matching: window.windowSize)
            if (thumbnail.layer.contents as AnyObject?) !== image { thumbnail.show(image) }
        }
        CATransaction.commit()
    }

    // MARK: Carrying a window

    /// Puts the strip in front of the carried window, which would cover it, and marks where the window would go.
    func showCarry(to target: CarryTarget?) {
        // Setting the level orders the panel anew every time.
        if panel.level != .floating { panel.level = .floating }
        setCarryTarget(target)
    }

    func endCarry() {
        if panel.level != .strip { panel.level = .strip }
        setCarryTarget(nil)
    }

    /// What is at a point of the screen, Y up. Beside the cards it is the card of `newKey`, a new one if that
    /// workspace has none. Nil between the cards.
    func carryTarget(at pointer: CGPoint, newKey: String) -> CarryTarget? {
        let point = panel.convertPoint(fromScreen: pointer)
        if let slot = slot(at: point) { return .card(slot.key) }
        if let quad = geometry.flatMap({ drawn.layout.newCard(at: point, in: $0) }) {
            return drawn.layout.slots.contains { $0.key == newKey } ? .card(newKey) : .newCard(newKey, quad)
        }
        return drawn.layout.columnContains(point) ? nil : .desktop
    }

    private func setCarryTarget(_ target: CarryTarget?) {
        guard target != carryTarget else { return }
        carryTarget = target
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        markCarryTarget()
        CATransaction.commit()
    }

    private func markCarryTarget() {
        for (key, layers) in drawn.slots { layers.mark(carryTarget == .card(key)) }
        if case let .newCard(key, quad) = carryTarget, let geometry {
            newCard.show(quad, key: key, in: geometry, scale: panel.backingScaleFactor)
        } else {
            newCard.hide()
        }
    }

    // MARK: Mouse

    /// Whether the panel takes a click at the panel point: anywhere in the band of stage cards, or in the band held
    /// while the cards move out of it. The panel sits just below normal windows, so a click it let through
    /// would land on the wallpaper, where macOS "Click wallpaper to reveal desktop" sends every window away.
    /// Rapid clicks hit gaps and cards still flying in, so the whole band takes them; `mouseDown` ignores a
    /// click on no card. Above and below the band the column is plain desktop.
    private func catchesClick(at point: CGPoint) -> Bool {
        drawn.layout.clickCaptureRect.contains(point) || band.holds(point)
    }

    private func mouseDown(at point: CGPoint) {
        // Without a card under the pointer now, the click goes to the card that lands there.
        press = slot(at: point).map { slot in
            StripPress(on: slot.key, window: drawn.window(at: point, on: slot)?.id, pointer: NSEvent.mouseLocation)
        }
    }

    private func slot(at point: CGPoint) -> StripSlotLayout? { drawn.slot(under: point) ?? drawn.layout.slot(at: point) }

    private func mouseDragged(to pointer: CGPoint) {
        press?.drag(to: pointer)
        guard let id = press?.carriedWindow else { return }
        if carried == nil, let window = drawn.layout.slots.lazy.flatMap(\.windows).first(where: { $0.id == id }) {
            carried = CarriedWindowPanel(window, snapshot: drawn.thumbnails[id]?.layer)
        }
        carried?.move(to: pointer)
        onCarry(.moved(id, pointer: pointer))
    }

    private func mouseUp() {
        let ended = press
        (press, carried) = (nil, nil)
        ended?.clickedKey.map(onClick)
        ended?.carriedWindow.map { onCarry(.released($0, pointer: NSEvent.mouseLocation)) }
    }
}

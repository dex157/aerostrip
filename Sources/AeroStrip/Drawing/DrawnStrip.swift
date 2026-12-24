import AppKit
import StripCore

/// What the strip shows besides its cards' geometry. A change redraws the strip.
struct StripStyle: Equatable {
    let cards: CardKind
    /// Whether the user's settings allow animations.
    let animations: Bool
    /// The system setting: cards then move at once, and only fades remain.
    let reduceMotion: Bool
    /// Dock badges by the path of the app.
    let badges: [String: String]

    var movesCards: Bool { animations && !reduceMotion }
}

/// Everything on screen, as one drawing pass left it. The next pass starts from it and returns a new value.
struct DrawnStrip {
    var motion = StripMotion()
    var style: StripStyle?
    var scale: CGFloat = 0
    /// False when an icon could not be loaded, so the next redraw tries again.
    var isComplete = false
    var slots: [String: SlotLayers] = [:]
    var thumbnails: [WindowID: ThumbnailLayer] = [:]

    var presentation: StripPresentation { motion.presentation }
    var layout: StripLayout { presentation.layout }
}

/// The layers of one card. Previews and letters paint below every app icon. Both wrappers for a stage share
/// the same timing while occupying separate paint levels.
struct SlotLayers {
    let preview: CALayer
    let foreground: CALayer
    /// The card's background and windows.
    let item = CALayer()
    let letterGroup = CALayer()
    let icons = CALayer()
    /// The icon of each app in `icons`, front to back.
    var apps: [(pid: ProcessID, icon: CALayer)] = []
    /// Carries the card's projection during a shift.
    var projection: CALayer?
    var letter: CALayer?
    /// The last time the card appeared in the strip.
    var fade: CardFade?

    /// Keeps the wrappers of `previous`, emptied, so that the card does not blink.
    init(reusing previous: SlotLayers?, size: CGSize) {
        preview = previous?.preview ?? CATransformLayer()
        foreground = previous?.foreground ?? CATransformLayer()
        for wrapper in [preview, foreground] {
            wrapper.sublayers = nil
            wrapper.removeAnimation(forKey: "position.y")
            wrapper.frame = CGRect(origin: .zero, size: size)
        }
    }

    var decorations: [CALayer] { [letterGroup, icons] }

    /// The app whose icon is at the panel point when the card is at rest.
    func app(at point: CGPoint) -> ProcessID? {
        apps.first { $0.icon.convert($0.icon.bounds, to: foreground).contains(point) }?.pid
    }

    /// Outlines the card that takes the carried window. A border is drawn over the windows of the card.
    func mark(_ isTarget: Bool) {
        item.borderWidth = isTarget ? 3 : 0
        item.borderColor = isTarget ? NSColor.controlAccentColor.cgColor : nil
        item.cornerRadius = isTarget ? ThumbnailLayer.cornerRadius : 0
    }
}

/// How a card appears in the strip. The layers are new after every pass, so a redraw continues the fade from its start.
struct CardFade {
    /// A dropping card fades in whole. In other cards only the decorations do.
    let drops: Bool
    let start: CFTimeInterval

    var duration: TimeInterval { drops ? 0.20 : 0.175 }
    var timing: CAMediaTimingFunction {
        drops ? CAMediaTimingFunction(name: .easeInEaseOut) : CAMediaTimingFunction(controlPoints: 0.55, 0, 0.8, 0.45)
    }

    func isRunning(at now: CFTimeInterval) -> Bool { now < start + duration }

    func layers(of card: SlotLayers) -> [CALayer] { drops ? [card.item] + card.decorations : card.decorations }
}

extension DrawnStrip {
    func motionOrigins(at now: CFTimeInterval) -> [String: StripMotionOrigin] {
        motion.origins(displayed: slots.mapValues(\.displayed), at: now)
    }

    /// The window to carry from a press on a card: the front one of the app when the press is on its icon, or else the one
    /// under the panel point.
    func window(at point: CGPoint, on slot: StripSlotLayout) -> StripWindowLayout? {
        let app = slots[slot.key]?.app(at: point)
        return slot.windows.last { $0.pid == app } ?? slot.window(at: point)
    }

    /// The card displayed under the panel point now.
    func slot(under point: CGPoint) -> StripSlotLayout? {
        motion.slot(under: point, displayed: slots.mapValues(\.displayed))
    }
}

extension SlotLayers {
    /// What is on screen now. Core Animation may receive another render or mouse event before presenting the first
    /// frame of a layer; it has no presentation until then.
    fileprivate var displayed: StripDisplayedCard {
        StripDisplayedCard(offsetY: preview.presentation().map { $0.position.y - preview.position.y },
                           projection: projection?.presentation().map { StripProjection($0.transform) },
                           // transform.scale also scales Z, so affineTransform() returns identity mid-shift.
                           // This group only scales uniformly; resume at its displayed X scale.
                           decorationScale: letterGroup.presentation()?.transform.m11,
                           letterY: letter?.presentation()?.position.y)
    }
}

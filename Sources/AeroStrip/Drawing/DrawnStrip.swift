import AppKit
import StripCore

/// What the strip shows besides its cards' geometry. A change redraws the strip.
struct StripStyle: Equatable {
    let snapshotsEnabled: Bool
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
    var presentation = StripPresentation.empty
    var style: StripStyle?
    var scale: CGFloat = 0
    /// False when an icon could not be loaded, so the next redraw tries again.
    var isComplete = false
    var slots: [String: SlotLayers] = [:]
    var thumbnails: [WindowID: ThumbnailLayer] = [:]
    var shift: StripShiftPlayback?
    /// When the letters' motions started.
    var letterStart: CFTimeInterval = 0

    var layout: StripLayout { presentation.layout }
}

/// The layers of one card. Previews and titles paint below every app icon. Both wrappers for a stage share
/// the same timing while occupying separate paint levels.
struct SlotLayers {
    let preview: CALayer
    let foreground: CALayer
    let title = CALayer()
    let icons = CALayer()
    /// Carries the card's projection during a shift.
    var projection: CALayer?
    var letter: (layer: CALayer, motion: StripLetterMotion)?
    var shift: StripSlotShift?
    var initialScale: CGFloat?
    var iconSpacing: StripIconSpacing?
    var fadeStart: CFTimeInterval?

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

    var decorations: [CALayer] { [title, icons] }
}

/// How a card is displayed at one moment, perhaps in the middle of an animation.
struct DisplayedSlot {
    let geometry: StripSlotGeometry
    let layers: SlotLayers
    let projection: StripProjection
    let decorationScale: CGFloat
    let letter: StripLetterMotion.State?
}

// Core Animation may receive another render or mouse event before presenting its first frame. Until then the
// displayed pose is the first keyframe.
extension DrawnStrip {
    func displayedSlots(at now: CFTimeInterval) -> [String: DisplayedSlot] {
        Dictionary(uniqueKeysWithValues: layout.slots.compactMap { slot in
            guard let layers = slots[slot.key] else { return nil }
            return (slot.key, DisplayedSlot(geometry: slot.geometry, layers: layers, projection: layers.displayedProjection,
                                            decorationScale: layers.displayedDecorationScale,
                                            letter: layers.displayedLetter(after: now - letterStart)))
        })
    }

    func motionOrigins(at now: CFTimeInterval) -> [String: StripMotionOrigin] {
        Dictionary(uniqueKeysWithValues: layout.slots.enumerated().map { index, slot in
            guard let layers = slots[slot.key] else { return (slot.key, StripMotionOrigin(centerY: slot.centerY)) }
            return (slot.key, StripMotionOrigin(centerY: slot.centerY + layers.displayedOffsetY, projection: layers.displayedProjection,
                                                velocity: shift.map { $0.plan.velocity(at: now - $0.start, index: index) } ?? 0))
        })
    }

    /// The card displayed under the panel point now.
    func slot(under point: CGPoint) -> StripSlotLayout? {
        layout.slot { slot in
            guard let layers = slots[slot.key] else { return nil }
            let presented = layers.preview.presentation()
            let shown = presented ?? layers.preview
            return StripSlotShift.restingPoint(shown.convert(point, from: shown.superlayer),
                                               offsetY: presented == nil ? layers.displayedOffsetY : 0,
                                               projection: layers.displayedProjection)
        }
    }
}

extension SlotLayers {
    fileprivate var displayedProjection: StripProjection {
        guard let projection else { return .identity }
        if let shown = projection.presentation() { return StripProjection(shown.transform) }
        let first = projection.firstKeyframe("transform") as? NSValue
        return StripProjection(first?.caTransform3DValue ?? projection.transform)
    }

    fileprivate var displayedOffsetY: CGFloat {
        let first = (preview.firstKeyframe("position.y") as? NSNumber)?.doubleValue
        return (preview.presentation()?.position.y ?? first ?? preview.position.y) - preview.position.y
    }

    fileprivate var displayedDecorationScale: CGFloat {
        // transform.scale also scales Z, so affineTransform() returns identity mid-shift.
        // This group only scales uniformly; resume at its displayed X scale.
        if let shown = title.presentation() { return shown.transform.m11 }
        return (title.firstKeyframe("transform.scale") as? NSNumber)?.doubleValue ?? title.transform.m11
    }

    fileprivate func displayedLetter(after time: TimeInterval) -> StripLetterMotion.State? {
        guard let letter else { return nil }
        guard let shown = letter.layer.presentation() else { return letter.motion.sample(at: 0) }
        var state = letter.motion.sample(at: time)
        state.offset = -shown.position.y
        return state
    }
}

extension CALayer {
    fileprivate func firstKeyframe(_ keyPath: String) -> Any? {
        (animation(forKey: keyPath) as? CAKeyframeAnimation)?.values?.first
    }
}

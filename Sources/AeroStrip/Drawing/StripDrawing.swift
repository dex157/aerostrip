import AppKit
import StripCore

/// Constants shared by the parts of a card.
enum CardStyle {
    static let shadowOpacity: Float = 0.36
    static let dropFadeDuration: TimeInterval = 0.20
    static let decorationFadeDuration: TimeInterval = 0.175
}

/// One drawing pass. It builds the cards' layers from an update and from what is displayed, and collects the
/// animations, so that all of them can start at the same moment.
struct StripDrawing {
    /// A card's content and its motion.
    struct Card {
        let slot: StripSlotLayout
        let images: CardImages
        let motion: StripCardMotion
        let item: CALayer
        let fills: [WindowID: CALayer]

        var geometry: StripSlotGeometry { slot.geometry }
    }

    let style: StripStyle
    let panel: StripPanelGeometry
    let scale: CGFloat

    private let now: CFTimeInterval
    private let previous: [String: SlotLayers]
    private let images: [CardImages]
    private let snapshots: WindowSnapshots

    private(set) var drawn: DrawnStrip
    private var dropLayers: [CALayer] = []
    private var pending: [(layer: CALayer, animation: CAKeyframeAnimation)] = []

    private var layout: StripLayout { drawn.layout }
    private var size: CGSize { panel.frameAppKit.size }

    init(_ update: StripUpdate, in panel: StripPanelGeometry, style: StripStyle, scale: CGFloat, previous: DrawnStrip,
         now: CFTimeInterval, icons: AppIconCache, snapshots: WindowSnapshots) {
        images = update.layout.slots.map {
            CardImages($0, style: style, scale: scale * panel.imageScale, maximumLetterWidth: panel.maximumLetterWidth, cache: icons)
        }
        let motion = StripMotion(update, decorations: images.map(\.decorations), in: panel, previous: previous.motion, at: now)
        drawn = DrawnStrip(motion: motion, style: style, scale: scale, isComplete: images.allSatisfy(\.isComplete))
        self.previous = previous.slots
        self.panel = panel
        self.style = style
        self.scale = scale
        self.now = now
        self.snapshots = snapshots
    }

    /// The finished cards, with every icon above every preview.
    var cardLayers: [CALayer] {
        let slots = layout.slots.compactMap { drawn.slots[$0.key] }
        return slots.map(\.preview) + slots.map(\.foreground)
    }

    mutating func drawCards() {
        for (slot, (images, motion)) in zip(layout.slots, zip(images, drawn.motion.cards)) {
            var layers = SlotLayers(reusing: previous[slot.key], size: size)
            let card = drawCard(slot, images: images, motion: motion, layers: &layers)
            addDecorationGroups(card, layers: layers)
            addIcons(card, layers: layers)
            addLetter(card, layers: &layers)
            if motion.drops { dropLayers = [card.item] + layers.decorations }
            drawn.slots[slot.key] = layers
        }
    }

    // MARK: Cards

    private mutating func drawCard(_ slot: StripSlotLayout, images: CardImages, motion: StripCardMotion,
                                   layers: inout SlotLayers) -> Card {
        let geometry = slot.geometry
        let item = CALayer()
        item.anchorPoint = .zero
        item.bounds = CGRect(origin: .zero, size: geometry.itemSize)
        item.position = .zero
        item.transform = geometry.homography.caTransform3D
        // Keep the gaps between screenshots on the card, but let icon corners expose the desktop.
        if style.snapshotsEnabled { item.backgroundColor = NSColor(white: 0.06, alpha: 0.16).cgColor }
        var fills: [WindowID: CALayer] = [:]
        for window in slot.windows {
            let content: CALayer
            if style.snapshotsEnabled {
                let thumbnail = ThumbnailLayer(window, contentsScale: scale)
                thumbnail.show(snapshots.thumbnailImage(for: window.id, matching: window.frameAX.size))
                drawn.thumbnails[window.id] = thumbnail
                content = thumbnail.layer
            } else {
                content = makeWindowOutline(window, contentsScale: scale)
                fills[window.id] = content
            }
            item.addSublayer(makeWindowLayer(window, content: content, clippedTo: item.bounds,
                                             cornerRadius: style.snapshotsEnabled ? ThumbnailLayer.cornerRadius : outlineCornerRadius))
        }

        let restingY = layers.preview.position.y
        play(motion.offsetY, on: layers.preview, "position.y") { NSNumber(value: restingY + $0) }
        if motion.projection.moves {
            let projection = CATransformLayer()
            projection.anchorPoint = .zero
            projection.bounds = layers.preview.bounds
            projection.addSublayer(item)
            layers.preview.addSublayer(projection)
            layers.projection = projection
            play(motion.projection, on: projection, "transform") { NSValue(caTransform3D: $0.caTransform3D) }
        } else {
            layers.preview.addSublayer(item)
        }
        return Card(slot: slot, images: images, motion: motion, item: item, fills: fills)
    }

    private mutating func addDecorationGroups(_ card: Card, layers: SlotLayers) {
        let decorationScale = card.motion.decorationScale
        layers.preview.addSublayer(layers.title)
        layers.foreground.addSublayer(layers.icons)
        // Lay out in the decoration group's own coordinates. Its uniform scale changes the
        // lettering, icon pixels, row spacing and shadows together while the card changes rank.
        for group in layers.decorations {
            group.anchorPoint = .zero
            group.bounds = layers.preview.bounds
            group.setAffineTransform(CGAffineTransform(scaleX: decorationScale.resting, y: decorationScale.resting))
            group.allowsGroupOpacity = true
            play(decorationScale, on: group, "transform.scale") { NSNumber(value: $0) }
        }
    }

    // MARK: Animations

    /// Puts the layer at the end of the track and queues the way there.
    mutating func play(_ track: StripTrack<CGPoint>, on layer: CALayer) {
        layer.position = track.resting
        play(track, on: layer, "position") { NSValue(point: $0) }
    }

    /// Queues the movement of a layer that is already in its resting state.
    mutating func play<Value: Equatable>(_ track: StripTrack<Value>, on layer: CALayer, _ keyPath: String, _ value: (Value) -> NSValue) {
        guard track.moves, let duration = track.times.last, duration > 0 else { return }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = track.moving.map(value)
        animation.keyTimes = track.times.map { NSNumber(value: $0 / duration) }
        animation.duration = duration
        animation.calculationMode = .linear
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        pending.append((layer, animation))
    }

    /// Starts everything at once and returns when the last movement ends.
    mutating func startAnimations(at published: CFTimeInterval) -> CFTimeInterval? {
        drawn.motion.publish(at: published)
        let start = drawn.motion.start, dropStart = drawn.motion.dropStart
        if let dropStart, published < dropStart + CardStyle.dropFadeDuration {
            fadeIn(dropLayers, from: dropStart, duration: CardStyle.dropFadeDuration, timing: CAMediaTimingFunction(name: .easeInEaseOut))
        }
        fadeInDecorations(ofNewCardsFrom: dropStart ?? now)
        for (layer, animation) in pending {
            animation.beginTime = layer.convertTime(start, from: nil)
            layer.add(animation, forKey: animation.keyPath)
        }
        for layers in drawn.slots.values {
            layers.preview.animation(forKey: "position.y").map { layers.foreground.add($0, forKey: "position.y") }
        }
        return pending.map { start + $0.animation.duration }.max()
    }

    /// The decorations of a dropping card fade in with the card itself.
    private mutating func fadeInDecorations(ofNewCardsFrom start: CFTimeInterval) {
        guard style.animations else { return }
        for (slot, card) in zip(layout.slots, drawn.motion.cards) where !card.drops {
            let fadeStart: CFTimeInterval
            if let previous = previous[slot.key] {
                // The layers are new after every pass. Continue fading from the original start time.
                guard let running = previous.fadeStart, now < running + CardStyle.decorationFadeDuration else { continue }
                fadeStart = running
            } else {
                fadeStart = start
            }
            fadeIn(drawn.slots[slot.key]?.decorations ?? [], from: fadeStart, duration: CardStyle.decorationFadeDuration,
                   timing: CAMediaTimingFunction(controlPoints: 0.55, 0, 0.8, 0.45))
            drawn.slots[slot.key]?.fadeStart = fadeStart
        }
    }

    private func fadeIn(_ layers: [CALayer], from start: CFTimeInterval, duration: TimeInterval, timing: CAMediaTimingFunction) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        fade.timingFunction = timing
        for layer in layers {
            fade.beginTime = layer.convertTime(start, from: nil)
            layer.add(fade, forKey: "opacity")
        }
    }
}

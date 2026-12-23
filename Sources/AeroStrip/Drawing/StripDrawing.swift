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
        let content: CardContent
        let letter: BadgeImage?
        let motion: StripCardMotion

        var slot: StripSlotLayout { motion.slot }
    }

    let style: StripStyle
    let panel: StripPanelGeometry
    let scale: CGFloat

    private let now: CFTimeInterval
    private let previous: [String: SlotLayers]
    private let cards: [Card]

    private(set) var drawn: DrawnStrip
    private var dropLayers: [CALayer] = []
    private var pending: [(layer: CALayer, animation: CAKeyframeAnimation)] = []

    private var size: CGSize { panel.frameAppKit.size }

    init(_ update: StripUpdate, in panel: StripPanelGeometry, style: StripStyle, scale: CGFloat, previous: DrawnStrip,
         now: CFTimeInterval, icons: AppIconCache, snapshots: WindowSnapshots) {
        let imageScale = scale * panel.imageScale
        let images = update.layout.slots.map { slot in
            let content = style.snapshotsEnabled
                ? CardContent.snapshots(slot, from: snapshots, badges: style.badges, scale: imageScale, cache: icons)
                : CardContent.icons(slot, badges: style.badges, scale: imageScale, cache: icons)
            let letter = slot.key.isEmpty ? nil : BadgeImage.letter(slot.key, scale: imageScale, maxWidth: panel.maximumLetterWidth)
            return (content: content, letter: letter)
        }
        let motion = StripMotion(update, decorations: images.map { $0.content.decorations(letter: $0.letter) }, in: panel,
                                 previous: previous.motion, at: now)
        cards = zip(images, motion.cards).map { Card(content: $0.content, letter: $0.letter, motion: $1) }
        drawn = DrawnStrip(motion: motion, style: style, scale: scale, isComplete: images.allSatisfy(\.content.isComplete))
        self.previous = previous.slots
        self.panel = panel
        self.style = style
        self.scale = scale
        self.now = now
    }

    /// The finished cards, with every icon above every preview.
    var cardLayers: [CALayer] {
        let slots = cards.compactMap { drawn.slots[$0.slot.key] }
        return slots.map(\.preview) + slots.map(\.foreground)
    }

    mutating func drawCards() {
        for card in cards {
            var layers = SlotLayers(reusing: previous[card.slot.key], size: size)
            let item = drawCard(card, layers: &layers)
            addDecorationGroups(card, layers: layers)
            addIcons(card, layers: layers)
            addLetter(card, layers: &layers)
            if card.motion.drops { dropLayers = [item] + layers.decorations }
            drawn.slots[card.slot.key] = layers
        }
    }

    // MARK: Cards

    /// Returns the layer with the card's background and windows.
    private mutating func drawCard(_ card: Card, layers: inout SlotLayers) -> CALayer {
        let geometry = card.slot.geometry, motion = card.motion
        let item = CALayer()
        item.anchorPoint = .zero
        item.bounds = CGRect(origin: .zero, size: geometry.itemSize)
        item.position = .zero
        item.transform = geometry.homography.caTransform3D
        item.backgroundColor = card.content.background
        item.sublayers = drawWindows(of: card, clippedTo: item.bounds)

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
        return item
    }

    private mutating func drawWindows(of card: Card, clippedTo bounds: CGRect) -> [CALayer] {
        switch card.content.windows {
        case .thumbnails(let images):
            return card.slot.windows.map { window in
                let thumbnail = ThumbnailLayer(window, contentsScale: scale)
                thumbnail.show(images[window.id])
                drawn.thumbnails[window.id] = thumbnail
                return makeWindowLayer(window, content: thumbnail.layer, clippedTo: bounds, cornerRadius: ThumbnailLayer.cornerRadius)
            }
        case .outlines(let groups):
            var fills: [WindowID: WindowFill] = [:]
            for case let (group, row?) in zip(groups, card.motion.rows) {
                fills.merge(group.fills(behind: row, on: card.slot.geometry, scale: scale)) { first, _ in first }
            }
            return card.slot.windows.map { window in
                makeWindowLayer(window, content: makeWindowOutline(window, fill: fills[window.id], contentsScale: scale),
                                clippedTo: bounds, cornerRadius: outlineCornerRadius)
            }
        }
    }

    private mutating func addDecorationGroups(_ card: Card, layers: SlotLayers) {
        let decorationScale = card.motion.decorationScale
        layers.preview.addSublayer(layers.letterGroup)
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

    /// Starts everything at once and returns when the motion ends, or nil when there is none.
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
        // The shift counts even when every card left in the strip is still: the one that left was in motion too.
        let shiftEnd = drawn.motion.remainingShift(at: start).map { start + $0 }
        return (pending.map { start + $0.animation.duration } + [shiftEnd].compactMap { $0 }).max()
    }

    /// The decorations of a dropping card fade in with the card itself.
    private mutating func fadeInDecorations(ofNewCardsFrom start: CFTimeInterval) {
        guard style.animations else { return }
        for card in cards where !card.motion.drops {
            let key = card.slot.key, fadeStart: CFTimeInterval
            if let previous = previous[key] {
                // The layers are new after every pass. Continue fading from the original start time.
                guard let running = previous.fadeStart, now < running + CardStyle.decorationFadeDuration else { continue }
                fadeStart = running
            } else {
                fadeStart = start
            }
            fadeIn(drawn.slots[key]?.decorations ?? [], from: fadeStart, duration: CardStyle.decorationFadeDuration,
                   timing: CAMediaTimingFunction(controlPoints: 0.55, 0, 0.8, 0.45))
            drawn.slots[key]?.fadeStart = fadeStart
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

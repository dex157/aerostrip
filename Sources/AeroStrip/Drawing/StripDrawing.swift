import AppKit
import StripCore

/// Constants shared by the parts of a card.
enum CardStyle {
    static let shadowOpacity: Float = 0.36
    static let decorationEdgeInset: CGFloat = 4
    static let dropFadeDuration: TimeInterval = 0.20
    static let decorationFadeDuration: TimeInterval = 0.175
}

/// One drawing pass. It builds the cards' layers from an update and from what is displayed, and collects the
/// animations, so that all of them can start at the same moment.
struct StripDrawing {
    /// A frame of an icon or a badge in panel coordinates, with the card it belongs to.
    typealias SlotIcon = (slot: Int, frame: CGRect)

    /// A card's content and the poses it goes through.
    struct Card {
        let index: Int
        let slot: StripSlotLayout
        let displayed: DisplayedSlot?
        let poses: StripCardPoses
        let item: CALayer
        let fills: [WindowID: CALayer]
        let drops: Bool

        var geometry: StripSlotGeometry { slot.geometry }
    }

    let style: StripStyle
    let displayed: [String: DisplayedSlot]
    let previousLetterStart: CFTimeInterval
    let now: CFTimeInterval
    let icons: AppIconCache
    let timeline: StripShiftTimeline
    let canMove: Bool
    let panel: StripPanelGeometry
    let scale: CGFloat
    let rasterScale: CGFloat
    let decorationScale: CGFloat

    private let update: StripUpdate
    private let snapshots: WindowSnapshots
    private let previousShift: StripShiftPlayback?
    private let dropInKey: String?

    var drawn: DrawnStrip
    /// Icon frames at each sample, and at rest in the last element. Decorations are compared in panel coordinates:
    /// a neighboring wrapper can have a different vertical offset at the same instant in the strip shift.
    var iconFrames: [[SlotIcon]]
    var labels: [Label] = []
    private var dropLayers: [CALayer] = []
    private var pending: [(layer: CALayer, animation: CAKeyframeAnimation)] = []

    var layout: StripLayout { update.layout }
    /// The part of the panel for icons and letters.
    var decorationArea: ClosedRange<CGFloat> { panel.visibleArea(clearance: CardStyle.decorationEdgeInset) }
    private var size: CGSize { panel.frameAppKit.size }

    init(_ update: StripUpdate, in panel: StripPanelGeometry, style: StripStyle, scale: CGFloat, previous: DrawnStrip,
         displayed: [String: DisplayedSlot], now: CFTimeInterval, icons: AppIconCache, snapshots: WindowSnapshots) {
        let layout = update.layout
        canMove = style.movesCards && previous.layout.sharesPanel(with: layout)
        let shift = canMove
            ? StripShiftPlayback(plan: update.shiftPlan, now: now, previous: previous.shift, from: previous.layout, to: layout) : nil
        timeline = StripShiftTimeline(shift, now: now)
        drawn = DrawnStrip(presentation: update.presentation, style: style, scale: scale, isComplete: true, shift: shift)
        iconFrames = Array(repeating: [], count: timeline.times.count + 1)
        dropInKey = canMove ? update.dropInKey : nil
        previousShift = previous.shift
        previousLetterStart = previous.letterStart
        let baseScale = max(1.12, layout.sizeScale)
        rasterScale = scale * baseScale
        // Keep the 20 pt workspace label below 40% of the card height on compact strips.
        decorationScale = min(baseScale, layout.sizeScale * 2.5)
        self.update = update
        self.panel = panel
        self.style = style
        self.scale = scale
        self.displayed = displayed
        self.now = now
        self.icons = icons
        self.snapshots = snapshots
    }

    /// The finished cards, with every icon above every preview.
    var cardLayers: [CALayer] {
        let slots = layout.slots.compactMap { drawn.slots[$0.key] }
        return slots.map(\.preview) + slots.map(\.foreground)
    }

    mutating func drawCards() {
        for (index, slot) in layout.slots.enumerated() {
            var layers = SlotLayers(reusing: displayed[slot.key]?.layers, size: size)
            let card = drawCard(slot, at: index, layers: &layers)
            addDecorationGroups(card, layers: layers)
            addIcons(card, layers: &layers)
            addLabel(card, layers: layers)
            if card.drops { dropLayers = [card.item] + layers.decorations }
            drawn.slots[slot.key] = layers
        }
        placeLetters()
    }

    // MARK: Cards

    private mutating func drawCard(_ slot: StripSlotLayout, at index: Int, layers: inout SlotLayers) -> Card {
        let geometry = slot.geometry
        let displayed = displayed[slot.key]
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

        let plan = timeline.plan
        let drops = index == 0 && plan?.drops == true
        layers.shift = plan.flatMap { shift(of: slot, at: index, from: displayed, drops: drops, plan: $0) }
        let poses = StripCardPoses(slot, at: index, timeline: timeline, shift: layers.shift,
                                   startScale: timeline.resumed ? displayed?.layers.initialScale : displayed?.decorationScale)
        layers.initialScale = poses.startScale
        if poses.moving.isEmpty {
            layers.preview.addSublayer(item)
        } else {
            let restingY = layers.preview.position.y
            animate(layers.preview, "position.y", poses.moving.map { NSNumber(value: restingY + $0.offsetY) })
            let projection = CATransformLayer()
            projection.anchorPoint = .zero
            projection.bounds = layers.preview.bounds
            projection.addSublayer(item)
            layers.preview.addSublayer(projection)
            layers.projection = projection
            animate(projection, "transform", poses.moving.map { NSValue(caTransform3D: $0.projection.caTransform3D) })
        }
        return Card(index: index, slot: slot, displayed: displayed, poses: poses, item: item, fills: fills, drops: drops)
    }

    private func shift(of slot: StripSlotLayout, at index: Int, from displayed: DisplayedSlot?, drops: Bool,
                       plan: StripShiftPlan) -> StripSlotShift? {
        guard timeline.resumed else {
            return StripSlotShift(slot: slot.geometry, fromCenterY: slot.centerY + plan.offset(at: 0, index: index),
                                  previousSlot: drops ? nil : displayed?.geometry,
                                  previousProjection: update.origins[slot.key]?.projection ?? .identity)
        }
        guard let displayed, displayed.geometry != slot.geometry else { return displayed?.layers.shift }
        return StripSlotShift(retargeting: displayed.geometry, displayedProjection: displayed.projection, to: slot.geometry,
                              at: timeline.elapsed, plan: plan)
    }

    private mutating func addDecorationGroups(_ card: Card, layers: SlotLayers) {
        let poses = card.poses, resting = poses.resting.decorationScale
        layers.preview.addSublayer(layers.title)
        layers.foreground.addSublayer(layers.icons)
        // Lay out in the decoration group's own coordinates. Its uniform scale changes the
        // lettering, icon pixels, row spacing and shadows together while the card changes rank.
        for group in layers.decorations {
            group.anchorPoint = .zero
            group.bounds = layers.preview.bounds
            group.setAffineTransform(CGAffineTransform(scaleX: resting, y: resting))
            group.allowsGroupOpacity = true
            if poses.startScale != resting {
                animate(group, "transform.scale", poses.moving.map { NSNumber(value: $0.decorationScale) })
            }
        }
    }

    // MARK: Animations

    /// Queues an animation over the rest of the shift, or over `delays` when they are given.
    mutating func animate(_ layer: CALayer, _ keyPath: String, _ values: [NSValue], delays: [TimeInterval]? = nil) {
        guard !values.isEmpty else { return }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        if let delays, let duration = delays.last, duration > 0 {
            animation.keyTimes = delays.map { NSNumber(value: $0 / duration) }
            animation.duration = duration
        } else {
            animation.duration = timeline.duration
        }
        animation.calculationMode = .linear
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        pending.append((layer, animation))
    }

    /// Starts everything at once and returns when the last movement ends.
    mutating func startAnimations(at published: CFTimeInterval) -> CFTimeInterval? {
        let drops = timeline.plan?.drops == true
        let inheritedDrop = drops && (dropInKey == nil || update.origins.values.contains { $0.velocity != 0 })
        let start = drawn.shift?.publish(at: published, sampledAt: now, previous: previousShift, inheritedDrop: inheritedDrop) ?? now
        drawn.letterStart = start
        let shiftStart = drawn.shift?.start ?? now
        if drops, published < shiftStart + CardStyle.dropFadeDuration {
            fadeIn(dropLayers, from: shiftStart, duration: CardStyle.dropFadeDuration,
                   timing: CAMediaTimingFunction(name: .easeInEaseOut))
        }
        fadeInDecorations(ofNewCardsFrom: dropInKey != nil && drops ? shiftStart : now)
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
        for (index, slot) in layout.slots.enumerated() where index > 0 || timeline.plan?.drops != true {
            let fadeStart: CFTimeInterval
            if let displayed = displayed[slot.key] {
                // The layers are new after every pass. Continue fading from the original start time.
                guard let running = displayed.layers.fadeStart, now < running + CardStyle.decorationFadeDuration else { continue }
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

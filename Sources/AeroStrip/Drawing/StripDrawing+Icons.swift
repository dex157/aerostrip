import AppKit
import StripCore

extension StripDrawing {
    mutating func addIcons(_ card: Card, layers: SlotLayers) {
        for (images, row) in zip(card.images.rows, card.motion.rows) {
            guard let row else { continue }
            if case .centered(let windows) = images.place { fillWindows(windows, with: images.icons, in: row, on: card) }
            for (index, (image, icon)) in zip(images.icons, row.icons).enumerated() {
                let layer = CALayer()
                layer.bounds = CGRect(x: 0, y: 0, width: icon.side, height: icon.side)
                layer.contents = image.artwork?.mark ?? image.icon.bitmap
                layer.contentsGravity = .resizeAspect
                layer.contentsScale = scale
                layer.zPosition = CGFloat(images.icons.count - index)
                layer.shadowOpacity = image.artwork?.isNearWhite == true ? 0 : CardStyle.shadowOpacity
                layer.shadowRadius = 3 * row.scale
                layer.shadowOffset = CGSize(width: 0, height: -row.scale)
                layers.icons.addSublayer(layer)
                play(icon.center, on: layer)
                if let badge = image.badge, let motion = icon.badge { addBadge(badge, motion, scale: row.badgeScale, card, layers: layers) }
            }
        }
    }

    private mutating func addBadge(_ badge: BadgeImage, _ motion: StripIconRow.Badge, scale badgeScale: CGFloat, _ card: Card,
                                   layers: SlotLayers) {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: badge.size.width * badgeScale, height: badge.size.height * badgeScale)
        layer.contents = badge.image
        layer.contentsScale = scale
        layer.zPosition = CGFloat(card.slot.windows.count + 1)
        layer.shadowOpacity = CardStyle.shadowOpacity
        layer.shadowRadius = 1.5 * badgeScale
        layer.shadowOffset = .zero
        layers.icons.addSublayer(layer)
        play(motion.center, on: layer)
        play(motion.shrink, on: layer, "transform.scale") { NSNumber(value: $0) }
    }

    /// One continuous backdrop for the whole accordion, including its exposed edges.
    private func fillWindows(_ windows: [StripWindowLayout], with icons: [CardImages.Icon], in row: StripIconRow, on card: Card) {
        let colors = icons.map { $0.artwork?.background ?? ThumbnailLayer.placeholder }
        guard let color = colors.first, let first = windows.first else { return }
        for window in windows { card.fills[window.id]?.backgroundColor = color }
        guard colors.contains(where: { $0 != color }) else { return }

        let area = windows.reduce(CGRect.null) { $0.union($1.itemRect) }
        let step = area.width * row.step(on: card.geometry) / max(1, first.hitRect.width)
        guard let image = makeAccordionBackdrop(area, colors: colors, splits: row.boundaries(on: card.geometry), step: step, scale: scale)
        else { return }
        for window in windows {
            let rect = window.itemRect
            card.fills[window.id]?.contents = image
            card.fills[window.id]?.contentsRect = CGRect(x: (rect.minX - area.minX) / area.width, y: (area.maxY - rect.maxY) / area.height,
                                                         width: rect.width / area.width, height: rect.height / area.height)
        }
    }
}

/// The colors of neighboring apps meet along slanted lines at `splits`.
private func makeAccordionBackdrop(_ area: CGRect, colors: [CGColor], splits: [CGFloat], step: CGFloat, scale: CGFloat) -> CGImage? {
    guard !area.isEmpty, let context = makeBitmap(width: Int(ceil(area.width * scale)), height: Int(ceil(area.height * scale)))
    else { return nil }
    context.scaleBy(x: CGFloat(context.width) / area.width, y: CGFloat(context.height) / area.height)
    context.translateBy(x: -area.minX, y: -area.minY)
    context.setFillColor(colors[0])
    context.fill(area)
    func polygon(_ points: [CGPoint], _ color: CGColor) {
        context.setFillColor(color)
        context.addLines(between: points)
        context.fillPath()
    }
    let skew = min(0.23 * step, area.height * 0.12)
    for (split, (before, after)) in zip(splits, zip(colors, colors.dropFirst())) where before != after {
        let top = CGPoint(x: split + skew, y: area.maxY)
        let bottom = CGPoint(x: split - skew, y: area.minY)
        polygon([bottom, top, CGPoint(x: area.maxX, y: area.maxY), CGPoint(x: area.maxX, y: area.minY)], after)
        // The two translucent triangles form a bevel.
        context.setAlpha(0.45)
        polygon([bottom, top, CGPoint(x: split - skew * 0.3, y: area.maxY)], after)
        polygon([bottom, top, CGPoint(x: split + skew * 0.3, y: area.minY)], before)
        context.setAlpha(1)
    }
    return context.makeImage()
}

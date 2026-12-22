import AppKit
import StripCore

extension StripDrawing {
    mutating func addIcons(_ card: Card, layers: inout SlotLayers) {
        let area = decorationArea
        guard !style.snapshotsEnabled else {
            let icons = loadIcons(for: Array(card.slot.applicationPIDsInDesktopOrder.prefix(4)))
            let badges = icons.map(badge)
            // Continue the spacing the icons are displayed with, unless the card drops in anew.
            let previous = canMove && (!card.drops || timeline.resumed) ? card.displayed?.layers.iconSpacing : nil
            guard let row = StripIconRow.corner(badgeWidths: badges.map { $0?.size.width }, onLeft: layout.onLeft, poses: card.poses,
                                                scale: decorationScale, area: area, timeline: timeline, previous: previous,
                                                after: now - previousLetterStart) else { return }
            layers.iconSpacing = row.spacing
            place(icons, badges: badges, in: row, on: card, layers: layers)
            return
        }
        let windows = card.slot.windowsInDesktopOrder
        var badged: Set<URL> = []
        for group in windowIconGroups(windows.map(\.frameAX)).map({ $0.map { windows[$0] } }) {
            let icons = loadIcons(for: group.map(\.pid))
            // An app's badge appears once per card.
            let badges = icons.map { icon in
                icon.applicationURL.map { badged.insert($0).inserted } == true ? badge(for: icon) : nil
            }
            let proportion = icons.contains { $0.artwork == nil } ? 1 : StripIconRow.markProportion
            let row = StripIconRow.centered(on: group, of: card.geometry, badgeWidths: badges.map { $0?.size.width }, poses: card.poses,
                                            scale: decorationScale, proportion: proportion, area: area)
            fillWindows(group, with: icons, in: row, on: card)
            place(icons, badges: badges, in: row, on: card, layers: layers)
        }
    }

    private mutating func loadIcons(for pids: [ProcessID]) -> [AppIcon] {
        let loaded = pids.compactMap { icons.icon(for: $0, scale: rasterScale, framed: !style.snapshotsEnabled) }
        if loaded.count != pids.count || loaded.contains(where: { $0.scale != rasterScale }) { drawn.isComplete = false }
        return loaded
    }

    private func badge(for icon: AppIcon) -> BadgeImage? {
        icon.applicationURL.flatMap { style.badges[$0.standardizedFileURL.path] }.flatMap { .dockBadge($0, scale: rasterScale) }
    }

    // MARK: Layers

    private mutating func place(_ icons: [AppIcon], badges: [BadgeImage?], in row: StripIconRow, on card: Card, layers: SlotLayers) {
        for (index, icon) in icons.enumerated() {
            // The cache can return a framed icon when a plain one cannot be drawn.
            let artwork = style.snapshotsEnabled ? nil : icon.artwork
            let side = artwork == nil ? row.iconSide : row.iconSide * StripIconRow.markProportion
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.contents = artwork?.mark ?? icon.bitmap
            layer.contentsGravity = .resizeAspect
            layer.contentsScale = scale
            layer.zPosition = CGFloat(icons.count - index)
            layer.shadowOpacity = artwork?.isNearWhite == true ? 0 : CardStyle.shadowOpacity
            layer.shadowRadius = 3 * row.scale
            layer.shadowOffset = CGSize(width: 0, height: -row.scale)
            layers.icons.addSublayer(layer)
            let ink = artwork == nil ? icon.visibleUnitRect.applying(CGAffineTransform(scaleX: side, y: side)) : layer.bounds
            place(layer, ink: ink, along: row.iconPath(index), times: row.times, on: card)

            guard let badge = badges[index] else { continue }
            let badgeSize = CGSize(width: badge.size.width * row.badgeScale, height: badge.size.height * row.badgeScale)
            let badgeLayer = CALayer()
            badgeLayer.bounds = CGRect(origin: .zero, size: badgeSize)
            badgeLayer.contents = badge.image
            badgeLayer.contentsScale = scale
            badgeLayer.zPosition = CGFloat(card.slot.windows.count + 1)
            badgeLayer.shadowOpacity = CardStyle.shadowOpacity
            badgeLayer.shadowRadius = 1.5 * row.badgeScale
            badgeLayer.shadowOffset = .zero
            layers.icons.addSublayer(badgeLayer)
            place(badgeLayer, ink: badge.ink(in: badgeSize), along: row.badgePath(index, size: badgeSize), times: row.times, on: card)
            if let shrink = row.badgeShrink {
                animate(badgeLayer, "transform.scale", shrink.map { NSNumber(value: $0) }, delays: row.times)
            }
        }
    }

    private mutating func place(_ layer: CALayer, ink: CGRect, along path: StripIconRow.Path, times: [TimeInterval]?, on card: Card) {
        layer.position = path.resting
        animate(layer, "position", path.spaced.map(NSValue.init(point:)), delays: times)
        // Reserve the destination immediately so the letter moves ahead of the widening row.
        guard !ink.isEmpty else { return }
        for (i, (pose, point)) in zip(card.poses.all, path.all).enumerated() {
            let frame = ink.offsetBy(dx: point.x - layer.bounds.midX, dy: point.y - layer.bounds.midY)
            iconFrames[i].append((card.index, pose.panelFrame(of: frame)))
        }
    }

    /// One continuous backdrop for the whole accordion, including its exposed edges.
    private func fillWindows(_ windows: [StripWindowLayout], with icons: [AppIcon], in row: StripIconRow, on card: Card) {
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

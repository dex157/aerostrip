import AppKit
import StripCore

extension StripDrawing {
    mutating func addIcons(_ card: Card, layers: inout SlotLayers) {
        for (content, row) in zip(card.content.rows, card.motion.rows) {
            guard let row else { continue }
            for (index, (icon, motion)) in zip(content.icons, row.icons).enumerated() {
                let layer = CALayer()
                layer.bounds = CGRect(x: 0, y: 0, width: motion.side, height: motion.side)
                layer.contents = icon.image
                layer.contentsGravity = .resizeAspect
                layer.contentsScale = scale
                layer.zPosition = CGFloat(content.icons.count - index)
                layer.shadowOpacity = icon.castsShadow ? CardStyle.shadowOpacity : 0
                layer.shadowRadius = 3 * row.scale
                layer.shadowOffset = CGSize(width: 0, height: -row.scale)
                layers.icons.addSublayer(layer)
                layers.apps.append((icon.pid, layer))
                play(motion.center, on: layer)
                if let badge = icon.badge, let motion = motion.badge {
                    addBadge(badge, motion, scale: row.badgeScale, card, layers: layers)
                }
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
}

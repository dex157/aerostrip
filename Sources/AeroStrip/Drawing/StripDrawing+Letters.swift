import AppKit
import StripCore

extension StripDrawing {
    /// A stage letter and the corner of the card it follows.
    struct Label {
        let slot: Int
        let corner: CALayer
        let layer: CALayer
        /// The poses at each sample, and at rest in the last element.
        let poses: [StripLetterPose]
    }

    mutating func addLabel(_ card: Card, layers: SlotLayers) {
        let area = decorationArea
        let maxWidth = (area.upperBound - area.lowerBound) / decorationScale
        guard !card.slot.key.isEmpty, let badge = BadgeImage.label(card.slot.key, scale: rasterScale, maxWidth: maxWidth) else { return }
        let badgeSize = CGSize(width: badge.size.width * decorationScale, height: badge.size.height * decorationScale)
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: badgeSize)
        layer.contents = badge.image
        layer.contentsScale = scale
        layer.shadowOpacity = CardStyle.shadowOpacity
        layer.shadowRadius = 3 * decorationScale
        layer.shadowOffset = CGSize(width: 0, height: -decorationScale)
        let corner = CALayer()
        layers.title.addSublayer(corner)
        corner.addSublayer(layer)
        let ink = badge.ink(in: badgeSize).offsetBy(dx: -badgeSize.width / 2, dy: -badgeSize.height / 2)
        let poses = zip(card.poses.all, iconFrames).map { pose, icons in
            StripLetterPose(on: pose, ink: ink, iconScale: decorationScale, area: area,
                            own: icons.compactMap { $0.slot == card.index ? $0.frame : nil })
        }
        labels.append(Label(slot: card.index, corner: corner, layer: layer, poses: poses))
    }

    /// Moves each letter down its card only as far as the icons around it require.
    mutating func placeLetters() {
        let delays = timeline.delays
        for label in labels {
            let key = layout.slots[label.slot].key
            // Icon geometry constrains the letter. Opacity stays with the
            // existing decoration group so a rebuild cannot blink an icon.
            // The parent follows the projected corner. Only the child has inertia.
            let corners = label.poses.map(\.position)
            guard let resting = corners.last else { continue }
            label.corner.position = resting
            if corners.contains(where: { $0 != resting }) {
                animate(label.corner, "position", corners.dropLast().map(NSValue.init(point:)))
            }
            let limits = delays.indices.map { i -> StripLetterMotion.Limit in
                // The extra geometry sample is the model pose, not another tick.
                let frame = i == delays.count - 1 ? label.poses.count - 1 : i
                return label.poses[frame].limit(neighbors: iconFrames[frame].compactMap { $0.slot == label.slot ? nil : $0.frame })
            }
            let motion = StripLetterMotion(times: delays, limits: limits, previous: style.movesCards ? displayed[key]?.letter : nil)
            drawn.slots[key]?.letter = (label.layer, motion)
            label.layer.position.y = -limits[limits.count - 1].required
            guard motion.states.contains(where: { $0.offset != -label.layer.position.y }) else { continue }
            animate(label.layer, "position.y", motion.states.map { NSNumber(value: -$0.offset) }, delays: motion.times)
        }
    }
}

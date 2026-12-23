import AppKit
import StripCore

extension StripDrawing {
    /// Puts the stage letter on the corner of its card.
    mutating func addLetter(_ card: Card, layers: inout SlotLayers) {
        guard let badge = card.images.letter, let motion = card.motion.letter else { return }
        let iconScale = panel.iconScale
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: badge.size.width * iconScale, height: badge.size.height * iconScale)
        layer.contents = badge.image
        layer.contentsScale = scale
        layer.shadowOpacity = CardStyle.shadowOpacity
        layer.shadowRadius = 3 * iconScale
        layer.shadowOffset = CGSize(width: 0, height: -iconScale)
        let corner = CALayer()
        layers.title.addSublayer(corner)
        corner.addSublayer(layer)
        layers.letter = layer
        play(motion.corner, on: corner)
        layer.position.y = motion.slide.resting
        play(motion.slide, on: layer, "position.y") { NSNumber(value: $0) }
    }
}

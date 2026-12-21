import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import StripCore
import simd

extension MacOSWorkspaceVisualAdapter {
    // MARK: - Landing sway and decoration fades

    func fadeSlotDecorations(_ key: String, startingAt start: CFTimeInterval) {
        guard settings.stripAnimationsEnabled, let layers = slotLayers[key] else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = slotDecorationFadeDuration
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.8, 0.45)
        for group in layers.decorations {
            fade.beginTime = group.convertTime(start, from: nil)
            group.add(fade, forKey: "opacity")
        }
        slotDecorationFadeStarts[key] = start
    }

    private func landingIndex(for stage: String, slot: SlotQuad) -> Int {
        if let index = layout.slots.firstIndex(where: { $0.key == stage }) { return index }
        let localY = (slot.rightBottomY + slot.rightTopY) / 2 - layout.panelFrameAppKit.minY
        return layout.slots.firstIndex { localY > $0.centerY } ?? layout.slots.count
    }

    func animateStripLanding(_ key: String, landing: LandingSway) {
        guard CACurrentMediaTime() < landing.start + landing.motion.duration else { return }
        let landed = landingIndex(for: key, slot: landing.slot)
        let pendingInsertion = layout.slot(forKey: key) == nil
        for (index, card) in layout.slots.enumerated() {
            let distance = index - landed + (pendingInsertion && index >= landed ? 1 : 0)
            let stage = card.key
            let slot = card.geometry.screenQuad
            guard let layers = slotLayers[stage] else { continue }
            applyLanding(landing, distance: distance, width: slot.rightX - slot.leftX, to: layers.preview)
            layers.mirrorAnimation(forKey: landing.animationKey)
        }
    }

    private func applyLanding(_ landing: LandingSway, distance: Int, width: CGFloat, to layer: CALayer) {
        guard layer.animation(forKey: landing.animationKey) == nil else { return }
        let angles = landing.motion.angles(atDistance: distance)
        guard !angles.isEmpty else { return }
        let sway = CAKeyframeAnimation(keyPath: "transform")
        // Each pulse is relative to the same right edge. A second landing can overlap the first.
        sway.isAdditive = true
        sway.values = angles.map { angle in
            let projection = landing.motion.projection(angle: angle, width: width, sizeScale: layout.previewSizeScale)
            return NSValue(caTransform3D: projection.caTransform3D)
        }
        sway.calculationMode = .linear
        sway.beginTime = layer.convertTime(landing.start, from: nil)
        sway.duration = landing.motion.duration
        layer.add(sway, forKey: landing.animationKey)
    }

    func cancelPendingLanding(_ landing: LandingSway?) {
        guard let landing, landing.start > CACurrentMediaTime() else { return }
        for layers in slotLayers.values {
            for layer in layers.wrappers { layer.removeAnimation(forKey: landing.animationKey) }
        }
    }
}

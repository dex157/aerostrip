import QuartzCore

extension MacOSWorkspaceVisualAdapter {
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
}

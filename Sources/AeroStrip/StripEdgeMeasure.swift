import AppKit

extension MacOSWorkspaceVisualAdapter {
    /// Distance from the outermost stage letter or app icon to the panel edge on the screen side, at rest.
    /// Negative when a decoration sticks out of the panel. Nil while nothing is drawn.
    func decorationGapToScreenEdge(onLeft: Bool) -> CGFloat? {
        guard let panel, let root = panel.contentView?.layer else { return nil }
        let width = root.bounds.width
        var gap: CGFloat?
        for layers in slotLayers.values {
            for decoration in layers.decorations {
                for layer in [decoration] + (decoration.sublayers ?? []) where !layer.isHidden && layer.contents != nil {
                    let frame = layer.convert(layer.bounds, to: root)
                    guard !frame.isEmpty, frame.isFinite else { continue }
                    let distance = onLeft ? frame.minX : width - frame.maxX
                    gap = min(gap ?? distance, distance)
                }
            }
        }
        return gap
    }
}

private extension CGRect {
    var isFinite: Bool { origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite }
}

extension MacOSWorkspaceVisualAdapter {
    /// Moves every stage letter and app icon toward the screen center by `amount`, leaving the cards in place.
    /// Uses the containers' sublayer transform, which the strip animations never touch.
    func shiftDecorations(inward amount: CGFloat, onLeft: Bool) {
        let transform = CATransform3DMakeTranslation(onLeft ? amount : -amount, 0, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layers in slotLayers.values {
            layers.title.sublayerTransform = transform
            layers.icons.sublayerTransform = transform
        }
        CATransaction.commit()
    }
}

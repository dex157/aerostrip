import CoreGraphics

/// Perspective trapezoid of one card, in panel coordinates (Y up).
package struct StripSlotGeometry: Equatable, Sendable {
    package let index: Int
    package let onLeft: Bool
    package let decorationScale: CGFloat
    package let itemSize: CGSize
    package let panelQuad: StripQuad
    package let homography: PerspectiveHomography
    package let centerY: CGFloat
    let centerConvergence: CGFloat

    init(index: Int, count: Int, groupSize: CGSize, panelSize: CGSize, onLeft: Bool, metrics: StripMetrics, sizing: StripSlotSizing) {
        self.init(index: index, centerY: Self.centerY(index: index, count: count, panelHeight: panelSize.height, metrics: metrics, sizing: sizing),
                  scale: sizing.scale(at: index), groupSize: groupSize, panelSize: panelSize, onLeft: onLeft, metrics: metrics)
    }

    init(index: Int, centerY: CGFloat, scale: CGFloat, groupSize: CGSize, panelSize: CGSize, onLeft: Bool, metrics: StripMetrics) {
        let maxWidth = metrics.planeWidth / metrics.planeFitFactor
        let maxHeight = min(maxWidth * 0.95, metrics.cardHeight)
        let w = max(groupSize.width, 1)
        let h = max(groupSize.height, 1)
        let fit = min(maxWidth / w, maxHeight / h)
        let itemSize = CGSize(width: w * fit * scale, height: h * fit * scale)
        let outerX = onLeft ? metrics.outerInset : panelSize.width - metrics.outerInset
        let width = itemSize.width * metrics.foreshortening + metrics.projectedExtension * scale
        let innerX = onLeft ? outerX + width : outerX - width
        let convergence = w * fit * metrics.planeFitFactor / metrics.planeWidth * (1 - 1 / metrics.trapezoid)
        // A narrower card spans less of the perspective plane on its way toward the horizon.
        let centerConvergence = convergence * scale
        let farCenterY = centerY + (panelSize.height / 2 - centerY) * centerConvergence
        let outerHalf = itemSize.height / 2, innerHalf = outerHalf * (1 - convergence)
        let outer = (bottom: CGPoint(x: outerX, y: centerY - outerHalf), top: CGPoint(x: outerX, y: centerY + outerHalf))
        let inner = (bottom: CGPoint(x: innerX, y: farCenterY - innerHalf), top: CGPoint(x: innerX, y: farCenterY + innerHalf))
        let (left, right) = onLeft ? (outer, inner) : (inner, outer)

        self.index = index
        self.onLeft = onLeft
        self.itemSize = itemSize
        self.centerY = centerY
        self.centerConvergence = centerConvergence
        decorationScale = StripSlotSizing.decorationScale(forCardScale: scale)
        panelQuad = StripQuad(bottomLeft: left.bottom, bottomRight: right.bottom, topRight: right.top, topLeft: left.top)
        homography = PerspectiveHomography(width: itemSize.width, height: itemSize.height, quad: panelQuad)
    }

    private static func centerY(index: Int, count: Int, panelHeight: CGFloat, metrics: StripMetrics, sizing: StripSlotSizing) -> CGFloat {
        func height(_ n: Int) -> CGFloat { (0..<n).reduce(0) { $0 + metrics.slotPitch * sizing.scale(at: $1) } }
        let top = metrics.alignment == .center ? (panelHeight + height(count)) / 2 : height(count)
        let center = top - (height(index) + height(index + 1)) / 2
        return metrics.alignment == .top ? panelHeight - center : center
    }
}

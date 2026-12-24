import CoreGraphics

extension StripLayout {
    /// The outline of a card for a workspace without windows, when the panel point is above or below the cards. It is next to
    /// the first or the last of them. The gaps between the cards do not count: a card is easy to miss by that much.
    package func newCard(at point: CGPoint, in panel: StripPanelGeometry) -> StripQuad? {
        let size = panel.frameAppKit.size, metrics = panel.metrics, band = clickCaptureRect
        let isAbove = !slots.isEmpty && point.y > band.maxY
        let room = slots.isEmpty ? 0...size.height : isAbove ? band.maxY...max(band.maxY, size.height) : min(0, band.minY)...band.minY
        guard room.contains(point.y) else { return nil }

        let neighbor = isAbove ? slots.max { $0.centerY < $1.centerY } : slots.min { $0.centerY < $1.centerY }
        let index = neighbor?.geometry.index ?? 0, proportions = neighbor?.geometry.itemSize ?? panel.stripAreaAX.size
        func geometry(centerY: CGFloat, scale: CGFloat) -> StripSlotGeometry {
            StripSlotGeometry(index: index, centerY: centerY, scale: scale, groupSize: proportions, panelSize: size, onLeft: panel.onLeft,
                              metrics: metrics)
        }
        let spacing = metrics.slotPitch - metrics.cardHeight, available = room.upperBound - room.lowerBound - spacing
        let full = geometry(centerY: 0, scale: 1).itemSize.height
        let scale = min(StripSlotSizing(metrics, count: max(1, slots.count)).scale(at: index), available / full)
        // A smaller one is hard to see and to hit.
        guard scale >= StripSlotSizing.minimumScale * 0.8 else { return nil }
        let offset = spacing + full * scale / 2
        let centerY = slots.isEmpty ? size.height / 2 : isAbove ? room.lowerBound + offset : room.upperBound - offset
        let quad = geometry(centerY: centerY, scale: scale).panelQuad
        // The column is as wide as its widest card.
        let xs = quad.corners.map(\.x) + slots.flatMap { [$0.hitRect.minX, $0.hitRect.maxX] }
        guard let left = xs.min(), let right = xs.max(), (left...right).contains(point.x) else { return nil }
        return quad
    }
}

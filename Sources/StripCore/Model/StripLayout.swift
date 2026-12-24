import CoreGraphics

/// Move shared tile boundaries together so a narrow window can borrow room from
/// its neighbors. Overlapping windows can still share the same space.
package func fitWindowEdges(_ spans: [ClosedRange<CGFloat>], minimum: CGFloat) -> [ClosedRange<CGFloat>] {
    guard minimum > 0, spans.contains(where: { $0.upperBound - $0.lowerBound < minimum }) else { return spans }
    let edges = Set(spans.flatMap { [$0.lowerBound, $0.upperBound] }).sorted()
    guard let first = edges.first, let last = edges.last, last > first else { return spans }
    let starts = Dictionary(grouping: spans, by: \.lowerBound)
    let ends = Dictionary(grouping: spans, by: \.upperBound)
    // Reserve room from the left, retaining small gaps and accordion offsets.
    var lower = [first: CGFloat.zero]
    for (a, b) in zip(edges, edges.dropFirst()) {
        let start = ends[b]?.compactMap { lower[$0.lowerBound] }.max()
        lower[b] = max(lower[a]! + min(b - a, 2), start.map { $0 + minimum } ?? 0)
    }
    // If even equal tiles would not fit, shrink the minimum for all of them.
    let scale = min(1, (last - first) / lower[last]!)
    var placed = [last: last]
    for (a, b) in zip(edges, edges.dropFirst()).reversed() {
        let end = starts[a]?.compactMap { placed[$0.upperBound] }.min()
        let limit = min(placed[b]! - min(b - a, 2) * scale, end.map { $0 - minimum * scale } ?? last)
        placed[a] = max(first + lower[a]! * scale, min(a, limit))
    }
    return spans.map { placed[$0.lowerBound]!...placed[$0.upperBound]! }
}

/// Window in a strip slot, with its rectangle in the thumbnail plane and its projection onto the panel.
package struct StripWindowLayout: Equatable, Sendable {
    package let id: WindowID
    package let pid: ProcessID
    package let frameAX: CGRect
    /// The size of the window now, which its snapshot has too.
    package let windowSize: CGSize
    /// Window rectangle in the thumbnail plane before perspective projection (Y up).
    package let itemRect: CGRect
    /// Bounding rectangle of the projected window in panel coordinates (AppKit, Y up).
    package let hitRect: CGRect
}

/// Slot for one stage, with its perspective geometry, windows, and hit rectangle.
package struct StripSlotLayout: Equatable, Sendable {
    package let key: String
    package let geometry: StripSlotGeometry
    /// Windows in draw order, with the topmost last.
    package let windows: [StripWindowLayout]
    /// Union of the windows in the thumbnail plane, clipped to its bounds.
    package let unionRect: CGRect
    /// Bounding rectangle of the entire card in panel coordinates.
    package let hitRect: CGRect

    package var centerY: CGFloat { geometry.centerY }

    package var windowsInDesktopOrder: [StripWindowLayout] {
        windows.sorted { ($0.frameAX.minX, $0.frameAX.minY, $0.id) < ($1.frameAX.minX, $1.frameAX.minY, $1.id) }
    }

    package var applicationPIDsInDesktopOrder: [ProcessID] {
        var seen: Set<ProcessID> = []
        return windowsInDesktopOrder.compactMap { seen.insert($0.pid).inserted ? $0.pid : nil }
    }

    /// The front window under the panel point, for a card at rest. In a gap between the windows it is the front one of all.
    package func window(at point: CGPoint) -> StripWindowLayout? {
        let point = geometry.homography.planePoint(at: point)
        return windows.last { $0.itemRect.contains(point) } ?? windows.last
    }

    /// Whether the card, grown by `slop` on every side, is under the panel point.
    fileprivate func contains(_ point: CGPoint, slop: CGFloat) -> Bool {
        guard hitRect.insetBy(dx: -slop, dy: -slop).contains(point) else { return false }
        let quad = geometry.panelQuad.corners
        return quad.indices.allSatisfy { index in
            let a = quad[index]
            let b = quad[(index + 1) % quad.count]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let edgeDistance = dx * (point.y - a.y) - dy * (point.x - a.x)
            return edgeDistance >= -(abs(dx) + abs(dy)) * slop
        }
    }
}

/// Rendered strip geometry with the panel frame and slots.
package struct StripLayout: Equatable, Sendable {
    package let panelFrameAppKit: CGRect
    let onLeft: Bool
    package let slots: [StripSlotLayout]
    /// Card size relative to the default.
    let sizeScale: CGFloat

    /// A click this close to a card still counts as a click on it.
    private static let clickSlop: CGFloat = 6
    package static let empty = StripLayout()

    private init() {
        (panelFrameAppKit, onLeft, slots, sizeScale) = (.zero, false, [], 1)
    }

    init(stages: [StripRenderStage], panel: StripPanelGeometry, metrics: StripMetrics, sizing: StripSlotSizing) {
        panelFrameAppKit = panel.frameAppKit
        onLeft = panel.onLeft
        sizeScale = metrics.sizeScale
        slots = stages.enumerated().compactMap { index, stage in
            let group = stage.windows.reduce(CGRect.null) { $0.union($1.frameAX) }
            guard !group.isEmpty else { return nil }
            let geometry = StripSlotGeometry(index: index, count: stages.count, groupSize: group.size, panelSize: panel.frameAppKit.size,
                                             onLeft: panel.onLeft, metrics: metrics, sizing: sizing)
            guard geometry.homography.isValid else { return nil }
            return StripSlotLayout(stage, group: group, geometry: geometry, minimumWindowSide: metrics.minimumWindowSide)
        }
    }

    /// Whether the panel point is in the column of the cards, or above or below it.
    package func columnContains(_ point: CGPoint) -> Bool {
        let cards = slots.reduce(CGRect.null) { $0.union($1.hitRect) }.insetBy(dx: -Self.clickSlop, dy: 0)
        return !cards.isNull && (cards.minX...cards.maxX).contains(point.x) && (0...panelFrameAppKit.height).contains(point.y)
    }

    func sharesPanel(with other: StripLayout) -> Bool {
        panelFrameAppKit == other.panelFrameAppKit && onLeft == other.onLeft
    }

    /// The card at a panel point, or else the one a click there still counts for.
    package func slot(at localPoint: CGPoint) -> StripSlotLayout? { slot { _ in localPoint } }

    /// The same for cards displayed away from their places: `restingPoint` returns the point of the card at rest that
    /// is displayed under the pointer. The last card is in front.
    func slot(under restingPoint: (StripSlotLayout) -> CGPoint?) -> StripSlotLayout? {
        let candidates = slots.compactMap { slot in restingPoint(slot).map { (slot: slot, point: $0) } }
        return (candidates.last { $0.slot.contains($0.point, slop: 0) }
            ?? candidates.first { $0.slot.contains($0.point, slop: Self.clickSlop) })?.slot
    }

    /// Panel band of the stage cards at rest, the full panel width from the top of the first card to the
    /// bottom of the last, with the click slop of a card. It covers the gaps between cards and the slot of a card
    /// still flying in. Empty when there are no cards.
    package var clickCaptureRect: CGRect {
        let cards = slots.reduce(CGRect.null) { $0.union($1.hitRect) }
        guard !cards.isNull else { return .zero }
        return CGRect(x: 0, y: cards.minY - Self.clickSlop, width: panelFrameAppKit.width, height: cards.height + 2 * Self.clickSlop)
    }
}

extension StripSlotLayout {
    fileprivate init(_ stage: StripRenderStage, group: CGRect, geometry: StripSlotGeometry, minimumWindowSide: CGFloat) {
        let itemBounds = CGRect(origin: .zero, size: geometry.itemSize)
        let rects = Self.itemRects(stage.windows, group: group, geometry: geometry, minimumWindowSide: minimumWindowSide)
        let union = rects.reduce(CGRect.null) { $0.union($1.intersection(itemBounds)) }
        key = stage.key
        self.geometry = geometry
        windows = zip(stage.windows, rects).map { window, rect in
            StripWindowLayout(id: window.id, pid: window.pid, frameAX: window.frameAX, windowSize: window.windowSize, itemRect: rect,
                              hitRect: geometry.homography.bounds(of: rect))
        }
        unionRect = union.isEmpty ? itemBounds : union
        hitRect = geometry.homography.bounds(of: itemBounds)
    }

    /// The windows in the thumbnail plane, which is Y up.
    private static func itemRects(_ windows: [StripRenderWindow], group: CGRect, geometry: StripSlotGeometry,
                                  minimumWindowSide: CGFloat) -> [CGRect] {
        let size = geometry.itemSize
        let rects = windows.map { window in
            CGRect(x: (window.frameAX.minX - group.minX) / group.width * size.width,
                   y: (group.maxY - window.frameAX.maxY) / group.height * size.height,
                   width: window.frameAX.width / group.width * size.width,
                   height: window.frameAX.height / group.height * size.height)
        }
        guard minimumWindowSide > 0, rects.count > 1 else { return rects }
        let side = minimumWindowSide * geometry.decorationScale
        let projectedWidth = geometry.homography.bounds(of: CGRect(origin: .zero, size: size)).width
        let xs = fitWindowEdges(rects.map { $0.minX...$0.maxX }, minimum: side * size.width / max(1, projectedWidth))
        let ys = fitWindowEdges(rects.map { $0.minY...$0.maxY }, minimum: side)
        return zip(xs, ys).map { x, y in
            CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
        }
    }
}

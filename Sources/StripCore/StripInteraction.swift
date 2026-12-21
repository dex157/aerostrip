import CoreGraphics
import Foundation

// MARK: - Strip layout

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
public struct StripWindowLayout: Equatable, Sendable {
    public let id: WindowID
    public let pid: ProcessID
    public let frameAX: CGRect
    /// Window rectangle in the thumbnail plane before perspective projection (Y up).
    public let itemRect: CGRect
    /// Bounding rectangle of the projected window in panel coordinates (AppKit, Y up).
    public let hitRect: CGRect
}

/// Slot for one stage, with its perspective geometry, windows, and hit rectangle.
public struct StripSlotLayout: Equatable, Sendable {
    public let key: String
    public let badgeText: String
    public let geometry: StripSlotGeometry
    /// Windows in draw order, with the topmost last.
    public let windows: [StripWindowLayout]
    /// Union of the windows in the thumbnail plane, clipped to its bounds.
    public let unionRect: CGRect
    /// Bounding rectangle of the entire card in panel coordinates.
    public let hitRect: CGRect

    public var centerY: CGFloat { geometry.centerY }

    package var windowsInDesktopOrder: [StripWindowLayout] {
        windows.sorted { ($0.frameAX.minX, $0.frameAX.minY, $0.id) < ($1.frameAX.minX, $1.frameAX.minY, $1.id) }
    }

    public var applicationPIDsInDesktopOrder: [ProcessID] {
        var seen: Set<ProcessID> = []
        return windowsInDesktopOrder.compactMap { seen.insert($0.pid).inserted ? $0.pid : nil }
    }

    public func contains(_ point: CGPoint, slop: CGSize = CGSize(width: 6, height: 6)) -> Bool {
        guard hitRect.insetBy(dx: -slop.width, dy: -slop.height).contains(point) else { return false }
        let quad = geometry.panelQuad
        return quad.indices.allSatisfy { index in
            let a = quad[index]
            let b = quad[(index + 1) % quad.count]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let edgeDistance = dx * (point.y - a.y) - dy * (point.x - a.x)
            return edgeDistance >= -(abs(dx) * slop.height + abs(dy) * slop.width)
        }
    }

    /// Topmost window under the panel point, falling back to the slot's topmost window.
    public func window(at localPoint: CGPoint) -> StripWindowLayout? {
        windows.last { $0.hitRect.insetBy(dx: -4, dy: -4).contains(localPoint) } ?? windows.last
    }
}

/// Rendered strip geometry with the panel frame and slots.
public struct StripLayout: Equatable, Sendable {
    public let panelFrameAppKit: CGRect
    public let onLeft: Bool
    public let slots: [StripSlotLayout]
    let metrics: StripMetrics
    public var previewSizeScale: CGFloat { metrics.sizeScale }

    public static let empty = StripLayout(panelFrameAppKit: .zero, onLeft: false, slots: [])

    public init(panelFrameAppKit: CGRect, onLeft: Bool, slots: [StripSlotLayout]) {
        self.panelFrameAppKit = panelFrameAppKit
        self.onLeft = onLeft
        self.slots = slots
        metrics = StripMetrics()
    }

    init(model: StripRenderModel, metrics: StripMetrics, order: StageStripMath.SlotScaleOrder) {
        var slots: [StripSlotLayout] = []
        for (i, stage) in model.stages.enumerated() {
            guard !stage.windows.isEmpty else { continue }
            let group = stage.windows.reduce(CGRect.null) { $0.union($1.frameAX) }
            let contentRect = StageStripMath.thumbnailBounds(for: group, in: model.areaAX)
            let geom = StageStripMath.slotGeometry(index: i, count: model.stages.count, groupSize: contentRect.size,
                                                   panelSize: model.panelFrameAppKit.size, panelOriginAppKit: model.panelFrameAppKit.origin,
                                                   onLeft: model.onLeft, metrics: metrics, order: order)
            guard geom.homography.isValid else { continue }
            let itemBounds = CGRect(origin: .zero, size: geom.itemSize)
            let projectBounds = { (r: CGRect) -> CGRect in
                let c = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)].map(geom.homography.apply)
                return c.dropFirst().reduce(CGRect(origin: c[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            }

            var rects = stage.windows.map { w in
                CGRect(
                    x: (w.frameAX.minX - contentRect.minX) / contentRect.width * geom.itemSize.width,
                    y: (contentRect.maxY - w.frameAX.maxY) / contentRect.height * geom.itemSize.height,
                    width: w.frameAX.width / contentRect.width * geom.itemSize.width,
                    height: w.frameAX.height / contentRect.height * geom.itemSize.height
                )
            }
            if metrics.minimumWindowSide > 0, rects.count > 1 {
                let side = metrics.minimumWindowSide * geom.decorationScale
                let xs = fitWindowEdges(rects.map { $0.minX...$0.maxX },
                                        minimum: side * itemBounds.width / max(1, projectBounds(itemBounds).width))
                let ys = fitWindowEdges(rects.map { $0.minY...$0.maxY }, minimum: side)
                rects = zip(xs, ys).map { x, y in
                    CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound,
                           height: y.upperBound - y.lowerBound)
                }
            }
            var union = CGRect.null
            var windows: [StripWindowLayout] = []
            for (w, rect) in zip(stage.windows, rects) {
                union = union.union(rect.intersection(itemBounds))
                windows.append(StripWindowLayout(id: w.id, pid: w.pid, frameAX: w.frameAX, itemRect: rect, hitRect: projectBounds(rect)))
            }
            if union.isNull || union.isEmpty { union = itemBounds }
            slots.append(StripSlotLayout(
                key: stage.key,
                badgeText: stage.badgeText,
                geometry: geom,
                windows: windows,
                unionRect: union,
                hitRect: projectBounds(itemBounds)
            ))
        }
        panelFrameAppKit = model.panelFrameAppKit
        onLeft = model.onLeft
        self.slots = slots
        self.metrics = metrics
    }

    public func slot(at localPoint: CGPoint, slop: CGSize = CGSize(width: 6, height: 6)) -> StripSlotLayout? {
        slots.first { $0.contains(localPoint, slop: .zero) } ?? slots.first { $0.contains(localPoint, slop: slop) }
    }

    public func slot(forKey key: String) -> StripSlotLayout? {
        slots.first { $0.key == key }
    }

    /// Panel band of the stage cards at rest, the full panel width from the top of the first card to the
    /// bottom of the last, with the click slop of a card. It covers the gaps between cards and the slot of a card
    /// still flying in. Empty when there are no cards.
    public var clickCaptureRect: CGRect {
        let cards = slots.reduce(CGRect.null) { $0.union($1.hitRect) }
        guard !cards.isNull else { return .zero }
        let slop: CGFloat = 6
        return CGRect(x: 0, y: cards.minY - slop, width: panelFrameAppKit.width, height: cards.height + 2 * slop)
    }
}

// MARK: - Panel position

/// Screen position of the strip in AX coordinates (Y down).
public struct StripDropZone: Equatable, Sendable {
    public let visibleAX: CGRect
    public let stripWidth: CGFloat
    public let onLeft: Bool

    public init(visibleAX: CGRect, stripWidth: CGFloat, onLeft: Bool) {
        self.visibleAX = visibleAX
        self.stripWidth = stripWidth
        self.onLeft = onLeft
    }

    var panelFrameAX: CGRect {
        CGRect(x: onLeft ? visibleAX.minX : visibleAX.maxX - stripWidth,
               y: visibleAX.minY, width: stripWidth, height: visibleAX.height)
    }
}

// MARK: - Ports

/// Stage actions triggered by strip clicks.
public protocol StripGestureActions: AnyObject {
    func switchTo(_ key: String)
}

// MARK: - Strip gestures

/// Handles strip hit testing and clicks. The adapter forwards raw mouse events.
public final class StripInteraction {
    /// Distance in points beyond which a press is no longer a click.
    public static let dragThreshold: CGFloat = 6

    private struct Press {
        let stageKey: String
        let startAX: CGPoint
        var moved = false
    }

    private unowned let actions: StripGestureActions

    public private(set) var layout: StripLayout = .empty
    public private(set) var isVisible = false
    private var press: Press?

    public init(actions: StripGestureActions) {
        self.actions = actions
    }

    func stripShown(_ layout: StripLayout) {
        self.layout = layout
        isVisible = true
    }

    // MARK: Hit testing

    /// Whether the strip panel takes a click at the panel point: anywhere in the band of stage cards
    /// (`StripLayout.clickCaptureRect`). The panel sits just below normal windows, so a click it let through
    /// would land on the wallpaper, where macOS "Click wallpaper to reveal desktop" sends every window away.
    /// Rapid clicks hit gaps and cards still flying in, so the whole band takes them; `mouseDown` ignores a
    /// click on no card. Above and below the band the column is plain desktop.
    public func hitTest(localPoint: CGPoint) -> Bool {
        isVisible && layout.clickCaptureRect.contains(localPoint)
    }

    // MARK: Mouse events

    public func mouseDown(localPoint: CGPoint, pointAX: CGPoint) {
        press = nil
        guard let slot = layout.slot(at: localPoint), slot.window(at: localPoint) != nil else { return }
        press = Press(stageKey: slot.key, startAX: pointAX)
    }

    public func mouseDragged(pointAX: CGPoint) {
        guard let p = press, !p.moved else { return }
        if hypot(pointAX.x - p.startAX.x, pointAX.y - p.startAX.y) > Self.dragThreshold { press?.moved = true }
    }

    public func mouseUp() {
        guard let p = press else { return }
        press = nil
        if !p.moved { actions.switchTo(p.stageKey) }
    }
}

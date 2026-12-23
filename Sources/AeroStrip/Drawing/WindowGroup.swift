import CoreGraphics
import StripCore

/// Windows that share one spot, such as the leaves of an accordion.
struct WindowGroup {
    let windows: [StripWindowLayout]
    /// Backgrounds of the icons in the middle of the windows, in the order of the icons.
    let backgrounds: [CGColor]

    /// One continuous backdrop for the whole accordion, including its exposed edges. `row` holds the icons of the group.
    func fills(behind row: StripIconRow, on card: StripSlotGeometry, scale: CGFloat) -> [WindowID: WindowFill] {
        guard let color = backgrounds.first, let first = windows.first else { return [:] }
        let area = windows.reduce(CGRect.null) { $0.union($1.itemRect) }
        var image: CGImage?
        if backgrounds.contains(where: { $0 != color }) {
            let step = area.width * row.step(on: card) / max(1, first.hitRect.width)
            image = makeAccordionBackdrop(area, colors: backgrounds, splits: row.boundaries(on: card), step: step, scale: scale)
        }
        return Dictionary(windows.map { window in
            let rect = window.itemRect
            let part = CGRect(x: (rect.minX - area.minX) / area.width, y: (area.maxY - rect.maxY) / area.height,
                              width: rect.width / area.width, height: rect.height / area.height)
            return (window.id, WindowFill(color: color, backdrop: image.map { ($0, part) }))
        }, uniquingKeysWith: { first, _ in first })
    }
}

/// What is inside the outline of a window.
struct WindowFill {
    let color: CGColor
    /// The part of the group's backdrop behind this window, in the unit square. Nil when `color` is enough.
    let backdrop: (image: CGImage, part: CGRect)?
}

/// The colors of neighboring apps meet along slanted lines at `splits`.
private func makeAccordionBackdrop(_ area: CGRect, colors: [CGColor], splits: [CGFloat], step: CGFloat, scale: CGFloat) -> CGImage? {
    guard !area.isEmpty, let context = makeBitmap(width: Int(ceil(area.width * scale)), height: Int(ceil(area.height * scale)))
    else { return nil }
    context.scaleBy(x: CGFloat(context.width) / area.width, y: CGFloat(context.height) / area.height)
    context.translateBy(x: -area.minX, y: -area.minY)
    context.setFillColor(colors[0])
    context.fill(area)
    func polygon(_ points: [CGPoint], _ color: CGColor) {
        context.setFillColor(color)
        context.addLines(between: points)
        context.fillPath()
    }
    let skew = min(0.23 * step, area.height * 0.12)
    for (split, (before, after)) in zip(splits, zip(colors, colors.dropFirst())) where before != after {
        let top = CGPoint(x: split + skew, y: area.maxY)
        let bottom = CGPoint(x: split - skew, y: area.minY)
        polygon([bottom, top, CGPoint(x: area.maxX, y: area.maxY), CGPoint(x: area.maxX, y: area.minY)], after)
        // The two translucent triangles form a bevel.
        context.setAlpha(0.45)
        polygon([bottom, top, CGPoint(x: split - skew * 0.3, y: area.maxY)], after)
        polygon([bottom, top, CGPoint(x: split + skew * 0.3, y: area.minY)], before)
        context.setAlpha(1)
    }
    return context.makeImage()
}

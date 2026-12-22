import CoreGraphics
import Foundation

/// The line the icons of a row stand on.
private struct IconLine {
    var origin: CGPoint
    var step: CGVector
    /// The part of the panel the row has to stay in.
    let area: ClosedRange<CGFloat>

    func center(ofColumn column: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + column * step.dx, y: origin.y + column * step.dy)
    }
}

/// Places for a row of app icons and their Dock badges, in the decoration group's coordinates.
package struct StripIconRow {
    /// Where one layer of the row stands.
    package struct Path {
        package let resting: CGPoint
        /// At each sample of the shift.
        let moving: [CGPoint]
        /// The same movement while the icons make room for wider badges, at `times` of the row.
        package let spaced: [CGPoint]

        /// For each of `StripCardPoses.all`.
        package var all: [CGPoint] { moving + [resting] }
    }

    /// Side of an icon at the default size.
    package static let iconSize: CGFloat = 34
    /// Side of the picture inside an icon's transparent margin, relative to the icon.
    private static let pictureProportion: CGFloat = 0.80
    /// Side of an app's mark relative to its icon, on cards filled with the icon's own background.
    package static let markProportion: CGFloat = 0.70

    /// Size of the icons relative to the default.
    package let scale: CGFloat
    /// One scale for the whole shift, so the badges do not pulse. It is the largest at which they do not touch.
    package let badgeScale: CGFloat
    /// Times of the spaced places, or nil when they follow the samples of the shift.
    package let times: [TimeInterval]?
    /// The change of spacing to continue in the next row of this card.
    package let spacing: StripIconSpacing?

    /// Distance of each icon from the row origin, in icon steps.
    private let columns: [CGFloat]
    /// Width of each icon's badge at the default size, nil without one.
    private let badgeWidths: [CGFloat?]
    private let resting: IconLine
    private let moving: [IconLine]
    private let spaced: [IconLine]

    package var iconSide: CGFloat { Self.iconSize * scale }

    private init(scale: CGFloat, columns: [CGFloat], badgeWidths: [CGFloat?], resting: IconLine, moving: [IconLine],
                 spaced: [IconLine]? = nil, times: [TimeInterval]? = nil, spacing: StripIconSpacing? = nil) {
        self.scale = scale
        self.columns = columns
        self.badgeWidths = badgeWidths
        self.resting = resting
        self.moving = moving
        self.spaced = spaced ?? moving
        self.times = times
        self.spacing = spacing
        badgeScale = moving.reduce(Self.badgeScale(in: resting, columns: columns, widths: badgeWidths, limit: scale)) {
            Self.badgeScale(in: $1, columns: columns, widths: badgeWidths, limit: $0)
        }
    }

    package func iconPath(_ index: Int) -> Path {
        path { $0.center(ofColumn: columns[index]) }
    }

    /// Straddles the painted corner of the icon, allowing for its transparent margin.
    package func badgePath(_ index: Int, size: CGSize) -> Path {
        path { line in
            let icon = line.center(ofColumn: columns[index])
            let x = icon.x + iconSide / 2 - scale - size.width / 2
            let y = icon.y + iconSide / 2 + scale - size.height / 2
            // The corner of the picture is this much closer to the end of the area than the corner of the icon.
            let inset = size.width / 2 + scale - iconSide * (1 - Self.pictureProportion) / 2
            return CGPoint(x: min(max(x, line.area.lowerBound + inset), line.area.upperBound - inset), y: y)
        }
    }

    /// Scales of the badges, relative to `badgeScale`, while they are closer together than at rest. Nil when they never are.
    package var badgeShrink: [CGFloat]? {
        guard times != nil else { return nil }
        let scales = spaced.map { min(1, Self.badgeScale(in: $0, columns: columns, widths: badgeWidths, limit: scale) / badgeScale) }
        return scales.contains { $0 < 1 } ? scales : nil
    }

    /// The middles between neighboring icons at rest, in the card's plane before the projection.
    package func boundaries(on card: StripSlotGeometry) -> [CGFloat] {
        columns.indices.dropFirst().map { i in
            card.homography.planeX(at: resting.center(ofColumn: CGFloat(i) - 0.5).x * card.decorationScale)
        }
    }

    /// Distance between neighboring icons at rest, in panel points.
    package func step(on card: StripSlotGeometry) -> CGFloat { resting.step.dx * card.decorationScale }

    private func path(_ place: (IconLine) -> CGPoint) -> Path {
        Path(resting: place(resting), moving: moving.map(place), spaced: spaced.map(place))
    }

    /// The largest scale at which neighboring badges do not touch on this line.
    private static func badgeScale(in line: IconLine, columns: [CGFloat], widths: [CGFloat?], limit: CGFloat) -> CGFloat {
        let badged = widths.indices.filter { widths[$0] != nil }, width = widths.compactMap { $0 }.max() ?? 0
        let gaps = badged.indices.flatMap { i in badged[(i + 1)...].map { abs((columns[badged[i]] - columns[$0]) * line.step.dx) } }
        return gaps.reduce(limit) { min($0, $1 / (width + 2)) }
    }
}

extension StripIconRow {
    /// The row in the middle of windows that share one spot. Icons and badges stay upright while their centers
    /// follow the projected windows, as long as they stay in `area` of the panel. `proportion` is the drawn part of an icon.
    package static func centered(on windows: [StripWindowLayout], of card: StripSlotGeometry, badgeWidths: [CGFloat?],
                                 poses: StripCardPoses, scale largest: CGFloat, proportion: CGFloat,
                                 area: ClosedRange<CGFloat>) -> StripIconRow {
        let rect = windows.reduce(CGRect.null) { $0.union($1.itemRect) }
        let project = card.homography.apply
        let center = project(CGPoint(x: rect.midX, y: rect.midY))
        let left = project(CGPoint(x: rect.minX, y: rect.midY))
        let right = project(CGPoint(x: rect.maxX, y: rect.midY))
        let top = project(CGPoint(x: rect.midX, y: rect.maxY))
        let bottom = project(CGPoint(x: rect.midX, y: rect.minY))
        // The two halves of a window have different widths in perspective.
        let width = 2 * min(center.x - left.x, right.x - center.x) / card.decorationScale
        let height = (top.y - bottom.y) / card.decorationScale
        let intervals = CGFloat(max(0, badgeWidths.count - 1))
        let scale = min(largest, height / (iconSize + 4), width / (iconSize + 4 + intervals * iconSize * 0.82))
        let spacing = min(iconSize * scale, (width - (iconSize + 4) * scale) / max(1, intervals))
        func line(_ pose: StripCardPose) -> IconLine {
            let point = pose.projection.apply(center), a = pose.projection.apply(left), b = pose.projection.apply(right)
            let step = CGVector(dx: spacing, dy: spacing * (b.y - a.y) / max(1, b.x - a.x))
            let area = area.divided(by: pose.decorationScale)
            let half = intervals * step.dx / 2, reach = half + iconSize * scale * proportion / 2
            let x = min(max(point.x / pose.decorationScale, area.lowerBound + reach), area.upperBound - reach)
            let y = point.y / pose.decorationScale - intervals * step.dy / 2
            return IconLine(origin: CGPoint(x: x - half, y: y), step: step, area: area)
        }
        return StripIconRow(scale: scale, columns: badgeWidths.indices.map { CGFloat($0) }, badgeWidths: badgeWidths,
                            resting: line(poses.resting), moving: poses.moving.map(line))
    }

    /// The row along the bottom edge of the card, starting at the corner next to the screen edge. `previous` is the
    /// spacing the icons are displayed with, last drawn `time` ago. Nil on a card seen edge-on.
    package static func corner(badgeWidths: [CGFloat?], onLeft: Bool, poses: StripCardPoses, scale: CGFloat,
                               area panelArea: ClosedRange<CGFloat>, timeline: StripShiftTimeline,
                               previous: StripIconSpacing?, after time: TimeInterval) -> StripIconRow? {
        let iconSide = iconSize * scale
        let lastColumn = max(0, badgeWidths.count - 1)
        let intervals = CGFloat(max(1, lastColumn))
        let spacing = (badgeWidths.count >= 4 ? 19 : 21) * scale
        let widths = badgeWidths.compactMap { $0 }
        let badgeSpacing = widths.count > 1 ? ((widths.max() ?? 0) + 2) * scale : 0
        let minimumStep = max(iconSide / 3, badgeSpacing)
        func line(_ pose: StripCardPose, minimumStep: CGFloat) -> IconLine? {
            let step = pose.anchors.iconRowStep(spacing: spacing, minHorizontal: minimumStep, maxVertical: iconSide / intervals)
            // Fit the whole row as the panel narrows while the icons keep their minimum size.
            let area = panelArea.divided(by: pose.decorationScale)
            let picture = min(iconSide * pictureProportion, area.upperBound - area.lowerBound), half = picture / 2
            let startX = pose.edgeX(width: picture, scale: scale, area: panelArea)
            guard let y = pose.anchors.iconY(at: startX, halfSize: iconSide * pictureProportion / 2) else { return nil }
            let room = onLeft ? area.upperBound - half - startX : startX - half - area.lowerBound
            let fit = min(1, room / (intervals * abs(step.dx)))
            return IconLine(origin: CGPoint(x: startX, y: y), step: CGVector(dx: step.dx * fit, dy: step.dy * fit), area: area)
        }
        guard let resting = line(poses.resting, minimumStep: minimumStep) else { return nil }
        let moving = poses.moving.map { line($0, minimumStep: minimumStep) ?? resting }

        let step = (moving.first ?? resting).step
        let oldStep = line(poses.moving.first ?? poses.resting, minimumStep: previous?.width ?? minimumStep)?.step ?? step
        let change = StripIconSpacing(width: minimumStep, step: step, previous: previous, oldStep: oldStep, after: time)
        var times: [TimeInterval]?
        if change.remaining > 0 {
            var delays = timeline.delays
            while let last = delays.last, last < change.remaining {
                delays.append(min(last + MotionSampling.step, change.remaining))
            }
            times = delays
        }
        let spaced = times?.enumerated().map { i, time in
            var line = moving.indices.contains(i) ? moving[i] : resting
            line.step = change.sample(line.step, at: time)
            return line
        }
        return StripIconRow(scale: scale, columns: badgeWidths.indices.map { CGFloat(onLeft ? $0 : lastColumn - $0) },
                            badgeWidths: badgeWidths, resting: resting, moving: moving, spaced: spaced, times: times, spacing: change)
    }
}

extension ClosedRange<CGFloat> {
    fileprivate func divided(by scale: CGFloat) -> Self { lowerBound / scale...upperBound / scale }
}

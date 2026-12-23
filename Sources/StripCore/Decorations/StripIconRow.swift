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

/// A row of app icons and their Dock badges, in the decoration group's coordinates.
package struct StripIconRow {
    package struct Icon {
        package let side: CGFloat
        package let center: StripTrack<CGPoint>
        /// Nil without a badge.
        package let badge: Badge?
    }

    package struct Badge {
        package let center: StripTrack<CGPoint>
        /// Scale relative to `badgeScale` while the badges are closer together than at rest.
        package let shrink: StripTrack<CGFloat>
    }

    /// Side of an icon at the default size.
    package static let iconSize: CGFloat = 34
    /// Side of the picture inside an icon's transparent margin, relative to the icon.
    private static let pictureProportion: CGFloat = 0.80
    /// Side of an app's mark relative to its icon.
    private static let markProportion: CGFloat = 0.70

    /// Size of the icons relative to the default.
    package let scale: CGFloat
    /// One scale for the whole shift, so the badges do not pulse. It is the largest at which they do not touch.
    package let badgeScale: CGFloat
    /// The change of spacing to continue in the next row of this card.
    let spacing: StripIconSpacing?

    private let pictures: [StripIcon]
    /// Distance of each icon from the row origin, in icon steps.
    private let columns: [CGFloat]
    /// The lines the icons end up on once their spacing has changed.
    private let lines: StripTrack<IconLine>
    /// The lines they are drawn on while they make room for wider badges.
    private let spaced: StripTrack<IconLine>

    private init(_ icons: [StripIcon], scale: CGFloat, columns: [CGFloat], lines: StripTrack<IconLine>,
                 spaced: StripTrack<IconLine>? = nil, spacing: StripIconSpacing? = nil) {
        self.scale = scale
        self.columns = columns
        self.lines = lines
        self.spaced = spaced ?? lines
        self.spacing = spacing
        pictures = icons
        badgeScale = lines.all.reduce(scale) { Self.badgeScale(in: $1, columns: columns, widths: icons.badgeWidths, limit: $0) }
    }

    package var icons: [Icon] {
        let shrink = spaced.map { line in
            min(1, Self.badgeScale(in: line, columns: columns, widths: pictures.badgeWidths, limit: scale) / badgeScale)
        }
        return pictures.indices.map { i in
            Icon(side: side(of: pictures[i]), center: spaced.map { $0.center(ofColumn: columns[i]) },
                 badge: badgeSize(i).map { size in Badge(center: spaced.map { badgeCenter(i, size: size, on: $0) }, shrink: shrink) })
        }
    }

    /// Painted parts of the icons and badges with their final spacing.
    var inkFrames: StripTrack<[CGRect]> {
        func frame(_ ink: CGRect, of size: CGSize, at center: CGPoint) -> CGRect? {
            let frame = ink.applying(CGAffineTransform(scaleX: size.width, y: size.height))
            return frame.isEmpty ? nil : frame.offsetBy(dx: center.x - size.width / 2, dy: center.y - size.height / 2)
        }
        return lines.map { line in
            pictures.indices.flatMap { i -> [CGRect] in
                let icon = pictures[i], side = side(of: icon)
                let iconFrame = frame(icon.picture.ink, of: CGSize(width: side, height: side), at: line.center(ofColumn: columns[i]))
                let badgeFrame = icon.badge.flatMap { badge in
                    badgeSize(i).flatMap { frame(badge.ink, of: $0, at: badgeCenter(i, size: $0, on: line)) }
                }
                return [iconFrame, badgeFrame].compactMap { $0 }
            }
        }
    }

    private var iconSide: CGFloat { Self.iconSize * scale }

    private func side(of icon: StripIcon) -> CGFloat { iconSide * Self.proportion(of: icon) }

    private static func proportion(of icon: StripIcon) -> CGFloat {
        if case .mark = icon.picture { markProportion } else { 1 }
    }

    private func badgeSize(_ index: Int) -> CGSize? {
        pictures[index].badge.map { CGSize(width: $0.size.width * badgeScale, height: $0.size.height * badgeScale) }
    }

    /// Straddles the painted corner of the icon, allowing for its transparent margin.
    private func badgeCenter(_ index: Int, size: CGSize, on line: IconLine) -> CGPoint {
        let icon = line.center(ofColumn: columns[index])
        let x = icon.x + iconSide / 2 - scale - size.width / 2
        let y = icon.y + iconSide / 2 + scale - size.height / 2
        // The corner of the picture is this much closer to the end of the area than the corner of the icon.
        let inset = size.width / 2 + scale - iconSide * (1 - Self.pictureProportion) / 2
        return CGPoint(x: min(max(x, line.area.lowerBound + inset), line.area.upperBound - inset), y: y)
    }

    /// The middles between neighboring icons at rest, in the card's plane before the projection.
    package func boundaries(on card: StripSlotGeometry) -> [CGFloat] {
        columns.indices.dropFirst().map { i in
            card.homography.planeX(at: lines.resting.center(ofColumn: CGFloat(i) - 0.5).x * card.decorationScale)
        }
    }

    /// Distance between neighboring icons at rest, in panel points.
    package func step(on card: StripSlotGeometry) -> CGFloat { lines.resting.step.dx * card.decorationScale }

    /// The largest scale at which neighboring badges do not touch on this line.
    private static func badgeScale(in line: IconLine, columns: [CGFloat], widths: [CGFloat?], limit: CGFloat) -> CGFloat {
        let badged = widths.indices.filter { widths[$0] != nil }, width = widths.compactMap { $0 }.max() ?? 0
        let gaps = badged.indices.flatMap { i in badged[(i + 1)...].map { abs((columns[badged[i]] - columns[$0]) * line.step.dx) } }
        return gaps.reduce(limit) { min($0, $1 / (width + 2)) }
    }
}

extension StripIconRow {
    /// The row in the middle of windows that share one spot. Icons and badges stay upright while their centers
    /// follow the projected windows, as long as they stay in the visible part of the panel.
    static func centered(_ icons: [StripIcon], on windows: [StripWindowLayout], of card: StripSlotGeometry,
                         poses: StripTrack<StripCardPose>, in panel: StripPanelGeometry) -> StripIconRow {
        let proportion = icons.map(proportion).max() ?? 1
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
        let intervals = CGFloat(max(0, icons.count - 1))
        let scale = min(panel.iconScale, height / (iconSize + 4), width / (iconSize + 4 + intervals * iconSize * 0.82))
        let spacing = min(iconSize * scale, (width - (iconSize + 4) * scale) / max(1, intervals))
        func line(_ pose: StripCardPose) -> IconLine {
            let point = pose.projection.apply(center), a = pose.projection.apply(left), b = pose.projection.apply(right)
            let step = CGVector(dx: spacing, dy: spacing * (b.y - a.y) / max(1, b.x - a.x))
            let area = panel.decorationArea.divided(by: pose.decorationScale)
            let half = intervals * step.dx / 2, reach = half + iconSize * scale * proportion / 2
            let x = min(max(point.x / pose.decorationScale, area.lowerBound + reach), area.upperBound - reach)
            let y = point.y / pose.decorationScale - intervals * step.dy / 2
            return IconLine(origin: CGPoint(x: x - half, y: y), step: step, area: area)
        }
        return StripIconRow(icons, scale: scale, columns: icons.indices.map { CGFloat($0) }, lines: poses.map(line))
    }

    /// The row along the bottom edge of the card, starting at the corner next to the screen edge. `previous` is the
    /// spacing the icons are displayed with, last drawn `time` ago. Nil on a card seen edge-on.
    static func corner(_ icons: [StripIcon], poses: StripTrack<StripCardPose>, in panel: StripPanelGeometry,
                       previous: StripIconSpacing?, after time: TimeInterval) -> StripIconRow? {
        let scale = panel.iconScale, onLeft = panel.onLeft
        let iconSide = iconSize * scale
        let lastColumn = max(0, icons.count - 1)
        let intervals = CGFloat(max(1, lastColumn))
        let spacing = (icons.count >= 4 ? 19 : 21) * scale
        let widths = icons.badgeWidths.compactMap { $0 }
        let badgeSpacing = widths.count > 1 ? ((widths.max() ?? 0) + 2) * scale : 0
        let minimumStep = max(iconSide / 3, badgeSpacing)
        func line(_ pose: StripCardPose, minimumStep: CGFloat) -> IconLine? {
            let step = pose.anchors.iconRowStep(spacing: spacing, minHorizontal: minimumStep, maxVertical: iconSide / intervals)
            // Fit the whole row as the panel narrows while the icons keep their minimum size.
            let area = panel.decorationArea.divided(by: pose.decorationScale)
            let picture = min(iconSide * pictureProportion, area.upperBound - area.lowerBound), half = picture / 2
            let startX = pose.edgeX(width: picture, in: panel)
            guard let y = pose.anchors.iconY(at: startX, halfSize: iconSide * pictureProportion / 2) else { return nil }
            let room = onLeft ? area.upperBound - half - startX : startX - half - area.lowerBound
            let fit = min(1, room / (intervals * abs(step.dx)))
            return IconLine(origin: CGPoint(x: startX, y: y), step: CGVector(dx: step.dx * fit, dy: step.dy * fit), area: area)
        }
        guard let resting = line(poses.resting, minimumStep: minimumStep) else { return nil }
        let lines = poses.map { line($0, minimumStep: minimumStep) ?? resting }

        let step = lines.first.step
        let oldStep = line(poses.first, minimumStep: previous?.width ?? minimumStep)?.step ?? step
        let change = StripIconSpacing(width: minimumStep, step: step, previous: previous, oldStep: oldStep, after: time)
        return StripIconRow(icons, scale: scale, columns: icons.indices.map { CGFloat(onLeft ? $0 : lastColumn - $0) },
                            lines: lines, spaced: lines.spaced(by: change), spacing: change)
    }
}

extension StripTrack<IconLine> {
    /// The change can take longer than the shift.
    fileprivate func spaced(by change: StripIconSpacing) -> Self {
        guard change.remaining > 0 else { return self }
        var times = ticks
        while let last = times.last, last < change.remaining {
            times.append(min(last + MotionSampling.step, change.remaining))
        }
        let spaced = times.enumerated().map { i, time in
            var line = moving.indices.contains(i) ? moving[i] : resting
            line.step = change.sample(line.step, at: time)
            return line
        }
        return StripTrack(moving: spaced, resting: resting, times: times)
    }
}

extension [StripIcon] {
    /// At the default size, nil without a badge.
    fileprivate var badgeWidths: [CGFloat?] { map { $0.badge?.size.width } }
}

extension StripIcon.Picture {
    fileprivate var ink: CGRect {
        switch self {
        case .icon(let ink): ink
        case .mark: CGRect(x: 0, y: 0, width: 1, height: 1)
        }
    }
}

extension ClosedRange<CGFloat> {
    fileprivate func divided(by scale: CGFloat) -> Self { lowerBound / scale...upperBound / scale }
}

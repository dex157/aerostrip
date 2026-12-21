import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import StripCore
import simd

/// What the strip showed before a `renderStrip` pass, read before the rebuild replaces it.
private struct StripRenderBaseline {
    let oldSlots: [String: StripSlotGeometry]
    let oldDecorationScales: [String: CGFloat]
    let now: CFTimeInterval
    let previousLetters: [String: StripLetterMotion.State]
    let canAnimate: Bool
    let dropInKey: String?
    let previousShift: StripShiftPlayback?
    let resume: Bool
    let elapsed: TimeInterval
    let shiftDuration: TimeInterval
    let previousProjections: [String: StripProjection]
    let previousLayers: [String: MacOSWorkspaceVisualAdapter.StripSlotLayers]
    let previousFadeStarts: [String: CFTimeInterval]
}

/// Values shared by the fragments of one `renderStrip` pass, and the strip shift animations it collects.
@dynamicMemberLookup
private struct StripRenderPass {
    typealias SlotIcon = (slot: Int, frame: CGRect)
    typealias LabelPose = (anchor: CGPoint, minimumY: CGFloat, wrapperY: CGFloat, scale: CGFloat)

    let model: StripRenderModel
    let layout: StripLayout
    let style: MacOSWorkspaceVisualAdapter.StripStyle
    let baseline: StripRenderBaseline
    let size: CGSize
    let scale: CGFloat
    let decorationScale: CGFloat
    let rasterScale: CGFloat
    let plan: StripShiftPlan?
    let inheritedDrop: Bool
    let times: [TimeInterval]
    let keyTimes: [NSNumber]?
    let letterTimes: [TimeInterval]
    let shiftTiming: CAMediaTimingFunction
    var renderedPreviews: [CALayer] = []
    var renderedIcons: [CALayer] = []
    var dropLayers: [CALayer] = []
    var newDecorations: [String] = []
    var pending: [(CALayer, String, CAKeyframeAnimation)] = []
    // Compare decorations in panel coordinates. A neighboring wrapper can have a different
    // vertical offset at the same instant in the strip shift.
    var iconFrames: [[SlotIcon]]
    var labels: [(slot: Int, layer: CALayer, ink: CGRect, poses: [LabelPose])] = []

    subscript<T>(dynamicMember keyPath: KeyPath<StripRenderBaseline, T>) -> T { baseline[keyPath: keyPath] }

    mutating func animateShift(_ layer: CALayer, keyPath: String, values: [NSValue], timeline: [TimeInterval]? = nil) {
        guard !values.isEmpty else { return }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        if let timeline, let duration = timeline.last, duration > 0 {
            animation.keyTimes = timeline.map { NSNumber(value: $0 / duration) }
            animation.duration = duration
        } else {
            animation.keyTimes = keyTimes
            animation.duration = baseline.shiftDuration
        }
        animation.calculationMode = .linear
        animation.timingFunction = shiftTiming
        pending.append((layer, keyPath, animation))
    }
}

/// A stage card's content and the shift poses its decorations follow.
private struct StripSlotCard {
    let geom: StripSlotGeometry
    let wasVisible: Bool
    let drop: StripDropInMotion?
    let slotRemaining: [CGFloat]
    let wrapper: CALayer
    let item: CALayer
    let fills: [WindowID: CALayer]
    let poses: [(offsetY: CGFloat, projection: StripProjection)]
    let projections: [StripProjection]
}

/// The decoration group's scale at rest and during the shift.
private struct StripSlotScales {
    let rankScale: CGFloat
    let movingScales: [CGFloat]
    let anchors: StripDecorationAnchors
    let movingAnchors: [StripDecorationAnchors]
}

private typealias IconRow = (origin: CGPoint, step: CGVector, panelWidth: CGFloat)

/// Adjacent tiles get separate centers. Windows that substantially overlap, including
/// the leaves of an accordion, share one row above the stack in desktop order.
func windowIconGroups(_ frames: [CGRect]) -> [[Int]] {
    var groups: [[Int]] = []
    for i in frames.indices {
        let frame = frames[i]
        var group = [i]
        for j in groups.indices.reversed() {
            let overlaps = groups[j].contains { k in
                let other = frames[k]
                let common = frame.intersection(other)
                return common.width >= max(frame.width, other.width) / 2
                    && common.height >= max(frame.height, other.height) / 2
            }
            if overlaps { group += groups.remove(at: j) }
        }
        groups.append(group.sorted())
    }
    return groups
}

/// Positions in icon steps from the bottom left, independent of the strip's screen edge.
/// A window spanning a split is centered alongside the smaller windows.
func windowIconPositions(_ framesAX: [CGRect]) -> [CGPoint] {
    var positions = Array(repeating: CGPoint.zero, count: framesAX.count)
    func arrange(_ indices: [Int]) -> CGSize {
        guard indices.count > 1 else { return CGSize(width: 1, height: 1) }
        for horizontal in [true, false] {
            func start(_ i: Int) -> CGFloat { horizontal ? framesAX[i].minX : -framesAX[i].maxY }
            func end(_ i: Int) -> CGFloat { horizontal ? framesAX[i].maxX : -framesAX[i].minY }
            let sorted = indices.sorted { start($0) < start($1) }
            var boundary = end(sorted[0])
            for split in 1..<sorted.count {
                if boundary <= start(sorted[split]) {
                    let first = Array(sorted[..<split]), second = Array(sorted[split...])
                    let a = arrange(first), b = arrange(second)
                    let size = horizontal ? CGSize(width: a.width + b.width, height: max(a.height, b.height))
                                          : CGSize(width: max(a.width, b.width), height: a.height + b.height)
                    for i in first {
                        if horizontal { positions[i].y += (size.height - a.height) / 2 }
                        else { positions[i].x += (size.width - a.width) / 2 }
                    }
                    for i in second {
                        positions[i].x += horizontal ? a.width : (size.width - b.width) / 2
                        positions[i].y += horizontal ? (size.height - b.height) / 2 : a.height
                    }
                    return size
                }
                boundary = max(boundary, end(sorted[split]))
            }
        }
        // Pack an accordion more tightly than adjacent tiles. Coincident windows keep a row.
        let centers = indices.reduce(CGRect.null) { bounds, i in
            bounds.union(CGRect(x: framesAX[i].midX, y: framesAX[i].midY, width: 0, height: 0))
        }
        let vertical = centers.height > centers.width
        let pitch: CGFloat = centers.size == .zero ? 1 : 0.65
        let sorted = indices.sorted {
            vertical ? framesAX[$0].midY > framesAX[$1].midY : framesAX[$0].midX < framesAX[$1].midX
        }
        for (step, i) in sorted.enumerated() {
            let offset = CGFloat(step) * pitch
            positions[i] = vertical ? CGPoint(x: 0, y: offset) : CGPoint(x: offset, y: 0)
        }
        let span = 1 + CGFloat(indices.count - 1) * pitch
        return vertical ? CGSize(width: 1, height: span) : CGSize(width: span, height: 1)
    }
    _ = arrange(Array(framesAX.indices))
    return positions
}

/// A card's application icons, their dock badges and the row poses they follow.
private struct StripIconRowPlan {
    let icons: [MacOSWorkspaceVisualAdapter.PreviewApplicationIcon]
    let badges: [(image: CGImage, size: CGSize, visibleUnitRect: CGRect)?]
    let decorationScale: CGFloat
    let positions: [CGPoint]
    let verticalStep: CGFloat
    let badgeWidths: [CGFloat]
    let row: IconRow?
    let movingRows: [IconRow]
    let spacedRows: [IconRow]
    let rowTimes: [TimeInterval]?
}

extension MacOSWorkspaceVisualAdapter {
    func renderStrip(_ model: StripRenderModel, layout: StripLayout, iconsFollowWindows: Bool, snapshotsEnabled: Bool) {
        guard let panel, let root = panel.contentView?.layer else { return }
        let began = CACurrentMediaTime()
        let animated = settings.stripAnimationsEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let style = StripStyle(scale: panel.backingScaleFactor, shadows: settings.stripShadowsEnabled, animated: animated,
                               iconsFollowWindows: iconsFollowWindows, snapshotsEnabled: snapshotsEnabled)
        if renderedStyle == style, self.layout == layout, model.shiftPlan == nil, model.dropInStageKey == nil,
           slotLayers.values.allSatisfy({ $0.opacity == 1 }) {
            if snapshotsEnabled { refreshThumbnails() }
            return
        }
        let baseline = captureStripBaseline(model, layout: layout, style: style, animated: animated)
        panel.setFrame(model.panelFrameAppKit, display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var pass = beginStripPass(model, layout: layout, panel: panel, style: style, baseline: baseline)
        for (slotIndex, slot) in layout.slots.enumerated() {
            renderStripSlot(slot, at: slotIndex, pass: &pass)
        }
        placeStageLetters(&pass)
        let publish = publishStripPass(&pass, root: root)
        CATransaction.commit()
        Log.debug("workspace", String(format: "CA strip: rows %d, animations %d, build %.1f ms, commit %.1f ms",
            layout.slots.count, pass.pending.count, (publish - began) * 1000, (CACurrentMediaTime() - publish) * 1000))
    }

    private func captureStripBaseline(_ model: StripRenderModel, layout: StripLayout, style: StripStyle,
                                      animated: Bool) -> StripRenderBaseline {
        renderedStyle = style
        thumbnails.removeAll(keepingCapacity: true)
        // AppKit rounds the panel's frame. Compare the geometry used to lay out the slots.
        let samePanel = self.layout.panelFrameAppKit == model.panelFrameAppKit && self.layout.onLeft == model.onLeft
        let oldSlots = Dictionary(uniqueKeysWithValues: self.layout.slots.map { ($0.key, $0.geometry) })
        let oldDecorationScales = slotLayers.mapValues { layers in
            let layer = layers.title
            // transform.scale also scales Z, so affineTransform() returns identity mid-shift.
            // This group only scales uniformly; resume at its displayed X scale.
            if let shown = layer.presentation() { return shown.transform.m11 }
            let animation = layer.animation(forKey: "transform.scale") as? CAKeyframeAnimation
            return (animation?.values?.first as? NSNumber).map { CGFloat($0.doubleValue) } ?? layer.transform.m11
        }
        let now = CACurrentMediaTime()
        let previousLetters = letters.mapValues { letter in
            guard let shown = letter.layer.presentation() else { return letter.motion.sample(at: 0) }
            var state = letter.motion.sample(at: now - letterStart)
            state.offset = -shown.position.y
            return state
        }
        letters.removeAll(keepingCapacity: true)
        let canAnimate = samePanel && animated
        let dropInKey = canAnimate ? model.dropInStageKey : nil
        let previousShift = activeShift
        activeShift = canAnimate ? StripShiftPlayback(plan: model.shiftPlan, now: now, previous: previousShift,
                                                      from: self.layout, to: layout) : nil
        let resume = activeShift?.resumed == true
        // Sample only the remaining interval on rebuild. Its first keyframe
        // is the displayed pose, even between two ticks of the original plan.
        let elapsed = now - (activeShift?.start ?? now)
        let shiftDuration = max(0, (activeShift?.plan.duration ?? 0) - elapsed)
        let previousProjections = resume ? shiftProjectionLayers.mapValues { displayedProjection(of: $0) } : [:]
        let previousLayers = slotLayers
        let previousFadeStarts = slotDecorationFadeStarts
        return StripRenderBaseline(
            oldSlots: oldSlots, oldDecorationScales: oldDecorationScales, now: now, previousLetters: previousLetters,
            canAnimate: canAnimate, dropInKey: dropInKey, previousShift: previousShift,
            resume: resume, elapsed: elapsed, shiftDuration: shiftDuration,
            previousProjections: previousProjections, previousLayers: previousLayers,
            previousFadeStarts: previousFadeStarts)
    }

    private func beginStripPass(_ model: StripRenderModel, layout: StripLayout, panel: NSPanel, style: StripStyle,
                                baseline: StripRenderBaseline) -> StripRenderPass {
        let (resume, elapsed, shiftDuration) = (baseline.resume, baseline.elapsed, baseline.shiftDuration)
        let dropInKey = baseline.dropInKey
        // A superseded fall must not hit the remaining cards. Once contact has happened,
        // its additive spring response can finish even across another switch.
        if !resume {
            cancelPendingLanding(dropInLanding)
            dropInLanding = nil
        }
        self.layout = layout
        slotLayers = [:]
        slotDecorationFadeStarts = [:]
        shiftProjectionLayers = [:]
        let size = model.panelFrameAppKit.size
        let scale = panel.backingScaleFactor
        if scale != style.scale { renderedStyle = nil }
        let baseScale = max(1.12, layout.previewSizeScale)
        let rasterScale = scale * baseScale
        // Keep the 20 pt workspace label below 40% of the card height on compact strips.
        let decorationScale = min(baseScale, layout.previewSizeScale * 2.5)
        // Sample the shift curve once for the card, shear, and decorations.
        let shiftSteps = shiftDuration > 0 ? max(16, Int((shiftDuration * 120).rounded(.up))) : 0
        let plan = activeShift?.plan
        let inheritedDrop = plan?.drop != nil && (dropInKey == nil ||
            model.shiftOrigins.values.contains { $0.velocity != 0 })
        var times = shiftSteps > 0 ? (0...shiftSteps).map { elapsed + shiftDuration * Double($0) / Double(shiftSteps) } : []
        // A drop can land between two samples while its neighbors keep moving.
        // Give every layer the same contact key so interpolation ends at impact.
        var keyTimes: [NSNumber]?
        if let contact = plan?.drop?.duration, contact > elapsed, contact < elapsed + shiftDuration,
           let i = times.firstIndex(where: { $0 >= contact }), i > 0,
           min(times[i] - contact, contact - times[i - 1]) > 1e-7 {
            times.insert(contact, at: i)
            keyTimes = times.map { NSNumber(value: ($0 - elapsed) / shiftDuration) }
        }
        let letterTimes = times.isEmpty ? [0.0] : times.map { $0 - elapsed }
        let shiftTiming = CAMediaTimingFunction(name: .linear)
        return StripRenderPass(
            model: model, layout: layout, style: style,
            baseline: baseline, size: size,
            scale: scale, decorationScale: decorationScale, rasterScale: rasterScale, plan: plan,
            inheritedDrop: inheritedDrop, times: times, keyTimes: keyTimes, letterTimes: letterTimes,
            shiftTiming: shiftTiming, iconFrames: Array(repeating: [StripRenderPass.SlotIcon](), count: times.count + 1))
    }

    private func renderStripSlot(_ slot: StripSlotLayout, at slotIndex: Int, pass: inout StripRenderPass) {
        let card: StripSlotCard
        var layers: StripSlotLayers
        (card, layers) = makeStripSlotCard(slot, at: slotIndex, pass: &pass)
        let scales = addSlotDecorationGroups(slot, card: card, layers: &layers, pass: &pass)
        var badged: Set<URL> = []
        func addRow(_ windows: [StripWindowLayout]?) {
            let iconRow = layOutSlotIconRow(slot, windows: windows, badged: &badged,
                                           card: card, scales: scales, layers: &layers, pass: pass)
            if !pass.style.snapshotsEnabled, let windows {
                fillWindows(windows, card: card, icons: iconRow, rankScale: scales.rankScale)
            }
            addSlotIcons(at: slotIndex, card: card, scales: scales, iconRow: iconRow, layers: layers, pass: &pass)
        }
        if pass.style.snapshotsEnabled {
            addRow(pass.style.iconsFollowWindows ? Array(slot.windowsInDesktopOrder.prefix(4)) : nil)
        } else {
            let windows = slot.windowsInDesktopOrder
            for group in windowIconGroups(windows.map(\.frameAX)) {
                addRow(group.map { windows[$0] })
            }
        }
        addSlotTitle(slot, at: slotIndex, card: card, scales: scales, layers: layers, pass: &pass)
        finishStripSlot(slot, card: card, layers: layers, pass: &pass)
    }

    private func makeStripSlotCard(_ slot: StripSlotLayout, at slotIndex: Int,
                                   pass: inout StripRenderPass) -> (StripSlotCard, StripSlotLayers) {
        let (model, plan, times, size, scale) = (pass.model, pass.plan, pass.times, pass.size, pass.scale)
        let (resume, elapsed, oldSlots) = (pass.resume, pass.elapsed, pass.oldSlots)
        let (previousLayers, previousProjections) = (pass.previousLayers, pass.previousProjections)
        let geom = slot.geometry
        let centerY = slot.centerY
        // Keep the compositor's current landing pose when snapshots or the slot order change.
        let wasVisible = (previousLayers[slot.key]?.opacity ?? 0) > 0
        var layers = StripSlotLayers(reusing: previousLayers[slot.key])
        let drop = slotIndex == 0 ? plan?.drop : nil
        let slotRemaining = times.map { plan?.remaining(at: $0, index: slotIndex) ?? 0 }
        let wrapper = layers.preview
        let rightEdge = geom.panelQuad[1]
        for layer in layers.wrappers {
            layer.sublayers = nil
            layer.removeAnimation(forKey: "position.y")
            layer.anchorPoint = CGPoint(x: rightEdge.x / size.width,
                                        y: (rightEdge.y + geom.panelQuad[2].y) / (2 * size.height))
            layer.frame = CGRect(origin: .zero, size: size)
        }
        layers.opacity = 1

        let item = CALayer()
        item.anchorPoint = .zero
        item.bounds = CGRect(origin: .zero, size: geom.itemSize)
        item.position = .zero
        item.transform = geom.homography.caTransform3D
        // Keep the gaps between screenshots on the card, but let icon corners expose the desktop.
        if pass.style.snapshotsEnabled { item.backgroundColor = NSColor(white: 0.06, alpha: 0.16).cgColor }

        var fills: [WindowID: CALayer] = [:]
        for window in slot.windows {
            let fill = pass.style.snapshotsEnabled ? nil : CALayer()
            fills[window.id] = fill
            item.addSublayer(makeWindowLayer(window, scale: scale, clippedTo: item.bounds, fill: fill))
        }

        if let plan {
            if resume, let old = oldSlots[slot.key], old != geom {
                let projection = previousProjections[slot.key] ?? .identity
                layers.shift = StripSlotShift(retargeting: old, displayedProjection: projection,
                                              to: geom, at: elapsed, plan: plan)
            } else if resume {
                layers.shift = previousLayers[slot.key]?.shift
            } else {
                layers.shift = StripSlotShift(
                    slot: geom, fromCenterY: centerY + plan.offset(at: 0, index: slotIndex),
                    previousSlot: drop == nil ? oldSlots[slot.key] : nil,
                    previousProjection: model.shiftOrigins[slot.key]?.projection ?? .identity)
            }
        }
        // A linked card can move even if its own target did not change.
        let poses = zip(times, slotRemaining).map { time, remaining in
            (offsetY: plan?.offset(at: time, index: slotIndex) ?? 0,
             projection: layers.shift?.projection(at: time, remaining: remaining) ?? .identity)
        }
        let projections = poses.map(\.projection)
        if !projections.isEmpty {
            pass.animateShift(wrapper, keyPath: "position.y", values: poses.map {
                NSNumber(value: wrapper.position.y + $0.offsetY)
            })
            let projectionLayer = CATransformLayer()
            projectionLayer.anchorPoint = .zero
            projectionLayer.bounds = wrapper.bounds
            projectionLayer.addSublayer(item)
            wrapper.addSublayer(projectionLayer)
            shiftProjectionLayers[slot.key] = projectionLayer
            pass.animateShift(projectionLayer, keyPath: "transform", values: projections.map {
                NSValue(caTransform3D: $0.caTransform3D)
            })
        } else {
            wrapper.addSublayer(item)
        }
        let card = StripSlotCard(geom: geom, wasVisible: wasVisible, drop: drop,
                                 slotRemaining: slotRemaining, wrapper: wrapper, item: item, fills: fills, poses: poses,
                                 projections: projections)
        return (card, layers)
    }

    private func addSlotDecorationGroups(_ slot: StripSlotLayout, card: StripSlotCard, layers: inout StripSlotLayers,
                                         pass: inout StripRenderPass) -> StripSlotScales {
        let (geom, wrapper, slotRemaining, projections) = (card.geom, card.wrapper, card.slotRemaining, card.projections)
        let (plan, resume, previousLayers, oldDecorationScales) =
            (pass.plan, pass.resume, pass.previousLayers, pass.oldDecorationScales)
        let rankScale = geom.decorationScale
        let initial = resume ? previousLayers[slot.key]?.initialScale : oldDecorationScales[slot.key]
        let startScale = plan == nil ? rankScale : initial ?? rankScale
        layers.initialScale = startScale
        let movingScales = slotRemaining.map { rankScale + (startScale - rankScale) * $0 }
        // Lay out in the decoration group's own coordinates. Its uniform scale changes the
        // lettering, icon pixels, row spacing and shadows together while the card changes rank.
        func decorationAnchors(_ projection: StripProjection, scale: CGFloat) -> StripDecorationAnchors {
            StripDecorationAnchors(slot: geom, content: slot.unionRect, projection: projection, scale: scale)
        }
        let anchors = decorationAnchors(.identity, scale: rankScale)
        let movingAnchors = projections.isEmpty && startScale == rankScale ? [] : movingScales.enumerated().map { i, scale in
            decorationAnchors(projections.indices.contains(i) ? projections[i] : .identity, scale: scale)
        }

        wrapper.addSublayer(layers.title)
        layers.foreground.addSublayer(layers.icons)
        for group in layers.decorations {
            group.anchorPoint = .zero
            group.bounds = wrapper.bounds
            group.setAffineTransform(CGAffineTransform(scaleX: rankScale, y: rankScale))
            group.allowsGroupOpacity = true
            if startScale != rankScale {
                pass.animateShift(group, keyPath: "transform.scale", values: movingScales.map { NSNumber(value: $0) })
            }
        }
        return StripSlotScales(rankScale: rankScale, movingScales: movingScales, anchors: anchors,
                               movingAnchors: movingAnchors)
    }

    /// One continuous backdrop for the whole accordion, including its exposed edges.
    private func fillWindows(_ windows: [StripWindowLayout], card: StripSlotCard, icons: StripIconRowPlan,
                             rankScale: CGFloat) {
        guard let row = icons.row, !icons.icons.isEmpty, let first = windows.first,
              let scale = card.fills[first.id]?.contentsScale else { return }
        let colors = icons.icons.map { $0.artwork?.background ?? Self.thumbnailPlaceholder }
        for window in windows { card.fills[window.id]?.backgroundColor = colors[0] }
        guard colors.dropFirst().contains(where: { $0 != colors[0] }) else { return }

        let area = windows.reduce(CGRect.null) { $0.union($1.itemRect) }
        guard !area.isEmpty, let context = CGContext(
            data: nil, width: Int(ceil(area.width * scale)), height: Int(ceil(area.height * scale)),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.scaleBy(x: CGFloat(context.width) / area.width, y: CGFloat(context.height) / area.height)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.setFillColor(colors[0])
        context.fill(area)
        func polygon(_ points: [CGPoint], _ color: CGColor) {
            context.setFillColor(color)
            context.addLines(between: points)
            context.fillPath()
        }
        // The card sides are vertical, so invert the horizontal projection at each
        // midpoint between marks. The two translucent triangles form a bevel.
        let h = card.geom.homography
        let step = area.width * row.step.dx * rankScale / max(1, first.hitRect.width)
        let skew = min(0.23 * step, area.height * 0.12)
        for i in 1..<colors.count where colors[i] != colors[i - 1] {
            let x = (row.origin.x + (CGFloat(i) - 0.5) * row.step.dx) * rankScale
            let split = h.width * (x - h.c) / (h.a - x * h.g)
            let top = CGPoint(x: split + skew, y: area.maxY)
            let bottom = CGPoint(x: split - skew, y: area.minY)
            polygon([bottom, top, CGPoint(x: area.maxX, y: area.maxY), CGPoint(x: area.maxX, y: area.minY)], colors[i])
            context.setAlpha(0.45)
            polygon([bottom, top, CGPoint(x: split - skew * 0.3, y: area.maxY)], colors[i])
            polygon([bottom, top, CGPoint(x: split + skew * 0.3, y: area.minY)], colors[i - 1])
            context.setAlpha(1)
        }
        guard let image = context.makeImage() else { return }
        for window in windows {
            guard let fill = card.fills[window.id] else { continue }
            let rect = window.itemRect
            fill.contents = image
            fill.contentsRect = CGRect(x: (rect.minX - area.minX) / area.width, y: (area.maxY - rect.maxY) / area.height,
                                       width: rect.width / area.width, height: rect.height / area.height)
        }
    }

    /// Keep icons and counters upright while their centers follow the projected window.
    private func centeredIconRow(in rect: CGRect, count: Int, card: StripSlotCard, scales: StripSlotScales,
                                 pass: StripRenderPass) -> (scale: CGFloat, row: IconRow, moving: [IconRow]) {
        let project = card.geom.homography.apply
        let center = project(CGPoint(x: rect.midX, y: rect.midY))
        let left = project(CGPoint(x: rect.minX, y: rect.midY))
        let right = project(CGPoint(x: rect.maxX, y: rect.midY))
        let top = project(CGPoint(x: rect.midX, y: rect.maxY))
        let bottom = project(CGPoint(x: rect.midX, y: rect.minY))
        // The two halves of a window have different widths in perspective.
        let width = 2 * min(center.x - left.x, right.x - center.x) / scales.rankScale
        let height = (top.y - bottom.y) / scales.rankScale
        let intervals = CGFloat(max(0, count - 1))
        let scale = min(pass.decorationScale, height / (iconSize + 4), width / (iconSize + 4 + intervals * iconSize * 0.82))
        let spacing = min(iconSize * scale, (width - (iconSize + 4) * scale) / max(1, intervals))
        func pose(_ projection: StripProjection, _ rank: CGFloat) -> IconRow {
            let point = projection.apply(center)
            let a = projection.apply(left), b = projection.apply(right)
            let slope = (b.y - a.y) / max(1, b.x - a.x)
            let step = CGVector(dx: spacing, dy: spacing * slope)
            let origin = CGPoint(x: point.x / rank - intervals * step.dx / 2,
                                 y: point.y / rank - intervals * step.dy / 2)
            return (origin, step, pass.size.width / rank)
        }
        return (scale, pose(.identity, scales.rankScale), zip(card.projections, scales.movingScales).map(pose))
    }

    private func layOutSlotIconRow(_ slot: StripSlotLayout, windows: [StripWindowLayout]?, badged: inout Set<URL>,
                                   card: StripSlotCard, scales: StripSlotScales,
                                   layers: inout StripSlotLayers, pass: StripRenderPass) -> StripIconRowPlan {
        let (model, size, rasterScale) = (pass.model, pass.size, pass.rasterScale)
        let (canAnimate, resume, previousLayers) = (pass.canAnimate, pass.resume, pass.previousLayers)
        let (now, letterTimes, wasVisible, drop) = (pass.now, pass.letterTimes, card.wasVisible, card.drop)
        let (rankScale, movingScales, anchors, movingAnchors) =
            (scales.rankScale, scales.movingScales, scales.anchors, scales.movingAnchors)
        let pids = windows?.map(\.pid) ?? Array(slot.applicationPIDsInDesktopOrder.prefix(4))
        var frames: [CGRect] = []
        let icons = pids.enumerated().compactMap { index, pid -> PreviewApplicationIcon? in
            guard let icon = previewApplicationIcon(for: pid, scale: rasterScale, framed: !pass.style.snapshotsEnabled) else { return nil }
            if let windows { frames.append(windows[index].frameAX) }
            return icon
        }
        if icons.count != pids.count || icons.contains(where: { $0.scale != rasterScale }) {
            renderedStyle = nil // retry missing resources
        }
        let badges = icons.map { icon in
            icon.applicationURL.flatMap { url in
                windows == nil || badged.insert(url).inserted ? dockBadges.label(for: url) : nil
            }.flatMap {
                Self.makeBadgeImage(text: $0, scale: rasterScale, isDockBadge: true)
            }
        }
        let badgeWidths = badges.compactMap { $0?.size.width }
        if !pass.style.snapshotsEnabled, let windows {
            let bounds = windows.reduce(CGRect.null) { $0.union($1.itemRect) }
            let line = centeredIconRow(in: bounds, count: icons.count, card: card, scales: scales, pass: pass)
            return StripIconRowPlan(icons: icons, badges: badges, decorationScale: line.scale,
                                    positions: icons.indices.map { CGPoint(x: $0, y: 0) },
                                    verticalStep: 0, badgeWidths: badgeWidths, row: line.row,
                                    movingRows: line.moving, spacedRows: line.moving, rowTimes: nil)
        }
        var positions = windows == nil ? icons.indices.map { CGPoint(x: $0, y: 0) } : windowIconPositions(frames)
        let columns = positions.map(\.x).max() ?? 0
        let rows = positions.map(\.y).max() ?? 0
        if !model.onLeft {
            for i in positions.indices { positions[i].x = columns - positions[i].x }
        }
        let step = icons.count >= 4 ? 19 : iconStep
        var decorationScale = pass.decorationScale
        if rows > 0 {
            // Reserve half the title plus a gap. The bottom icon is lifted by half its side minus 4,
            // and its counter extends 1 point above the icon.
            let room = card.geom.itemSize.height / rankScale - 14 * decorationScale
            decorationScale = min(decorationScale, max(0.65, room / (iconSize - 3 + rows * step)))
        }
        let iconSide = iconSize * decorationScale
        let spacing = step * decorationScale
        let labelSpacing = badgeWidths.count > 1 ? ((badgeWidths.max() ?? 0) + 2) * decorationScale : 0
        let minHorizontal = max(iconSide / 3, labelSpacing)
        let intervals = max(1, columns)
        func iconRow(_ anchors: StripDecorationAnchors, scale: CGFloat, minimum: CGFloat) -> IconRow? {
            guard let corner = anchors.iconCenter(distance: (iconSize / 2 - 7) * decorationScale,
                                                  lift: (iconSize / 2 - 4) * decorationScale) else { return nil }
            let step = anchors.iconRowStep(spacing: spacing, minHorizontal: minimum, maxVertical: iconSide / intervals)
            // Fit the whole row as the panel narrows while the icons keep their minimum size.
            let panelWidth = size.width / scale
            let half = min(iconSide, panelWidth) / 2
            let startX = min(max(corner.x, half), panelWidth - half)
            let room = model.onLeft ? panelWidth - half - startX : startX - half
            let fit = min(1, room / (intervals * abs(step.dx)))
            return (CGPoint(x: startX, y: corner.y), CGVector(dx: step.dx * fit, dy: step.dy * fit), panelWidth)
        }
        let row = iconRow(anchors, scale: rankScale, minimum: minHorizontal)
        let movingRows = zip(movingAnchors, movingScales).compactMap { iconRow($0, scale: $1, minimum: minHorizontal) }
        var spacedRows = movingRows
        var rowTimes: [TimeInterval]?
        if let row {
            let prior = canAnimate && wasVisible && (drop == nil || resume) ? previousLayers[slot.key]?.iconSpacing : nil
            let step = movingRows.first?.step ?? row.step
            let oldStep = iconRow(movingAnchors.first ?? anchors, scale: movingScales.first ?? rankScale,
                                  minimum: prior?.width ?? minHorizontal)?.step ?? step
            let change = StripIconSpacing(width: minHorizontal, step: step, previous: prior,
                                          oldStep: oldStep, after: now - letterStart)
            layers.iconSpacing = change
            if change.remaining > 0 {
                var keys = letterTimes
                while let last = keys.last, last < change.remaining {
                    keys.append(min(last + 1.0 / 120, change.remaining))
                }
                rowTimes = keys
                spacedRows = keys.enumerated().map { i, time in
                    var pose = movingRows.indices.contains(i) ? movingRows[i] : row
                    pose.step = change.sample(pose.step, at: time)
                    return pose
                }
            }
        }
        return StripIconRowPlan(icons: icons, badges: badges, decorationScale: decorationScale, positions: positions,
                                verticalStep: spacing, badgeWidths: badgeWidths, row: row,
                                movingRows: movingRows, spacedRows: spacedRows, rowTimes: rowTimes)
    }

    private func addSlotIcons(at slotIndex: Int, card: StripSlotCard, scales: StripSlotScales, iconRow: StripIconRowPlan,
                              layers: StripSlotLayers, pass: inout StripRenderPass) {
        let (scale, decorationScale, poses) = (pass.scale, iconRow.decorationScale, card.poses)
        let (rankScale, movingScales) = (scales.rankScale, scales.movingScales)
        let (icons, badges, iconSide) = (iconRow.icons, iconRow.badges, iconSize * decorationScale)
        let (row, movingRows, spacedRows, rowTimes) = (iconRow.row, iconRow.movingRows, iconRow.spacedRows, iconRow.rowTimes)
        func placeIcon(_ layer: CALayer, ink: CGRect, at center: (IconRow) -> CGPoint, row: IconRow) {
            layer.position = center(row)
            pass.animateShift(layer, keyPath: "position", values: spacedRows.map { NSValue(point: center($0)) }, timeline: rowTimes)
            // Reserve the destination immediately so the letter moves ahead of the widening row.
            guard !ink.isEmpty else { return }
            for frame in pass.iconFrames.indices {
                let point = movingRows.indices.contains(frame) ? center(movingRows[frame]) : layer.position
                let offset = poses.indices.contains(frame) ? poses[frame].offsetY : 0
                let factor = movingScales.indices.contains(frame) ? movingScales[frame] : rankScale
                let rect = ink.offsetBy(dx: point.x - layer.bounds.midX, dy: point.y - layer.bounds.midY)
                              .applying(CGAffineTransform(scaleX: factor, y: factor))
                pass.iconFrames[frame].append((slotIndex, rect.offsetBy(dx: 0, dy: offset)))
            }
        }
        // Counters on different rows can share a column. Fit each pair along either axis.
        let labeled = badges.indices.filter { badges[$0] != nil }
        let badgeWidth = iconRow.badgeWidths.max() ?? 0
        let badgeHeight = badges.compactMap { $0?.size.height }.max() ?? 0
        func badgeScale(_ row: IconRow) -> CGFloat {
            var result = decorationScale
            for (index, i) in labeled.enumerated() {
                for j in labeled.dropFirst(index + 1) {
                    let a = iconRow.positions[i], b = iconRow.positions[j]
                    let dx = (a.x - b.x) * row.step.dx
                    let dy = a.y == b.y ? 0 : (a.x - b.x) * row.step.dy + (a.y - b.y) * iconRow.verticalStep
                    result = min(result, max(abs(dx) / (badgeWidth + 2), abs(dy) / (badgeHeight + 2)))
                }
            }
            return result
        }
        guard let row else { return }
        let unreadScale = labeled.count < 2 ? decorationScale : movingRows.reduce(badgeScale(row)) { min($0, badgeScale($1)) }
        for (k, icon) in icons.enumerated() {
            let position = iconRow.positions[k]
            func iconCenter(_ row: IconRow) -> CGPoint {
                CGPoint(x: row.origin.x + position.x * row.step.dx,
                        y: row.origin.y + position.x * row.step.dy + position.y * iconRow.verticalStep)
            }
            let layer = CALayer()
            let artwork = pass.style.snapshotsEnabled ? nil : icon.artwork
            let side = artwork == nil ? iconSide : iconSide * 0.70
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.contents = artwork?.mark ?? icon.bitmap
            layer.contentsGravity = .resizeAspect
            layer.contentsScale = scale
            layer.zPosition = CGFloat(icons.count - k)
            layer.shadowOpacity = settings.stripShadowsEnabled && artwork?.isNearWhite != true ? Self.stripShadowOpacity : 0
            layer.shadowRadius = 3 * decorationScale
            layer.shadowOffset = CGSize(width: 0, height: -decorationScale)
            layers.icons.addSublayer(layer)
            let iconInk = artwork == nil ? icon.visibleUnitRect.applying(CGAffineTransform(scaleX: side, y: side)) : layer.bounds
            placeIcon(layer, ink: iconInk, at: iconCenter, row: row)

            if let badge = badges[k] {
                let badgeSize = CGSize(width: badge.size.width * unreadScale, height: badge.size.height * unreadScale)
                func badgeCenter(_ row: IconRow) -> CGPoint {
                    let icon = iconCenter(row)
                    let panelInset = badgeSize.width / 2 + decorationScale
                    // Straddle the painted corner, allowing for the icon's transparent margin.
                    let x = icon.x + iconSide / 2 - decorationScale - badgeSize.width / 2
                    let y = icon.y + iconSide / 2 + decorationScale - badgeSize.height / 2
                    return CGPoint(x: min(max(x, panelInset), row.panelWidth - panelInset), y: y)
                }
                let badgeLayer = CALayer()
                badgeLayer.bounds = CGRect(origin: .zero, size: badgeSize)
                badgeLayer.contents = badge.image
                badgeLayer.contentsScale = scale
                badgeLayer.zPosition = CGFloat(pass.layout.slots[slotIndex].windows.count + 1)
                badgeLayer.shadowOpacity = settings.stripShadowsEnabled ? Self.stripShadowOpacity : 0
                badgeLayer.shadowRadius = 1.5 * unreadScale
                badgeLayer.shadowOffset = .zero
                layers.icons.addSublayer(badgeLayer)
                let ink = badge.visibleUnitRect.applying(CGAffineTransform(scaleX: badgeSize.width, y: badgeSize.height))
                placeIcon(badgeLayer, ink: ink, at: badgeCenter, row: row)
                if let rowTimes, labeled.count > 1 {
                    let scales = spacedRows.map { min(1, badgeScale($0) / unreadScale) }
                    if scales.contains(where: { $0 < 1 }) {
                        pass.animateShift(badgeLayer, keyPath: "transform.scale",
                                          values: scales.map { NSNumber(value: Double($0)) }, timeline: rowTimes)
                    }
                }
            }
        }
    }

    private func addSlotTitle(_ slot: StripSlotLayout, at slotIndex: Int, card: StripSlotCard, scales: StripSlotScales,
                              layers: StripSlotLayers, pass: inout StripRenderPass) {
        let (size, scale, rasterScale, decorationScale) = (pass.size, pass.scale, pass.rasterScale, pass.decorationScale)
        let (poses, rankScale, movingScales) = (card.poses, scales.rankScale, scales.movingScales)
        let (anchors, movingAnchors) = (scales.anchors, scales.movingAnchors)
        let topCorner = anchors.topRight
        let maxTitleWidth = size.width / decorationScale - 2 * Self.decorationEdgeInset
        if !slot.badgeText.isEmpty, topCorner.x.isFinite, topCorner.y.isFinite,
           let badge = Self.makeBadgeImage(text: slot.badgeText, scale: rasterScale, maxWidth: maxTitleWidth) {
            let badgeSize = CGSize(width: badge.size.width * decorationScale, height: badge.size.height * decorationScale)
            let halfWidth = badgeSize.width / 2
            let badgeLayer = CALayer()
            badgeLayer.bounds = CGRect(origin: .zero, size: badgeSize)
            badgeLayer.contents = badge.image
            badgeLayer.contentsScale = scale
            badgeLayer.shadowOpacity = settings.stripShadowsEnabled ? Self.stripShadowOpacity : 0
            badgeLayer.shadowRadius = 3 * decorationScale
            badgeLayer.shadowOffset = CGSize(width: 0, height: -decorationScale)
            let corner = CALayer()
            layers.title.addSublayer(corner)
            corner.addSublayer(badgeLayer)
            let poses: [StripRenderPass.LabelPose] = pass.iconFrames.indices.map { i in
                let pose = movingAnchors.indices.contains(i) ? movingAnchors[i] : anchors
                let offset = poses.indices.contains(i) ? poses[i].offsetY : 0
                let factor = movingScales.indices.contains(i) ? movingScales[i] : rankScale
                let inset = (Self.decorationEdgeInset * decorationScale + halfWidth) * factor
                let x = min(max(pose.topRight.x * factor, inset), size.width - inset)
                return (CGPoint(x: x, y: pose.topRight.y * factor + offset),
                        pose.rightEdgeCenterY * factor + offset, offset, factor)
            }
            let ink = badge.visibleUnitRect.applying(CGAffineTransform(scaleX: badgeSize.width, y: badgeSize.height))
                           .offsetBy(dx: -badgeSize.width / 2, dy: -badgeSize.height / 2)
            pass.labels.append((slotIndex, badgeLayer, ink, poses))
        }
    }

    private func finishStripSlot(_ slot: StripSlotLayout, card: StripSlotCard, layers: StripSlotLayers,
                                 pass: inout StripRenderPass) {
        let (wrapper, item, wasVisible, drop) = (card.wrapper, card.item, card.wasVisible, card.drop)
        let (now, previousFadeStarts) = (pass.now, pass.previousFadeStarts)
        pass.renderedPreviews.append(wrapper)
        pass.renderedIcons.append(layers.foreground)
        // The strip recreates layers when it updates. Continue fading from the original start time.
        slotLayers[slot.key] = layers
        if drop != nil {
            pass.dropLayers = [item] + layers.decorations
        } else if wrapper.opacity > 0 {
            if !wasVisible {
                pass.newDecorations.append(slot.key)
            } else if let start = previousFadeStarts[slot.key], now < start + slotDecorationFadeDuration {
                fadeSlotDecorations(slot.key, startingAt: start)
            }
        }
    }

    private func placeStageLetters(_ pass: inout StripRenderPass) {
        let (layout, animated, letterTimes, previousLetters) = (pass.layout, pass.style.animated, pass.letterTimes, pass.previousLetters)
        for (slotIndex, label, ink, poses) in pass.labels {
            let key = layout.slots[slotIndex].key
            // Icon geometry constrains the letter. Opacity stays with the
            // existing decoration group so a rebuild cannot blink an icon.
            // The parent follows the projected corner. Only the child has inertia.
            let corners = poses.map { CGPoint(x: $0.anchor.x / $0.scale, y: ($0.anchor.y - $0.wrapperY) / $0.scale) }
            guard let corner = label.superlayer, let resting = corners.last else { continue }
            corner.position = resting
            if corners.contains(where: { $0 != resting }) {
                pass.animateShift(corner, keyPath: "position", values: corners.dropLast().map(NSValue.init(point:)))
            }
            let limits = letterTimes.indices.map { i -> StripLetterMotion.Limit in
                // The extra geometry sample is the model pose, not another tick.
                let frame = i == letterTimes.count - 1 ? poses.count - 1 : i
                let pose = poses[frame], icons = pass.iconFrames[frame]
                return .init(anchor: pose.anchor, ink: ink, scale: pose.scale, minimumY: pose.minimumY,
                             neighbors: icons.compactMap { $0.slot == slotIndex ? nil : $0.frame },
                             own: icons.compactMap { $0.slot == slotIndex ? $0.frame : nil })
            }
            let motion = StripLetterMotion(times: letterTimes, limits: limits, previous: animated ? previousLetters[key] : nil)
            letters[key] = (label, motion)
            label.position.y = -limits[limits.count - 1].required
            guard motion.states.contains(where: { $0.offset != -label.position.y }) else { continue }
            pass.animateShift(label, keyPath: "position.y", values: motion.states.map { NSNumber(value: Double(-$0.offset)) },
                              timeline: motion.times)
        }
    }

    /// Returns when the layers were published, for the timing log.
    private func publishStripPass(_ pass: inout StripRenderPass, root: CALayer) -> CFTimeInterval {
        let (layout, plan, dropInKey, now) = (pass.layout, pass.plan, pass.dropInKey, pass.now)
        let (previousShift, inheritedDrop) = (pass.previousShift, pass.inheritedDrop)
        let (renderedPreviews, renderedIcons, dropLayers) = (pass.renderedPreviews, pass.renderedIcons, pass.dropLayers)
        let (newDecorations, pending) = (pass.newDecorations, pass.pending)
        let impact = dropInKey == nil ? nil : plan?.drop.map {
            plan?.landing ?? StripLandingMotion(dropIn: $0, neighborsBelow: layout.slots.count - 1,
                               swayStrength: 1)
        }
        let previousBand = clickCatcher.frame
        clickCatcher.frame = layout.clickCaptureRect
        root.sublayers = [trailingClickCatcher, clickCatcher] + renderedPreviews + renderedIcons
        let publish = CACurrentMediaTime()
        let keyStart = activeShift?.publish(at: publish, sampledAt: now, previous: previousShift,
                                            inheritedDrop: inheritedDrop) ?? now
        letterStart = keyStart
        // When the strip shrinks, cards still move through the old band; a click there must not reach the desktop.
        holdClickBand(previousBand, until: pending.map { keyStart + $0.2.duration }.max())
        let shiftStart = activeShift?.start ?? now
        if let motion = plan?.drop, publish < shiftStart + motion.fadeDuration {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = motion.fadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            for group in dropLayers {
                fade.beginTime = group.convertTime(shiftStart, from: nil)
                group.add(fade, forKey: "opacity")
            }
        }
        for key in newDecorations {
            fadeSlotDecorations(key, startingAt: impact == nil ? now : shiftStart)
        }
        for (layer, path, animation) in pending {
            animation.beginTime = layer.convertTime(keyStart, from: nil)
            layer.add(animation, forKey: path)
        }
        for layers in slotLayers.values { layers.mirrorAnimation(forKey: "position.y") }
        if let key = dropInKey, let drop = plan?.drop, let motion = impact, layout.slots.first?.key == key {
            let landing = LandingSway(motion: motion, start: shiftStart + drop.duration)
            dropInLanding = landing
            animateStripLanding(landing: landing)
        }
        return publish
    }
}

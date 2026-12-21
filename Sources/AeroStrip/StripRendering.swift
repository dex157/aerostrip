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
    let awaitingAttachment: Bool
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
    let animated: Bool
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
    let centerY: CGFloat
    let wasVisible: Bool
    let drop: StripDropInMotion?
    let slotRemaining: [CGFloat]
    let wrapper: CALayer
    let item: CALayer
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

/// A card's application icons, their dock badges and the row poses they follow.
private struct StripIconRowPlan {
    let icons: [MacOSWorkspaceVisualAdapter.PreviewApplicationIcon]
    let badges: [(image: CGImage, size: CGSize, visibleUnitRect: CGRect)?]
    let iconSide: CGFloat
    let badgeWidths: [CGFloat]
    let row: IconRow?
    let movingRows: [IconRow]
    let spacedRows: [IconRow]
    let rowTimes: [TimeInterval]?
}

extension MacOSWorkspaceVisualAdapter {
    func renderStrip(_ model: StripRenderModel, layout: StripLayout) {
        guard let panel, let root = panel.contentView?.layer else { return }
        let began = CACurrentMediaTime()
        let animated = settings.stripAnimationsEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let style = StripStyle(scale: panel.backingScaleFactor, shadows: settings.stripShadowsEnabled, animated: animated)
        if renderedStyle == style, self.layout == layout, model.shiftPlan == nil, model.dropInStageKey == nil,
           slotLayers.values.allSatisfy({ $0.opacity == 1 }) {
            refreshThumbnails()
            return
        }
        let baseline = captureStripBaseline(model, layout: layout, style: style, animated: animated)
        panel.setFrame(model.panelFrameAppKit, display: false)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var pass = beginStripPass(model, layout: layout, panel: panel, style: style, animated: animated, baseline: baseline)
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
        let awaitingAttachment = false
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
            awaitingAttachment: awaitingAttachment, resume: resume, elapsed: elapsed, shiftDuration: shiftDuration,
            previousProjections: previousProjections, previousLayers: previousLayers,
            previousFadeStarts: previousFadeStarts)
    }

    private func beginStripPass(_ model: StripRenderModel, layout: StripLayout, panel: NSPanel, style: StripStyle,
                                animated: Bool, baseline: StripRenderBaseline) -> StripRenderPass {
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
        slotCenterYs = [:]
        let size = model.panelFrameAppKit.size
        let scale = panel.backingScaleFactor
        if scale != style.scale { renderedStyle = nil }
        let decorationScale = max(1.12, layout.previewSizeScale)
        let rasterScale = scale * decorationScale
        // Sample the shift curve once for the card, shear, and decorations.
        let shiftSteps = shiftDuration > 0 ? max(16, Int((shiftDuration * 120).rounded(.up))) : 0
        let plan = activeShift?.plan
        let inheritedDrop = plan?.drop != nil && (dropInKey == nil ||
            model.shiftOrigins.values.contains { $0.pinnedSlot != nil || $0.timeToContact != 0 || $0.velocity != 0 })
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
            model: model, layout: layout, animated: animated, baseline: baseline, size: size,
            scale: scale, decorationScale: decorationScale, rasterScale: rasterScale, plan: plan,
            inheritedDrop: inheritedDrop, times: times, keyTimes: keyTimes, letterTimes: letterTimes,
            shiftTiming: shiftTiming, iconFrames: Array(repeating: [StripRenderPass.SlotIcon](), count: times.count + 1))
    }

    private func renderStripSlot(_ slot: StripSlotLayout, at slotIndex: Int, pass: inout StripRenderPass) {
        let card: StripSlotCard
        var layers: StripSlotLayers
        (card, layers) = makeStripSlotCard(slot, at: slotIndex, pass: &pass)
        let scales = addSlotDecorationGroups(slot, card: card, layers: &layers, pass: &pass)
        let iconRow = layOutSlotIconRow(slot, card: card, scales: scales, layers: &layers, pass: pass)
        addSlotIcons(at: slotIndex, card: card, scales: scales, iconRow: iconRow, layers: layers, pass: &pass)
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
        let pin = model.shiftOrigins[slot.key]?.pinnedSlot
        var layers = StripSlotLayers(reusing: pin == nil ? previousLayers[slot.key] : nil)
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
        // The backing layer shows gaps between the card's windows as part of the card.
        item.backgroundColor = NSColor(white: 0.06, alpha: 0.16).cgColor

        for w in slot.windows {
            item.addSublayer(makeWindowLayer(
                image: store.thumbnailImage(for: w.id, matching: w.frameAX.size), rect: w.itemRect, scale: scale,
                clippedTo: item.bounds, thumbnailID: w.id,
                windowScale: w.itemRect.width / max(1, w.frameAX.width)
            ))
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
                    previousSlot: drop == nil && pin == nil ? oldSlots[slot.key] : nil,
                    previousProjection: model.shiftOrigins[slot.key]?.projection ?? .identity,
                    pinnedSlot: pin)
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
        let card = StripSlotCard(geom: geom, centerY: centerY, wasVisible: wasVisible, drop: drop,
                                 slotRemaining: slotRemaining, wrapper: wrapper, item: item, poses: poses,
                                 projections: projections)
        return (card, layers)
    }

    private func addSlotDecorationGroups(_ slot: StripSlotLayout, card: StripSlotCard, layers: inout StripSlotLayers,
                                         pass: inout StripRenderPass) -> StripSlotScales {
        let (geom, wrapper, slotRemaining, projections) = (card.geom, card.wrapper, card.slotRemaining, card.projections)
        let (plan, resume, previousLayers, oldDecorationScales) =
            (pass.plan, pass.resume, pass.previousLayers, pass.oldDecorationScales)
        let rankScale = StageStripMath.decorationScale(at: geom.index)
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

    private func layOutSlotIconRow(_ slot: StripSlotLayout, card: StripSlotCard, scales: StripSlotScales,
                                   layers: inout StripSlotLayers, pass: StripRenderPass) -> StripIconRowPlan {
        let (model, size, rasterScale, decorationScale) = (pass.model, pass.size, pass.rasterScale, pass.decorationScale)
        let (canAnimate, resume, previousLayers) = (pass.canAnimate, pass.resume, pass.previousLayers)
        let (now, letterTimes, wasVisible, drop) = (pass.now, pass.letterTimes, card.wasVisible, card.drop)
        let (rankScale, movingScales, anchors, movingAnchors) =
            (scales.rankScale, scales.movingScales, scales.anchors, scales.movingAnchors)
        let pids = slot.applicationPIDsInDesktopOrder.prefix(4)
        let icons = pids.compactMap { previewApplicationIcon(for: $0, scale: rasterScale) }
        if icons.count != pids.count || icons.contains(where: { $0.scale != rasterScale }) {
            renderedStyle = nil // retry missing resources
        }
        let badges = icons.map { icon in
            icon.applicationURL.flatMap { dockBadges.label(for: $0) }.flatMap {
                Self.makeBadgeImage(text: $0, scale: rasterScale, isDockBadge: true)
            }
        }
        let iconSide = iconSize * decorationScale
        let spacing = (icons.count >= 4 ? 19 : iconStep) * decorationScale
        let badgeWidths = badges.compactMap { $0?.size.width }
        let labelSpacing = badgeWidths.count > 1 ? ((badgeWidths.max() ?? 0) + 2) * decorationScale : 0
        let minHorizontal = max(iconSide / 3, labelSpacing)
        let intervals = CGFloat(max(1, icons.count - 1))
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
        return StripIconRowPlan(icons: icons, badges: badges, iconSide: iconSide, badgeWidths: badgeWidths, row: row,
                                movingRows: movingRows, spacedRows: spacedRows, rowTimes: rowTimes)
    }

    private func addSlotIcons(at slotIndex: Int, card: StripSlotCard, scales: StripSlotScales, iconRow: StripIconRowPlan,
                              layers: StripSlotLayers, pass: inout StripRenderPass) {
        let (model, scale, decorationScale, poses) = (pass.model, pass.scale, pass.decorationScale, card.poses)
        let (rankScale, movingScales) = (scales.rankScale, scales.movingScales)
        let (icons, badges, iconSide, badgeWidths) = (iconRow.icons, iconRow.badges, iconRow.iconSide, iconRow.badgeWidths)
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
        // Several long unread counts can exceed the panel even though their icons fit.
        let labeled = badges.indices.filter { badges[$0] != nil }
        let nearest = zip(labeled, labeled.dropFirst()).map { $1 - $0 }.min()
        var unreadScale = decorationScale
        if let row, let nearest, let widest = badgeWidths.max() {
            let minStep = movingRows.reduce(abs(row.step.dx)) { min($0, abs($1.step.dx)) }
            unreadScale = min(unreadScale, minStep * CGFloat(nearest) / (widest + 2))
        }
        for (k, icon) in icons.enumerated() {
            guard let row else { continue }
            let indexFromEdge = CGFloat(model.onLeft ? k : icons.count - 1 - k)
            func iconCenter(_ row: IconRow) -> CGPoint {
                CGPoint(x: row.origin.x + indexFromEdge * row.step.dx, y: row.origin.y + indexFromEdge * row.step.dy)
            }
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
            layer.contents = icon.bitmap
            layer.contentsScale = scale
            layer.zPosition = CGFloat(icons.count - k)
            layer.shadowOpacity = settings.stripShadowsEnabled ? Self.stripShadowOpacity : 0
            layer.shadowRadius = 3 * decorationScale
            layer.shadowOffset = CGSize(width: 0, height: -decorationScale)
            layers.icons.addSublayer(layer)
            let iconInk = icon.visibleUnitRect.applying(CGAffineTransform(scaleX: iconSide, y: iconSide))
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
                badgeLayer.zPosition = 5
                badgeLayer.shadowOpacity = settings.stripShadowsEnabled ? Self.stripShadowOpacity : 0
                badgeLayer.shadowRadius = 1.5 * unreadScale
                badgeLayer.shadowOffset = .zero
                layers.icons.addSublayer(badgeLayer)
                let ink = badge.visibleUnitRect.applying(CGAffineTransform(scaleX: badgeSize.width, y: badgeSize.height))
                placeIcon(badgeLayer, ink: ink, at: badgeCenter, row: row)
                if let rowTimes, let nearest, let widest = badgeWidths.max() {
                    let needed = (widest + 2) * unreadScale
                    let scales = spacedRows.map { min(1, abs($0.step.dx) * CGFloat(nearest) / needed) }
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
        let (wrapper, item, wasVisible, drop, centerY) = (card.wrapper, card.item, card.wasVisible, card.drop, card.centerY)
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
        slotCenterYs[slot.key] = centerY
    }

    private func placeStageLetters(_ pass: inout StripRenderPass) {
        let (layout, animated, letterTimes, previousLetters) = (pass.layout, pass.animated, pass.letterTimes, pass.previousLetters)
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
        let (previousShift, awaitingAttachment, inheritedDrop) = (pass.previousShift, pass.awaitingAttachment, pass.inheritedDrop)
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
                                            awaitingAttachment: awaitingAttachment || inheritedDrop) ?? now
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
        if let key = dropInKey, let drop = plan?.drop, let motion = impact, let slot = layout.slot(forKey: key) {
            let landing = LandingSway(motion: motion, start: shiftStart + drop.duration, slot: slot.geometry.screenQuad)
            dropInLanding = landing
            animateStripLanding(key, landing: landing)
        }
        return publish
    }
}

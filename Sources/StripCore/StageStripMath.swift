import CoreGraphics
import Foundation
import simd

/// Quadrilateral for a thumbnail slot in AppKit screen coordinates (Y up).
public struct SlotQuad: Equatable, Sendable {
    public let leftX: CGFloat
    public let rightX: CGFloat
    public let leftBottomY: CGFloat
    public let leftTopY: CGFloat
    public let rightBottomY: CGFloat
    public let rightTopY: CGFloat
    public let onLeft: Bool

    public init(
        leftX: CGFloat,
        rightX: CGFloat,
        leftBottomY: CGFloat,
        leftTopY: CGFloat,
        rightBottomY: CGFloat,
        rightTopY: CGFloat,
        onLeft: Bool
    ) {
        self.leftX = leftX
        self.rightX = rightX
        self.leftBottomY = leftBottomY
        self.leftTopY = leftTopY
        self.rightBottomY = rightBottomY
        self.rightTopY = rightTopY
        self.onLeft = onLeft
    }
}

/// Constant acceleration from rest or a continued preview fall, with contact velocity in points per second.
public struct StripDropInMotion: Equatable, Sendable {
    public static let height: CGFloat = 144
    public let height: CGFloat
    public let physics: MotionPhysics
    public let duration: TimeInterval
    public let impactSpeed: CGFloat
    private let initialSpeed: CGFloat
    package var fadeDuration: TimeInterval { min(0.20, duration) }

    public init(physics: MotionPhysics, height: CGFloat = Self.height) {
        self.init(physics: physics, height: height, clearAt: 0)
    }

    init(physics: MotionPhysics, height: CGFloat, clearAt: TimeInterval, initialSpeed: CGFloat = 0) {
        self.initialSpeed = initialSpeed
        self.physics = physics
        self.height = height.isFinite ? max(0, height) : 0
        // Gravity is the acceleration of a card spring stretched by 8% of a drop.
        let scale = SpringPlan.Role.cardShift.frequencyScale
        let gravity = CGFloat(Double(Self.height) * 0.08 * physics.stiffness * scale * scale / physics.mass)
        // Start falling immediately. Reduce acceleration when the slot needs
        // longer to clear, keeping the contact speed consistent with y(t).
        let twiceHeight = 2 * self.height
        let finalSpeed = (initialSpeed * initialSpeed + gravity * twiceHeight).squareRoot()
        let freeFall = initialSpeed == 0 ? (twiceHeight / gravity).squareRoot() : twiceHeight / (finalSpeed + initialSpeed)
        duration = max(clearAt, TimeInterval(freeFall))
        let mean: CGFloat = duration > 0 ? self.height / CGFloat(duration) : 0
        // When the row needs longer than coasting would take, brake smoothly
        // with a rational curve so the card never crosses the slot early.
        impactSpeed = initialSpeed > mean ? mean * mean / initialSpeed : 2 * mean - initialSpeed
    }

    public func offset(at elapsed: TimeInterval) -> CGFloat {
        guard elapsed < duration, height > 0 else { return 0 }
        let t = max(0, elapsed) / duration
        if initialSpeed == 0 { return height * (1 - t * t) }
        let k = initialSpeed * duration / height
        if k > 1 { return height * (1 - t) / (1 + (k - 1) * t) }
        return height * (1 - t) * (1 + (1 - k) * t)
    }

    func speed(at elapsed: TimeInterval) -> CGFloat {
        guard duration > 0, height > 0 else { return 0 }
        let t = min(1, max(0, elapsed) / duration)
        let k = initialSpeed * duration / height
        if k > 1 {
            let denominator = 1 + (k - 1) * t
            return initialSpeed / (denominator * denominator)
        }
        return initialSpeed + (impactSpeed - initialSpeed) * t
    }
}

/// The flying copy and its strip card sample the same right-edge rotation through the handoff.
public struct StripLandingMotion: Sendable {

    public var duration: TimeInterval { springs.duration }
    private let impactIndex: Int
    private var springs: StripSprings
    private var verticalArm: CGFloat

    /// AeroStrip: the same sway for a card that rises into a strip pinned to the top.
    package func mirrored() -> StripLandingMotion {
        var copy = self
        copy.verticalArm = -verticalArm
        return copy
    }

    package func verticalOffset(for angle: CGFloat) -> CGFloat { verticalArm * sin(angle) }

    /// Local Y-up coordinates relative to the midpoint of the right edge.
    package func projection(angle: CGFloat, width: CGFloat, sizeScale: CGFloat) -> StripProjection {
        StripProjection(simd_double3x3(columns: (
            .init(cos(Double(angle)), 0, sin(Double(angle)) / max(90, 2.2 * Double(width))),
            .init(0, 1, 0),
            .init(0, Double(verticalOffset(for: angle) * sizeScale), 1)
        )))
    }

    public init(dropIn: StripDropInMotion, neighborsBelow: Int, swayStrength: CGFloat = 1) {
        self.init(physics: dropIn.physics, impactSpeed: dropIn.impactSpeed,
                  lever: StripMetrics.workspacePreview.slotPitch, neighborsBelow: neighborsBelow,
                  swayStrength: swayStrength, verticalArm: 20)
    }

    /// Speed magnitude in pt/s and lever (usually card width) in pt at contact or release.
    public init(physics: MotionPhysics, impactSpeed: CGFloat, lever: CGFloat,
                neighborsAbove: Int = 0, neighborsBelow: Int = 0,
                swayStrength: CGFloat = 1, verticalArm: CGFloat = 0) {
        self.verticalArm = verticalArm
        impactIndex = max(0, neighborsAbove)
        let count = impactIndex + 1 + max(0, neighborsBelow)
        let speed = lever.isFinite && lever > 0 ? impactSpeed / lever : 0
        guard speed.isFinite, speed > 0, swayStrength.isFinite, swayStrength > 0.01 else {
            springs = StripSprings(physics, offsets: [], velocities: [], tolerance: 0)
            return
        }
        // Split the signed impulse at contact. Each touching neighbor receives
        // an eighth immediately. Only the links carry it farther along the row.
        let sign: Double = -1
        let impulse = sign * 16 * (speed / (speed + 7)) * swayStrength / physics.mass
        var v = Array(repeating: 0.0, count: count)
        v[impactIndex] = impulse
        for i in [impactIndex - 1, impactIndex + 1] where v.indices.contains(i) {
            v[i] = impulse / 8
            v[impactIndex] -= v[i]
        }
        springs = StripSprings(physics, offsets: Array(repeating: 0, count: count), velocities: v,
                               tolerance: .pi / 18000)
    }

    package func angles(atDistance distance: Int) -> [CGFloat] {
        let i = impactIndex + distance
        guard springs.duration > 0, springs.tracks.indices.contains(i) else { return [] }
        return springs.tracks[i].map { CGFloat($0) }
    }
}

/// AeroStrip: where the column of cards sits in the strip. `.top` puts the most recent card at the bottom of
/// the column, so new cards rise into it from below.
public enum StripAlignment: String, Equatable, Sendable { case center, top, bottom }

public struct StripMetrics: Equatable, Sendable {
    public var alignment: StripAlignment = .center
    /// Gap between the column and the panel edge it is pinned to.
    public var alignmentMargin: CGFloat = 16
    public static let workspacePreview = workspacePreview(sizePercent: 100, spacing: 16)

    public static func workspacePreview(
        sizePercent: CGFloat, spacing: CGFloat, perspectivePercent: CGFloat = 100
    ) -> StripMetrics {
        let scale = sizePercent / 100
        let strength = min(max(perspectivePercent, 0), 100)
        let maximumAngle: CGFloat = 61
        let degrees = maximumAngle * strength / 100
        let angle = degrees * .pi / 180
        let originalAngle = maximumAngle * .pi / 180
        var metrics = StripMetrics(previewScale: 1.19 * scale, rotationDegrees: degrees, spacing: spacing,
                                   perspectivePercent: strength)
        metrics.sizeScale = scale
        metrics.outwardExtension = 8 * scale
        metrics.projectedExtension = metrics.outwardExtension * sin(2 * angle) / sin(2 * originalAngle)
        // Widen the panel for face-on cards. Keep room for app icons when cards turn edge-on.
        metrics.panelWidthScale = max(1, cos(angle) / cos(originalAngle))
        metrics.planeFitFactor = max(cos(angle), cos(originalAngle))
        return metrics
    }

    private(set) var sizeScale: CGFloat = 1
    private let baseEdgeInset: CGFloat
    private let baseOverhang: CGFloat
    public var edgeInset: CGFloat { baseEdgeInset * sizeScale }
    public var overhang: CGFloat { baseOverhang * sizeScale }
    public let slotPitch: CGFloat
    public let trapezoid: CGFloat
    public let foreshortening: CGFloat
    fileprivate var outwardExtension: CGFloat = 0
    fileprivate var projectedExtension: CGFloat = 0
    private var panelWidthScale: CGFloat = 1
    fileprivate var planeFitFactor: CGFloat
    private let previewScale: CGFloat
    private let spacing: CGFloat

    var maxPreviewHeight: CGFloat { slotPitch - spacing }

    public init(
        edgeInset: CGFloat = 12,
        overhang: CGFloat = 8,
        slotPitch: CGFloat = 138,
        trapezoid: CGFloat = 1.5,
        foreshortening: CGFloat = 0.6,
        previewScale: CGFloat = 1,
        spacing: CGFloat = 32
    ) {
        self.baseEdgeInset = edgeInset
        self.baseOverhang = overhang
        self.slotPitch = slotPitch
        self.trapezoid = trapezoid
        self.foreshortening = foreshortening
        self.planeFitFactor = foreshortening
        self.previewScale = previewScale
        self.spacing = spacing
    }

    public init(previewScale: CGFloat, rotationDegrees: CGFloat, spacing: CGFloat, perspectivePercent: CGFloat = 100) {
        let angle = rotationDegrees * .pi / 180
        self.init(
            slotPitch: 106 * previewScale + spacing,
            trapezoid: 1 + sin(angle) / 0.8 * 0.5 * (min(max(perspectivePercent, 0), 100) / 100),
            foreshortening: cos(angle),
            previewScale: previewScale,
            spacing: spacing
        )
    }

    public func panelWidth(baseWidth: CGFloat) -> CGFloat {
        let margins = 2 * baseEdgeInset + baseOverhang
        return margins * sizeScale + max(1, baseWidth - margins) * previewScale * panelWidthScale
    }
}

/// Perspective transform from a rectangle (width × height) to the given quadrilateral `quad`.
public struct PerspectiveHomography: Equatable, Sendable {
    public let a, b, c, d, e, f, g, h: CGFloat
    public let width, height: CGFloat

    public init(width: CGFloat, height: CGFloat, quad q: [CGPoint]) {
        self.width = width
        self.height = height
        let dx1 = q[1].x - q[2].x
        let dx2 = q[3].x - q[2].x
        let dx3 = q[0].x - q[1].x + q[2].x - q[3].x
        let dy1 = q[1].y - q[2].y
        let dy2 = q[3].y - q[2].y
        let dy3 = q[0].y - q[1].y + q[2].y - q[3].y
        let den = dx1 * dy2 - dx2 * dy1
        g = (dx3 * dy2 - dx2 * dy3) / den
        h = (dx1 * dy3 - dx3 * dy1) / den
        a = q[1].x - q[0].x + g * q[1].x
        b = q[3].x - q[0].x + h * q[3].x
        c = q[0].x
        d = q[1].y - q[0].y + g * q[1].y
        e = q[3].y - q[0].y + h * q[3].y
        f = q[0].y
    }

    public var isValid: Bool {
        width >= 1 && height >= 1 && [a, b, c, d, e, f, g, h].allSatisfy(\.isFinite)
    }

    public func apply(_ p: CGPoint) -> CGPoint {
        let u = p.x / width
        let v = p.y / height
        let w = g * u + h * v + 1
        return CGPoint(x: (a * u + b * v + c) / w, y: (d * u + e * v + f) / w)
    }

    public func matrixComponents() -> (
        m11: CGFloat, m21: CGFloat, m41: CGFloat,
        m12: CGFloat, m22: CGFloat, m42: CGFloat,
        m14: CGFloat, m24: CGFloat
    ) {
        (a / width, b / height, c, d / width, e / height, f, g / width, h / height)
    }
}

public struct StripSlotGeometry: Equatable, Sendable {
    public let index: Int
    public let itemSize: CGSize
    public let panelQuad: [CGPoint]
    public let screenQuad: SlotQuad
    public let homography: PerspectiveHomography
    public let centerY: CGFloat
    let centerConvergence: CGFloat
}

/// Projective map on the strip or flight panel. A change in group aspect ratio can change the
/// ratio of the two vertical edges, so an affine map cannot match all four corners.
public struct StripProjection: Equatable, Sendable {
    package let matrix: simd_double3x3
    public static let identity = StripProjection(matrix_identity_double3x3)

    package init(_ matrix: simd_double3x3) {
        self.matrix = matrix
    }

    fileprivate init(from source: [CGPoint], to destination: [CGPoint]) {
        guard source != destination else { self = .identity; return }
        func fromUnitSquare(_ corners: [CGPoint]) -> simd_double3x3 {
            let p = PerspectiveHomography(width: 1, height: 1, quad: corners)
            return simd_double3x3(columns: (.init(p.a, p.d, p.g), .init(p.b, p.e, p.h), .init(p.c, p.f, 1)))
        }
        matrix = fromUnitSquare(destination) * fromUnitSquare(source).inverse
    }

    public func apply(_ point: CGPoint) -> CGPoint {
        let projected = matrix * SIMD3<Double>(point.x, point.y, 1)
        return CGPoint(x: projected.x / projected.z, y: projected.y / projected.z)
    }
}

/// Decoration anchors in the card wrapper's coordinates, before its shared vertical translation.
public struct StripDecorationAnchors {
    public let topRight: CGPoint
    public let rightEdgeCenterY: CGFloat
    private let bottomCorner: CGPoint
    private let inward: CGVector?

    public init(slot: StripSlotGeometry, content: CGRect, projection: StripProjection = .identity, scale: CGFloat = 1) {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let point = projection.apply(slot.homography.apply(CGPoint(x: x, y: y)))
            return CGPoint(x: point.x / scale, y: point.y / scale)
        }
        let onLeft = slot.screenQuad.onLeft
        let nearX = onLeft ? content.minX : content.maxX
        topRight = point(content.maxX, content.maxY)
        bottomCorner = point(nearX, content.minY)
        let far = point(onLeft ? content.maxX : content.minX, content.minY)
        rightEdgeCenterY = (topRight.y + (onLeft ? far.y : bottomCorner.y)) / 2
        let dx = far.x - bottomCorner.x, dy = far.y - bottomCorner.y
        let length = hypot(dx, dy)
        inward = (onLeft ? dx > 0 : dx < 0) ? CGVector(dx: dx / length, dy: dy / length) : nil
    }

    public func iconCenter(distance: CGFloat, lift: CGFloat) -> CGPoint? {
        iconCenter(distance: distance, distanceForY: distance, lift: lift)
    }

    public func iconCenter(distance: CGFloat, distanceForY: CGFloat, lift: CGFloat) -> CGPoint? {
        guard let inward else { return nil }
        return CGPoint(x: bottomCorner.x + distance * inward.dx, y: bottomCorner.y + distanceForY * inward.dy + lift)
    }

    /// Follow the bottom edge while keeping an almost edge-on row legible and inside its own slot.
    public func iconRowStep(spacing: CGFloat, minHorizontal: CGFloat, maxVertical: CGFloat) -> CGVector {
        guard let inward else { return .zero }
        let distance = max(spacing, minHorizontal / abs(inward.dx))
        return CGVector(dx: inward.dx * distance,
                        dy: min(max(inward.dy * distance, -maxVertical), maxVertical))
    }

    /// Slide the title down its right edge only as far as a neighboring decoration requires.
    public static func badgeCenter(preferred: CGPoint, size: CGSize, minimumY: CGFloat,
                                   avoiding neighbors: [CGRect], clearance: CGFloat = 2, lowerIcons: [CGRect] = []) -> CGPoint {
        let halfWidth = size.width / 2 + clearance
        let halfHeight = size.height / 2 + clearance
        let floor = min(preferred.y, minimumY)
        let row = neighbors.filter {
            $0.maxX > preferred.x - halfWidth && $0.minX < preferred.x + halfWidth
                && $0.minY < preferred.y + halfHeight && $0.maxY > floor - halfHeight
        }
        var y = preferred.y
        for rect in row.sorted(by: { $0.maxY > $1.maxY }) {
            if y + halfHeight > rect.minY && y - halfHeight < rect.maxY {
                y = max(floor, rect.minY - halfHeight)
            }
        }
        // In a compressed card, give up the upper gap if the title touches the icon row below.
        if clearance < 2, y < preferred.y, lowerIcons.contains(where: {
            $0.maxX >= preferred.x - size.width / 2 && $0.minX <= preferred.x + size.width / 2
                && $0.maxY >= y - size.height / 2 && $0.minY <= y + size.height / 2
        }) {
            return badgeCenter(preferred: preferred, size: size, minimumY: minimumY, avoiding: neighbors, clearance: 0)
        }
        return CGPoint(x: preferred.x, y: y)
    }
}

private extension SlotQuad {
    func corners(relativeTo origin: CGPoint) -> [CGPoint] {
        [CGPoint(x: leftX - origin.x, y: leftBottomY - origin.y), CGPoint(x: rightX - origin.x, y: rightBottomY - origin.y),
         CGPoint(x: rightX - origin.x, y: rightTopY - origin.y), CGPoint(x: leftX - origin.x, y: leftTopY - origin.y)]
    }
}

/// Movement from the displayed card to its new slot in AppKit coordinates (Y up).
public struct StripSlotShift {
    private let distance: CGFloat
    private let displayed: [CGPoint]
    private let resting: [CGPoint]
    private var continuation: (start: TimeInterval, end: TimeInterval, response: SpringPlan)?

    /// The wrapper already carries the vertical translation. Start the new
    /// projection at the four visible corners in that wrapper's coordinates.
    package init(retargeting old: StripSlotGeometry, displayedProjection: StripProjection,
                 to slot: StripSlotGeometry, at elapsed: TimeInterval, plan: StripShiftPlan) {
        distance = 0
        displayed = old.panelQuad.map { displayedProjection.apply($0) }
        resting = slot.panelQuad
        continuation = (elapsed, plan.duration, SpringPlan(plan.physics, role: .cardShift))
    }

    package func projection(at elapsed: TimeInterval, remaining: CGFloat) -> StripProjection {
        guard let continuation else { return card(remaining: remaining).projection }
        let (start, end, response) = continuation
        if elapsed >= end { return .identity }
        if elapsed <= start { return card(remaining: 1).projection }
        // Normalize only the replacement projection to the remaining flight.
        // Never divide by the old spring's displacement near a zero crossing.
        let span = end - start
        let travel = response.sample(at: span).position
        let progress = travel > 1e-8 ? response.sample(at: elapsed - start).position / travel : (elapsed - start) / span
        return card(remaining: 1 - progress).projection
    }

    public init?(slot: StripSlotGeometry, fromCenterY: CGFloat?, previousSlot: StripSlotGeometry? = nil,
                 previousProjection: StripProjection = .identity, pinnedSlot: SlotQuad? = nil) {
        guard let fromCenterY, slot.panelQuad.count == 4 else { return nil }
        let offset = fromCenterY - slot.centerY
        distance = offset
        resting = slot.panelQuad
        if let old = previousSlot, pinnedSlot == nil {
            // The wrapper supplies the old and new vertical offsets independently.
            displayed = old.panelQuad.map { point in
                let projected = previousProjection.apply(point)
                return CGPoint(x: projected.x, y: projected.y + slot.centerY - old.centerY)
            }
        } else if let pinnedSlot {
            displayed = Self.pinnedCorners(pinnedSlot, in: slot)
        } else {
            guard abs(offset) > 0.01 else { return nil }
            let onLeft = slot.screenQuad.onLeft
            let nearX = slot.panelQuad[onLeft ? 0 : 1].x
            let farX = slot.panelQuad[onLeft ? 1 : 0].x
            let spanX = farX - nearX
            guard abs(spanX) > 0.001 else { return nil }
            let skew = -offset * slot.centerConvergence / spanX
            displayed = slot.panelQuad.map { CGPoint(x: $0.x, y: $0.y + ($0.x - nearX) * skew) }
        }
        guard displayed.count == 4, abs(offset) > 0.01 || displayed != resting else { return nil }
    }

    // Center the pin independently of contact corrections applied to the wrapper.
    static func pinnedCorners(_ pin: SlotQuad, in slot: StripSlotGeometry) -> [CGPoint] {
        let origin = panelOrigin(of: slot)
        let offset = StripMotionOrigin(pinnedSlot: pin, panelY: origin.y).centerY - slot.centerY
        return pin.corners(relativeTo: origin).map { CGPoint(x: $0.x, y: $0.y - offset) }
    }

    private static func panelOrigin(of slot: StripSlotGeometry) -> CGPoint {
        CGPoint(x: slot.screenQuad.leftX - slot.panelQuad[0].x, y: slot.screenQuad.leftBottomY - slot.panelQuad[0].y)
    }

    public func card(remaining: CGFloat) -> (offsetY: CGFloat, projection: StripProjection) {
        let corners = zip(resting, displayed).map { end, start in
            CGPoint(x: end.x + (start.x - end.x) * remaining, y: end.y + (start.y - end.y) * remaining)
        }
        return (distance * remaining, StripProjection(from: resting, to: corners))
    }

    /// Undo the wrapper's displayed translation (including hover), then its child's displayed projection.
    public static func restingPoint(_ point: CGPoint, wrapperOffset: CGPoint, projection: StripProjection) -> CGPoint {
        StripProjection(projection.matrix.inverse).apply(CGPoint(x: point.x - wrapperOffset.x, y: point.y - wrapperOffset.y))
    }
}

/// Panel frame and slot rules for the selected edge of the display.
struct StripPanelGeometry {
    let panelFrameAppKit: CGRect
    let areaAX: CGRect
    let dropZone: StripDropZone
    let capacity: Int

    var onLeft: Bool { dropZone.onLeft }

    init(
        display: DisplayInfo,
        coordinates: ScreenCoordinateSpace,
        onLeft: Bool,
        width: CGFloat,
        metrics: StripMetrics
    ) {
        let visibleAX = display.visibleFrameAX
        dropZone = StripDropZone(visibleAX: visibleAX, stripWidth: width, onLeft: onLeft)
        panelFrameAppKit = coordinates.toAppKit(dropZone.panelFrameAX)
        capacity = StageStripMath.maxVisibleSlots(height: visibleAX.height, slotPitch: metrics.slotPitch)
        areaAX = CGRect(
            x: visibleAX.minX + (onLeft ? width : 0),
            y: visibleAX.minY,
            width: visibleAX.width - width,
            height: visibleAX.height
        )
    }
}

/// Pure geometry, perspective trapezoids, and strip slot order during workspace switches.
public enum StageStripMath {
    private static let minimumSlotScale: CGFloat = 0.47
    private static let minimumDecorationScale: CGFloat = 0.70

    /// Later cards approach a readable minimum without a sudden step to equal sizes.
    /// AeroStrip: which card is the largest. `.ranked` shrinks cards with their rank, `.reversed`
    /// shrinks them toward rank 0 of a strip with `count` cards, `.uniform` keeps every card full size.
    public enum SlotScaleOrder: Equatable, Sendable { case ranked, reversed(count: Int), uniform }
    nonisolated(unsafe) public static var slotScaleOrder: SlotScaleOrder = .ranked

    public static func slotScale(at index: Int) -> CGFloat {
        switch slotScaleOrder {
        case .ranked: return rankedSlotScale(at: index)
        case let .reversed(count): return rankedSlotScale(at: count - 1 - max(0, index))
        case .uniform: return 1
        }
    }

    private static func rankedSlotScale(at index: Int) -> CGFloat {
        minimumSlotScale + (1 - minimumSlotScale) * pow(0.87, CGFloat(max(0, index)))
    }

    /// Icons and stage labels shrink with their card, retaining at least 70% of their usual size.
    public static func decorationScale(at index: Int) -> CGFloat {
        let compression = (1 - slotScale(at: index)) / (1 - minimumSlotScale)
        return 1 - (1 - minimumDecorationScale) * compression
    }

    /// The gap over the label tapers from two points to one once the card is at 62% size.
    public static func labelClearance(forDecorationScale scale: CGFloat) -> CGFloat {
        let compression = (1 - scale) / (1 - minimumDecorationScale)
        let denseCompression = (1 - 0.62) / (1 - minimumSlotScale)
        return 2 - min(1, max(0, compression / denseCompression))
    }

    /// Space used by the cards, including their share of the inter-card spacing.
    private static func columnHeight(count: Int, slotPitch: CGFloat) -> CGFloat {
        (0..<max(0, count)).reduce(0) { $0 + slotPitch * slotScale(at: $1) }
    }

    public static func maxVisibleSlots(height: CGFloat, slotPitch: CGFloat = 138) -> Int {
        guard height.isFinite, slotPitch.isFinite, slotPitch > 0 else { return 1 }
        // Preserve the existing clearance for the virtual landing slot and the new-stage targets.
        let budget = height - max(0, 200 - slotPitch)
        var used: CGFloat = 0
        var count = 0
        while used <= budget {
            // The capacity is the same whichever end the cards shrink toward.
            used += slotPitch * (slotScaleOrder == .uniform ? 1 : rankedSlotScale(at: count))
            if used > budget { break }
            count += 1
        }
        return max(1, count)
    }

    /// Center of a ranked slot in the vertically centered strip (AppKit, Y up).
    /// The slots just outside the column serve as flight and new-stage destinations.
    public static func slotCenterY(index: Int, count: Int, panelHeight: CGFloat, slotPitch: CGFloat = 138,
                                   alignment: StripAlignment = .center, margin: CGFloat = 0) -> CGFloat {
        if alignment == .top {
            return panelHeight - slotCenterY(index: index, count: count, panelHeight: panelHeight, slotPitch: slotPitch,
                                             alignment: .bottom, margin: margin)
        }
        guard count > 0 else { return panelHeight / 2 }
        let column = columnHeight(count: count, slotPitch: slotPitch)
        let top = alignment == .bottom ? margin + column : (panelHeight + column) / 2
        if index < 0 { return top + slotPitch / 2 }
        return top - columnHeight(count: index, slotPitch: slotPitch) - slotPitch * slotScale(at: index) / 2
    }

    /// Full window bounds for previews and highlights, even if a window overlaps the strip.
    static func thumbnailBounds(for group: CGRect, in area: CGRect) -> CGRect {
        if area.isNull { return group }
        return (group.isNull || group.width < 1 || group.height < 1) ? area : group
    }

    static func slotGeometry(
        index: Int, count: Int, groupSize: CGSize, panelSize: CGSize, panelOriginAppKit: CGPoint,
        onLeft: Bool, metrics: StripMetrics
    ) -> StripSlotGeometry {
        let centerY = slotCenterY(index: index, count: count, panelHeight: panelSize.height, slotPitch: metrics.slotPitch,
                                  alignment: metrics.alignment, margin: metrics.alignmentMargin)
        return slotGeometry(centerY: centerY, groupSize: groupSize, panelSize: panelSize,
                            panelOriginAppKit: panelOriginAppKit, onLeft: onLeft, metrics: metrics, index: index)
    }

    /// Shared perspective trapezoid for strip rendering, flights in either direction, and highlighting.
    public static func slotGeometry(
        centerY: CGFloat,
        groupSize: CGSize,
        panelSize: CGSize,
        panelOriginAppKit: CGPoint,
        onLeft: Bool,
        metrics: StripMetrics = StripMetrics(),
        index: Int = 0
    ) -> StripSlotGeometry {
        let available = panelSize.width - 2 * metrics.edgeInset - metrics.overhang
        let tw = available / metrics.planeFitFactor
        let maxHeight = min(tw * 0.95, metrics.maxPreviewHeight)
        let w = max(groupSize.width, 1)
        let h = max(groupSize.height, 1)
        let s = min(tw / w, maxHeight / h)
        return makeSlotGeometry(
            centerY: centerY,
            itemSize: CGSize(width: w * s, height: h * s),
            panelSize: panelSize,
            panelOriginAppKit: panelOriginAppKit,
            onLeft: onLeft,
            metrics: metrics, index: index
        )
    }

    private static func makeSlotGeometry(
        centerY: CGFloat,
        itemSize baseSize: CGSize,
        panelSize: CGSize,
        panelOriginAppKit: CGPoint,
        onLeft: Bool,
        metrics: StripMetrics,
        index: Int
    ) -> StripSlotGeometry {
        let scale = slotScale(at: index)
        let itemSize = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        let available = panelSize.width - 2 * metrics.edgeInset - metrics.overhang
        let midY = panelSize.height / 2
        let outerInset = metrics.edgeInset + metrics.overhang
        let baseOuterX = onLeft ? outerInset : panelSize.width - outerInset
        let projectedWidth = itemSize.width * metrics.foreshortening
        let outerX = onLeft ? baseOuterX - metrics.outwardExtension : baseOuterX + metrics.outwardExtension
        let width = projectedWidth + metrics.projectedExtension * scale
        let innerX = onLeft ? outerX + width : outerX - width
        let convergence = baseSize.width * metrics.planeFitFactor / available * (1 - 1 / metrics.trapezoid)
        // A narrower card spans less of the perspective plane on its way toward the horizon.
        let centerConvergence = convergence * scale
        let farCenterY = centerY + (midY - centerY) * centerConvergence
        func toward(_ y: CGFloat) -> CGFloat {
            farCenterY + (y - centerY) * (1 - convergence)
        }
        let top = centerY + itemSize.height / 2
        let bottom = centerY - itemSize.height / 2

        let panelQuad: [CGPoint] = onLeft
            ? [CGPoint(x: outerX, y: bottom), CGPoint(x: innerX, y: toward(bottom)), CGPoint(x: innerX, y: toward(top)), CGPoint(x: outerX, y: top)]
            : [CGPoint(x: innerX, y: toward(bottom)), CGPoint(x: outerX, y: bottom), CGPoint(x: outerX, y: top), CGPoint(x: innerX, y: toward(top))]

        let screenQuad: SlotQuad
        if onLeft {
            screenQuad = SlotQuad(
                leftX: panelOriginAppKit.x + outerX,
                rightX: panelOriginAppKit.x + innerX,
                leftBottomY: panelOriginAppKit.y + bottom,
                leftTopY: panelOriginAppKit.y + top,
                rightBottomY: panelOriginAppKit.y + toward(bottom),
                rightTopY: panelOriginAppKit.y + toward(top),
                onLeft: true
            )
        } else {
            screenQuad = SlotQuad(
                leftX: panelOriginAppKit.x + innerX,
                rightX: panelOriginAppKit.x + outerX,
                leftBottomY: panelOriginAppKit.y + toward(bottom),
                leftTopY: panelOriginAppKit.y + toward(top),
                rightBottomY: panelOriginAppKit.y + bottom,
                rightTopY: panelOriginAppKit.y + top,
                onLeft: false
            )
        }
        let homography = PerspectiveHomography(width: itemSize.width, height: itemSize.height, quad: panelQuad)
        return StripSlotGeometry(
            index: index,
            itemSize: itemSize,
            panelQuad: panelQuad,
            screenQuad: screenQuad,
            homography: homography,
            centerY: centerY, centerConvergence: centerConvergence
        )
    }
}

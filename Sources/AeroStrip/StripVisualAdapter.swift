import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import StripCore
import simd

/// AppKit and QuartzCore rendering adapter for the thumbnail strip.
final class MacOSWorkspaceVisualAdapter {
    static let stripShadowOpacity: Float = 0.36
    let env: StripEnvironment
    let store: WindowSnapshotStore
    let settings: WorkspaceSettingsProvider
    let iconSize: CGFloat = 34
    let iconStep: CGFloat = 21
    let cornerRadius: CGFloat = 4
    let slotDecorationFadeDuration: TimeInterval = 0.175

    /// The core handles strip interaction. The adapter forwards raw mouse events over the panel.
    weak var interaction: StripInteraction?
    var onDockBadgesChanged: (() -> Void)?
    let dockBadges = DockBadges()

    var panel: NSPanel?
    /// Nearly transparent backing over `StripLayout.clickCaptureRect`: WindowServer delivers clicks on its
    /// pixels to the panel, which keeps them off the wallpaper in the gaps and under cards still flying in.
    let clickCatcher = MacOSWorkspaceVisualAdapter.makeClickCatcher()
    /// The band before the strip shrank, held while the cards still move out of it. Its model opacity is 0, so
    /// it catches clicks only while its hold animation runs.
    let trailingClickCatcher: CALayer = {
        let layer = MacOSWorkspaceVisualAdapter.makeClickCatcher()
        layer.opacity = 0
        return layer
    }()

    private static func makeClickCatcher() -> CALayer {
        let layer = CALayer()
        layer.backgroundColor = NSColor(white: 0, alpha: 2.0 / 255).cgColor
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "opacity": NSNull()]
        return layer
    }

    /// Whether the strip panel keeps a click at the panel point: inside the card band, or inside the band held
    /// while the cards move out of it after the strip shrank.
    func stripCatchesClick(atPanelPoint point: CGPoint) -> Bool {
        if interaction?.hitTest(localPoint: point) == true { return true }
        guard trailingClickCatcher.animation(forKey: Self.clickBandHoldKey) != nil else { return false }
        return (trailingClickCatcher.presentation()?.opacity ?? 0) > 0 && trailingClickCatcher.frame.contains(point)
    }

    static let clickBandHoldKey = "clickBandHold"

    /// Keep catching clicks in the previous band until the strip's animations end at `end` (media time).
    func holdClickBand(_ previous: CGRect, until end: CFTimeInterval?) {
        let held = trailingClickCatcher.animation(forKey: Self.clickBandHoldKey) != nil ? trailingClickCatcher.frame : .null
        trailingClickCatcher.removeAnimation(forKey: Self.clickBandHoldKey)
        let band = previous.isEmpty ? held : previous.union(held)
        let now = CACurrentMediaTime()
        guard let end, end > now, !band.isNull, !band.isEmpty, !clickCatcher.frame.contains(band) else { return }
        trailingClickCatcher.frame = band
        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 1
        hold.toValue = 1
        hold.duration = end - now
        trailingClickCatcher.add(hold, forKey: Self.clickBandHoldKey)
    }
    let snapshotThumbnailScales = NSMapTable<CALayer, NSNumber>.weakToStrongObjects()

    struct LandingSway {
        let motion: StripLandingMotion
        let start: CFTimeInterval
        let slot: SlotQuad
        let animationKey = landingSwayPrefix + UUID().uuidString
    }

    static let previewTitleBarMagnification: CGFloat = 2
    var dropInLanding: LandingSway?

    static let restingStripLevel = NSWindow.Level(rawValue: MotionOverlayLevel.strip)
    static let thumbnailPlaceholder = NSColor(white: 0.18, alpha: 0.95).cgColor
    static let decorationEdgeInset: CGFloat = 4
    static let landingSwayPrefix = "landingSway."

    /// Store the full-resolution snapshot in its layer and scale it at render time. The strip scales it down
    /// by about ten times, then applies slot perspective. Linear filtering alone makes fine details shimmer
    /// at that scale, so use mipmaps.
    static let snapshotMinificationFilter: CALayerContentsFilter = .trilinear
    /// Bias the mip level for strip thumbnails to soften small text and reduce shimmer while keeping titles
    /// readable. Use the bias only in the strip because it would blur a full-size snapshot during flight.
    static let stripThumbnailMipBias: Float = 0.4

    var layout: StripLayout = .empty
    // Previews and titles paint below every app icon. Both wrappers for a stage share
    // the same hinge, timing and visibility while occupying separate paint levels.
    struct StripSlotLayers {
        let preview: CALayer
        let foreground: CALayer
        let title = CALayer()
        let icons = CALayer()
        var shift: StripSlotShift?
        var initialScale: CGFloat?
        var iconSpacing: StripIconSpacing?

        init(reusing previous: StripSlotLayers?) {
            // Compose the sway with the card's perspective before sampling its thumbnail.
            // A plain layer flattens its children and resamples that image during the sway.
            preview = previous?.preview ?? CATransformLayer()
            foreground = previous?.foreground ?? CATransformLayer()
        }

        var wrappers: [CALayer] { [preview, foreground] }
        var decorations: [CALayer] { [title, icons] }
        var opacity: Float {
            get { preview.opacity }
            nonmutating set { preview.opacity = newValue; foreground.opacity = newValue }
        }

        func mirrorAnimation(forKey key: String) {
            if let animation = preview.animation(forKey: key) { foreground.add(animation, forKey: key) }
        }
    }

    struct StripStyle: Equatable {
        let scale: CGFloat
        let shadows: Bool
        let animated: Bool
    }
    var renderedStyle: StripStyle?
    var thumbnails: [WindowID: (content: CALayer, scale: CGFloat)] = [:]
    var slotLayers: [String: StripSlotLayers] = [:]
    var slotDecorationFadeStarts: [String: CFTimeInterval] = [:]
    var shiftProjectionLayers: [String: CALayer] = [:]
    var slotCenterYs: [String: CGFloat] = [:]
    var activeShift: StripShiftPlayback?
    var letters: [String: (layer: CALayer, motion: StripLetterMotion)] = [:]
    var letterStart: CFTimeInterval = 0
    struct PreviewApplicationIcon {
        let scale: CGFloat
        let bitmap: CGImage
        let visibleUnitRect: CGRect
        let applicationURL: URL?
    }

    var previewApplicationIcons: [ProcessID: PreviewApplicationIcon] = [:]

    init(env: StripEnvironment, store: WindowSnapshotStore, settings: WorkspaceSettingsProvider) {
        self.env = env
        self.store = store
        self.settings = settings
    }

    func showStrip() {
        guard panel == nil else { return }
        // AppKit's default mouse handling lets WindowServer pass clicks on fully transparent pixels through to
        // the desktop, so the column above and below the cards keeps its desktop icons and widgets. The render
        // pass paints the card band with `clickCatcher` so clicks there stay here and never reveal the desktop.
        let p = OverlayPanel.make(level: Self.restingStripLevel, ignoresMouseEvents: nil)
        let view = StripClickView()
        view.wantsLayer = true
        view.canHit = { [weak self] pt in self?.stripCatchesClick(atPanelPoint: pt) ?? false }
        view.onMouseDown = { [weak self] pt in
            guard let self else { return }
            // A card still hidden for its departure copy, or moving, is not under the cursor yet. The panel point
            // is already in resting-layout coordinates, so the click goes to the card that lands there.
            let local = self.stripPointUnderCursor(pt) ?? pt
            self.interaction?.mouseDown(localPoint: local, pointAX: self.env.mouseLocation())
        }
        view.onMouseDragged = { [weak self] in
            guard let self else { return }
            self.interaction?.mouseDragged(pointAX: self.env.mouseLocation())
        }
        view.onMouseUp = { [weak self] in self?.interaction?.mouseUp() }
        p.contentView = view
        panel = p
        p.orderFrontRegardless()
        dockBadges.start { [weak self] in
            self?.renderedStyle = nil
            self?.onDockBadgesChanged?()
        }
    }

    // Core Animation may receive another render or mouse event before presenting its first frame.
    func displayedProjection(of layer: CALayer?) -> StripProjection {
        guard let layer else { return .identity }
        if let shown = layer.presentation() { return StripProjection(shown.transform) }
        let animation = layer.animation(forKey: "transform") as? CAKeyframeAnimation
        let first = animation?.values?.first as? NSValue
        return StripProjection(first?.caTransform3DValue ?? layer.transform)
    }

    private func displayedOffsetY(of wrapper: CALayer) -> CGFloat {
        let animation = wrapper.animation(forKey: "position.y") as? CAKeyframeAnimation
        let first = (animation?.values?.first as? NSNumber)?.doubleValue
        return (wrapper.presentation()?.position.y ?? first ?? wrapper.position.y) - wrapper.position.y
    }

    private func stripPointUnderCursor(_ point: CGPoint) -> CGPoint? {
        var nearby: CGPoint?
        for slot in layout.slots.reversed() {
            guard let wrapper = slotLayers[slot.key]?.preview else { continue }
            let presented = wrapper.presentation()
            let shown = presented ?? wrapper
            guard shown.opacity > 0 else { continue }
            let offset = presented == nil ? displayedOffsetY(of: wrapper) : 0
            let local = StripSlotShift.restingPoint(shown.convert(point, from: shown.superlayer),
                                                   wrapperOffset: CGPoint(x: 0, y: offset),
                                                   projection: displayedProjection(of: shiftProjectionLayers[slot.key]))
            if slot.contains(local, slop: .zero) { return local }
            if nearby == nil, slot.contains(local) { nearby = local }
        }
        return nearby
    }

    func hideStrip() {
        dockBadges.stop()
        panel?.orderOut(nil)
        panel = nil
        renderedStyle = nil
        thumbnails.removeAll()
        slotLayers.removeAll()
        slotDecorationFadeStarts.removeAll()
        shiftProjectionLayers.removeAll()
        slotCenterYs.removeAll()
        activeShift = nil
        letters.removeAll()
        dropInLanding = nil
        layout = .empty
    }

    func stripMotionOrigins() -> [String: StripMotionOrigin]? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        let now = CACurrentMediaTime()
        var origins = slotCenterYs.mapValues { StripMotionOrigin(centerY: $0) }
        for (index, slot) in layout.slots.enumerated() {
            guard let wrapper = slotLayers[slot.key]?.preview else { continue }
            origins[slot.key] = StripMotionOrigin(
                centerY: slot.centerY + displayedOffsetY(of: wrapper),
                projection: displayedProjection(of: shiftProjectionLayers[slot.key]),
                velocity: activeShift.map { $0.plan.velocity(at: now - $0.start, index: index) } ?? 0)
        }
        return origins
    }

    /// Only the leaf changes. Keep the projection, clip, stacking, sway and fade clocks intact.
    func refreshThumbnails() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for slot in layout.slots {
            for window in slot.windows {
                guard let (layer, scale) = thumbnails[window.id] else { continue }
                let image = store.thumbnailImage(for: window.id, matching: window.frameAX.size)
                guard (layer.contents as AnyObject?) !== image else { continue }
                layer.contents = image
                if image != nil {
                    layer.sublayers = nil
                    layer.backgroundColor = nil
                    layer.cornerRadius = cornerRadius
                    snapshotThumbnailScales.setObject(NSNumber(value: Double(scale)), forKey: layer)
                } else {
                    snapshotThumbnailScales.removeObject(forKey: layer)
                    showThumbnailSilhouette(on: layer, scale: scale)
                }
            }
        }
        CATransaction.commit()
    }

    var remainingStripShift: TimeInterval? {
        activeShift.map { max(0, $0.start + $0.plan.duration - CACurrentMediaTime()) }
    }
}

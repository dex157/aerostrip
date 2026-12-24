import AppKit
import StripCore

/// Corner radius of a window drawn as an outline.
let outlineCornerRadius: CGFloat = 8

/// A window's shadow with its `content` inside, clipped to the card.
func makeWindowLayer(_ window: StripWindowLayout, content: CALayer, clippedTo card: CGRect, cornerRadius: CGFloat) -> CALayer {
    let rect = window.itemRect
    let visible = rect.intersection(card)
    let shadow = CALayer()
    shadow.frame = rect
    guard !visible.isEmpty else { return shadow }
    let localVisible = visible.offsetBy(dx: -rect.minX, dy: -rect.minY)
    shadow.shadowOpacity = CardStyle.shadowOpacity
    shadow.shadowRadius = 6
    shadow.shadowOffset = CGSize(width: -5, height: -2)
    shadow.shadowPath = CGPath(roundedRect: localVisible, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    guard visible != rect else {
        shadow.addSublayer(content)
        return shadow
    }
    let clip = CALayer()
    clip.frame = localVisible
    clip.masksToBounds = true
    content.frame = content.frame.offsetBy(dx: -localVisible.minX, dy: -localVisible.minY)
    clip.addSublayer(content)
    shadow.addSublayer(clip)
    return shadow
}

private func makeContentLayer(_ window: StripWindowLayout, contentsScale: CGFloat) -> CALayer {
    let layer = CALayer()
    layer.frame = CGRect(origin: .zero, size: window.itemRect.size)
    layer.masksToBounds = true
    layer.contentsScale = contentsScale
    return layer
}

/// A window without a snapshot. `fill` is nil until the icon of its app has been loaded.
func makeWindowOutline(_ window: StripWindowLayout, fill: WindowFill?, contentsScale: CGFloat) -> CALayer {
    let layer = makeContentLayer(window, contentsScale: contentsScale)
    layer.cornerCurve = .continuous
    layer.cornerRadius = outlineCornerRadius
    layer.borderWidth = 1
    layer.borderColor = NSColor(white: 1, alpha: 0.38).cgColor
    layer.backgroundColor = fill?.color ?? NSColor(white: 0.14, alpha: 0.82).cgColor
    if let backdrop = fill?.backdrop {
        layer.contents = backdrop.image
        layer.contentsRect = backdrop.part
    }
    return layer
}

/// A window's snapshot, or its silhouette until there is one.
struct ThumbnailLayer {
    static let cornerRadius: CGFloat = 4
    static let placeholder = NSColor(white: 0.18, alpha: 0.95).cgColor

    let layer: CALayer
    /// Size of the drawn window relative to the real one.
    private let windowScale: CGFloat

    init(_ window: StripWindowLayout, contentsScale: CGFloat) {
        windowScale = window.itemRect.width / max(1, window.frameAX.width)
        layer = makeContentLayer(window, contentsScale: contentsScale)
        layer.contentsGravity = .resize
        layer.contentsRect = Self.shownPart(of: window.windowSize, in: window.frameAX.size)
        // Store the full-resolution snapshot in its layer and scale it at render time. The strip scales it down
        // by about ten times, then applies slot perspective. Linear filtering alone makes fine details shimmer
        // at that scale, so use mipmaps. The bias softens small text while keeping titles readable.
        layer.minificationFilter = .trilinear
        layer.minificationFilterBias = 0.4
        layer.borderWidth = 0.5
        layer.borderColor = NSColor(white: 1, alpha: 0.15).cgColor
    }

    /// The part of a snapshot to show, in the unit square, Y up. A window that will be resized to `frame` shows its top left
    /// corner, because the whole snapshot would be distorted.
    static func shownPart(of window: CGSize, in frame: CGSize) -> CGRect {
        guard window.width > 0, window.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let width = frame.width / window.width, height = frame.height / window.height, enlarged = max(1, width, height)
        return CGRect(x: 0, y: 1 - height / enlarged, width: width / enlarged, height: height / enlarged)
    }

    func show(_ image: CGImage?) {
        layer.contents = image
        layer.sublayers = nil
        layer.backgroundColor = image == nil ? Self.placeholder : nil
        layer.cornerRadius = image == nil ? min(Self.cornerRadius, 12 * windowScale) : Self.cornerRadius
        if image == nil { addTitleBar() }
    }

    private func addTitleBar() {
        // Twice the real size, so that the buttons stay visible.
        let unit = min(2 * windowScale, layer.bounds.width / 68, layer.bounds.height / 56)
        guard unit > 0 else { return }
        let height = 28 * unit
        let bar = CALayer()
        // Scale the whole title bar around the upper-left corner. The window clips the extra width.
        bar.anchorPoint = CGPoint(x: 0, y: 1)
        bar.position = CGPoint(x: 0, y: layer.bounds.height)
        bar.bounds = CGRect(x: 0, y: 0, width: layer.bounds.width, height: height)
        bar.backgroundColor = NSColor(white: 1, alpha: 0.14).cgColor
        layer.addSublayer(bar)

        let divider = CALayer()
        divider.frame = CGRect(x: 0, y: 0, width: bar.bounds.width, height: unit)
        divider.backgroundColor = NSColor(white: 0, alpha: 0.22).cgColor
        bar.addSublayer(divider)

        for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            let button = CALayer()
            button.bounds = CGRect(x: 0, y: 0, width: 12 * unit, height: 12 * unit)
            button.position = CGPoint(x: CGFloat(14 + 20 * index) * unit, y: height / 2)
            button.cornerRadius = button.bounds.width / 2
            button.backgroundColor = color.cgColor
            bar.addSublayer(button)
        }
    }
}

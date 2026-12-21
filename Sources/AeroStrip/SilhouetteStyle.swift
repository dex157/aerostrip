import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import StripCore
import simd

extension MacOSWorkspaceVisualAdapter {
    static let silhouetteFill = NSColor(white: 0.09, alpha: 0.28).cgColor

    static func addSilhouetteTitleBar(to content: CALayer, scale: CGFloat = 1,
                                       onBar: ((CALayer, CGFloat) -> Void)? = nil) {
        let limit = min(content.bounds.width / 68, content.bounds.height / 56)
        let unit = min(scale, limit)
        guard unit > 0 else { return }
        let height = 28 * unit
        let bar = CALayer()
        // Scale the whole title bar around the upper-left corner. The window clips the extra width.
        bar.anchorPoint = CGPoint(x: 0, y: 1)
        bar.position = CGPoint(x: 0, y: content.bounds.height)
        bar.bounds = CGRect(x: 0, y: 0, width: content.bounds.width, height: height)
        onBar?(bar, limit / unit)
        bar.autoresizingMask = [.layerWidthSizable, .layerMinYMargin]
        bar.backgroundColor = NSColor(white: 1, alpha: 0.14).cgColor
        content.addSublayer(bar)

        let divider = CALayer()
        divider.frame = CGRect(x: 0, y: 0, width: bar.bounds.width, height: unit)
        divider.autoresizingMask = [.layerWidthSizable]
        divider.backgroundColor = NSColor(white: 0, alpha: 0.22).cgColor
        bar.addSublayer(divider)

        let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen]
        for (index, color) in colors.enumerated() {
            let button = CALayer()
            button.bounds = CGRect(x: 0, y: 0, width: 12 * unit, height: 12 * unit)
            button.position = CGPoint(x: CGFloat(14 + 20 * index) * unit, y: height / 2)
            button.cornerRadius = button.bounds.width / 2
            button.backgroundColor = color.cgColor
            bar.addSublayer(button)
        }
    }

    func previewApplicationIcon(for pid: ProcessID, scale: CGFloat) -> PreviewApplicationIcon? {
        let cached = previewApplicationIcons[pid]
        if let cached, cached.scale == scale { return cached }

        let app = NSRunningApplication(processIdentifier: pid)
        let icon = app?.icon ?? app?.bundleURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
        let pixels = max(1, Int(ceil(iconSize * scale)))
        guard let icon, let context = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return cached }

        // The icon remains available while AppKit restores resources after sleep.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        icon.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        guard let bitmap = context.makeImage() else { return cached }
        let preview = PreviewApplicationIcon(scale: scale, bitmap: bitmap, visibleUnitRect: Self.visibleUnitRect(in: context),
                                             applicationURL: app?.bundleURL)
        previewApplicationIcons[pid] = preview
        return preview
    }

    static func visibleUnitRect(in context: CGContext) -> CGRect {
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let width = context.width, height = context.height
        var left = width, right = -1, top = height, bottom = -1
        for row in 0..<height {
            let pixels = bytes.advanced(by: row * context.bytesPerRow)
            for x in 0..<width where pixels[4 * x + 3] >= 128 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, row)
                bottom = row
            }
        }
        guard right >= left else { return .zero }
        // Bitmap scan lines start at the top. Decorations use AppKit's upward Y axis.
        let ink = CGRect(x: left, y: height - 1 - bottom, width: right + 1 - left, height: bottom + 1 - top)
        return ink.applying(CGAffineTransform(scaleX: 1 / CGFloat(width), y: 1 / CGFloat(height)))
    }

    func showThumbnailSilhouette(on content: CALayer, scale: CGFloat) {
        content.backgroundColor = Self.thumbnailPlaceholder
        // Match the flying window's corner so the upper-left button stays inside the clip at landing.
        content.cornerRadius = min(cornerRadius, 12 * scale)
        Self.addSilhouetteTitleBar(to: content, scale: scale * Self.previewTitleBarMagnification)
    }

    func makeWindowLayer(image: CGImage?, rect: CGRect, scale: CGFloat,
                                 clippedTo thumbnailBounds: CGRect? = nil, thumbnailID: WindowID? = nil, windowScale: CGFloat = 1,
                                 onBar: ((CALayer, CGFloat) -> Void)? = nil) -> CALayer {
        let isThumbnail = thumbnailBounds != nil
        let radius: CGFloat = isThumbnail ? cornerRadius : 12
        let visibleRect = thumbnailBounds.map { rect.intersection($0) } ?? rect
        let shadow = CALayer()
        shadow.frame = rect
        guard !visibleRect.isEmpty else { return shadow }
        let localVisibleRect = visibleRect.offsetBy(dx: -rect.minX, dy: -rect.minY)
        shadow.shadowOpacity = settings.stripShadowsEnabled ? Self.stripShadowOpacity : 0
        shadow.shadowRadius = isThumbnail ? 6 : 16
        shadow.shadowOffset = isThumbnail ? CGSize(width: -5, height: -2) : CGSize(width: -16, height: -6)
        shadow.shadowPath = CGPath(roundedRect: localVisibleRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let content = CALayer()
        content.frame = shadow.bounds
        content.cornerRadius = radius
        content.masksToBounds = true
        content.contents = image
        content.contentsGravity = .resize
        content.contentsScale = scale
        // Use unbiased mipmaps so a full-size snapshot stays sharp, downscales without shimmering, and
        // reaches the strip without an abrupt change in sharpness.
        content.minificationFilter = Self.snapshotMinificationFilter
        if isThumbnail {
            if let thumbnailID { thumbnails[thumbnailID] = (content, windowScale) }
            content.minificationFilterBias = Self.stripThumbnailMipBias
            content.borderWidth = 0.5
            content.borderColor = NSColor(white: 1, alpha: 0.15).cgColor
            if image == nil {
                showThumbnailSilhouette(on: content, scale: windowScale)
            } else {
                snapshotThumbnailScales.setObject(NSNumber(value: Double(windowScale)), forKey: content)
            }
        }
        if !isThumbnail, image == nil {
            content.backgroundColor = Self.silhouetteFill
            content.borderColor = NSColor(white: 1, alpha: 0.30).cgColor
            content.borderWidth = 1
            Self.addSilhouetteTitleBar(to: content, onBar: onBar)
        }
        if visibleRect == rect {
            shadow.addSublayer(content)
        } else {
            let clip = CALayer()
            clip.frame = localVisibleRect
            clip.masksToBounds = true
            content.frame = content.frame.offsetBy(dx: -localVisibleRect.minX, dy: -localVisibleRect.minY)
            clip.addSublayer(content)
            shadow.addSublayer(clip)
        }
        return shadow
    }
}

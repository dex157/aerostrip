import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import StripCore
import simd

extension MacOSWorkspaceVisualAdapter {
    private static func addSilhouetteTitleBar(to content: CALayer, scale: CGFloat) {
        let limit = min(content.bounds.width / 68, content.bounds.height / 56)
        let unit = min(scale, limit)
        guard unit > 0 else { return }
        let height = 28 * unit
        let bar = CALayer()
        // Scale the whole title bar around the upper-left corner. The window clips the extra width.
        bar.anchorPoint = CGPoint(x: 0, y: 1)
        bar.position = CGPoint(x: 0, y: content.bounds.height)
        bar.bounds = CGRect(x: 0, y: 0, width: content.bounds.width, height: height)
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

    func setThumbnail(_ image: CGImage?, on content: CALayer, scale: CGFloat) {
        content.contents = image
        if image != nil {
            content.sublayers = nil
            content.backgroundColor = nil
            content.cornerRadius = cornerRadius
        } else {
            content.backgroundColor = Self.thumbnailPlaceholder
            content.cornerRadius = min(cornerRadius, 12 * scale)
            Self.addSilhouetteTitleBar(to: content, scale: scale * Self.previewTitleBarMagnification)
        }
    }

    func makeWindowLayer(image: CGImage?, rect: CGRect, scale: CGFloat,
                         clippedTo thumbnailBounds: CGRect, thumbnailID: WindowID, windowScale: CGFloat) -> CALayer {
        let visibleRect = rect.intersection(thumbnailBounds)
        let shadow = CALayer()
        shadow.frame = rect
        guard !visibleRect.isEmpty else { return shadow }
        let localVisibleRect = visibleRect.offsetBy(dx: -rect.minX, dy: -rect.minY)
        shadow.shadowOpacity = settings.stripShadowsEnabled ? Self.stripShadowOpacity : 0
        shadow.shadowRadius = 6
        shadow.shadowOffset = CGSize(width: -5, height: -2)
        shadow.shadowPath = CGPath(roundedRect: localVisibleRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        let content = CALayer()
        content.frame = shadow.bounds
        content.masksToBounds = true
        content.contentsGravity = .resize
        content.contentsScale = scale
        content.minificationFilter = Self.snapshotMinificationFilter
        thumbnails[thumbnailID] = (content, windowScale)
        content.minificationFilterBias = Self.stripThumbnailMipBias
        content.borderWidth = 0.5
        content.borderColor = NSColor(white: 1, alpha: 0.15).cgColor
        setThumbnail(image, on: content, scale: windowScale)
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

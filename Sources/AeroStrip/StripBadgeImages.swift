import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import simd

extension MacOSWorkspaceVisualAdapter {
    static func makeBadgeImage(text: String, scale: CGFloat, isDockBadge: Bool = false,
                                       maxWidth: CGFloat = .greatestFiniteMagnitude) -> (image: CGImage, size: CGSize, visibleUnitRect: CGRect)? {
        var text = text
        let font = NSFont.systemFont(ofSize: isDockBadge ? 6.75 : 11, weight: isDockBadge ? .regular : .bold)
        let foreground = NSColor(white: 1, alpha: 0.96)
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: foreground,
        ]
        if isDockBadge, text.count > 4 { text = String(text.prefix(3)) + "…" }
        if isDockBadge {
            while (text as NSString).size(withAttributes: attrs).width > 25, text.count > 1 {
                text = String(text.dropLast(2)) + "…"
            }
        }
        let textSize = (text as NSString).size(withAttributes: attrs)
        let height: CGFloat = isDockBadge ? 14 : 20
        let width = max(height, min(maxWidth, ceil(textSize.width) + (isDockBadge ? 5 : 11)))
        let size = CGSize(width: width, height: height)
        let pxW = max(1, Int(ceil(width * scale)))
        let pxH = max(1, Int(ceil(height * scale)))

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.current = prev }

        let inset: CGFloat = isDockBadge ? 0.1 : 0.5
        let pillRect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        let radius = isDockBadge ? height / 2 : 5.5
        let path = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
        let fill = isDockBadge ? NSColor(srgbRed: 214 / 255, green: 0, blue: 22 / 255, alpha: 1) : NSColor(white: 0.10, alpha: 0.88)
        fill.setFill()
        path.fill()
        if !isDockBadge {
            NSColor(white: 1, alpha: 0.24).setStroke()
            path.lineWidth = 0.8
            path.stroke()
        }

        let tx = (width - textSize.width) / 2
        if isDockBadge, ["•", "●", "·"].contains(text) {
            let diameter = height * 0.1
            foreground.setFill()
            ctx.fillEllipse(in: CGRect(x: (width - diameter) / 2, y: (height - diameter) / 2,
                                       width: diameter, height: diameter))
        } else if isDockBadge {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: tx, y: (height / 2) - (ink.isEmpty ? font.capHeight / 2 : ink.midY))
            CTLineDraw(line, ctx)
        } else {
            let ty = (height - textSize.height) / 2
            if textSize.width > width - 11 {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                attrs[.paragraphStyle] = style
                let rect = CGRect(x: 5.5, y: ty, width: width - 11, height: textSize.height)
                (text as NSString).draw(in: rect, withAttributes: attrs)
            } else {
                (text as NSString).draw(at: CGPoint(x: tx, y: ty), withAttributes: attrs)
            }
        }

        guard let cg = ctx.makeImage() else { return nil }
        return (cg, size, visibleUnitRect(in: ctx))
    }
}

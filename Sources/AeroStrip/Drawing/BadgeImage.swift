import AppKit

/// Text on a small rounded background: a stage letter or a Dock badge.
struct BadgeImage {
    let image: CGImage
    let size: CGSize
    private let visibleUnitRect: CGRect

    /// The painted part when the badge is drawn at `size`.
    func ink(in size: CGSize) -> CGRect { visibleUnitRect.applying(CGAffineTransform(scaleX: size.width, y: size.height)) }

    private static let foreground = NSColor(white: 1, alpha: 0.96)

    /// A stage letter, truncated to `maxWidth`.
    static func label(_ text: String, scale: CGFloat, maxWidth: CGFloat) -> BadgeImage? {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: foreground]
        let string = text as NSString
        let textSize = string.size(withAttributes: attributes)
        let height: CGFloat = 20
        let width = max(height, min(maxWidth, ceil(textSize.width) + 11))
        return draw(size: CGSize(width: width, height: height), scale: scale) { _ in
            let pill = NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: 0.5, dy: 0.5),
                                    xRadius: 5.5, yRadius: 5.5)
            NSColor(white: 0.10, alpha: 0.88).setFill()
            pill.fill()
            NSColor(white: 1, alpha: 0.24).setStroke()
            pill.lineWidth = 0.8
            pill.stroke()
            let y = (height - textSize.height) / 2
            guard textSize.width > width - 11 else {
                string.draw(at: CGPoint(x: (width - textSize.width) / 2, y: y), withAttributes: attributes)
                return
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            attributes[.paragraphStyle] = paragraph
            string.draw(in: CGRect(x: 5.5, y: y, width: width - 11, height: textSize.height), withAttributes: attributes)
        }
    }

    /// An unread counter like the Dock's, shortened to a few characters.
    static func dockBadge(_ label: String, scale: CGFloat) -> BadgeImage? {
        let font = NSFont.systemFont(ofSize: 6.75, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: foreground]
        func textWidth(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: attributes).width }
        var text = label.count > 4 ? String(label.prefix(3)) + "…" : label
        while textWidth(text) > 25, text.count > 1 { text = String(text.dropLast(2)) + "…" }
        let height: CGFloat = 14
        let width = max(height, ceil(textWidth(text)) + 5)
        return draw(size: CGSize(width: width, height: height), scale: scale) { context in
            NSColor(srgbRed: 214 / 255, green: 0, blue: 22 / 255, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: 0.1, dy: 0.1),
                         xRadius: height / 2, yRadius: height / 2).fill()
            if ["•", "●", "·"].contains(text) {
                let diameter = height * 0.1
                foreground.setFill()
                context.fillEllipse(in: CGRect(x: (width - diameter) / 2, y: (height - diameter) / 2, width: diameter, height: diameter))
            } else {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
                let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: (width - textWidth(text)) / 2, y: height / 2 - (ink.isEmpty ? font.capHeight / 2 : ink.midY))
                CTLineDraw(line, context)
            }
        }
    }

    private static func draw(size: CGSize, scale: CGFloat, _ body: (CGContext) -> Void) -> BadgeImage? {
        guard let context = makeBitmap(width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale))) else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        body(context)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { BadgeImage(image: $0, size: size, visibleUnitRect: AeroStrip.visibleUnitRect(in: context)) }
    }
}

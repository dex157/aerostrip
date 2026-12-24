import AppKit
import StripCore

/// Apps that come with macOS. Their icons are real, their windows are drawn below.
enum DemoApp: Int32, CaseIterable {
    case safari = 1
    case notes, terminal, photos, reminders, mail, calendar, music, messages

    var url: URL {
        let path =
            switch self {
            case .safari: "/Applications/Safari.app"
            case .notes: "/System/Applications/Notes.app"
            case .terminal: "/System/Applications/Utilities/Terminal.app"
            case .photos: "/System/Applications/Photos.app"
            case .reminders: "/System/Applications/Reminders.app"
            case .mail: "/System/Applications/Mail.app"
            case .calendar: "/System/Applications/Calendar.app"
            case .music: "/System/Applications/Music.app"
            case .messages: "/System/Applications/Messages.app"
            }
        return URL(fileURLWithPath: path)
    }

    /// What `AppIconCache` makes for a running app.
    func icon(scale: CGFloat, framed: Bool) -> AppIcon {
        let pixels = max(framed ? 128 : 1, Int(ceil(StripIconRow.iconSize * scale)))
        let context = makeBitmap(width: pixels, height: pixels)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSWorkspace.shared.icon(forFile: url.path).draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        let visible = visibleUnitRect(in: context)
        return AppIcon(
            scale: scale, framed: framed, bitmap: context.makeImage()!, visibleUnitRect: visible, applicationURL: url,
            artwork: framed ? WindowIconArtwork.extract(from: context, visible: visible) : nil)
    }
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// A window of `app` with shapes instead of text.
func windowImage(_ app: DemoApp, size: CGSize) -> CGImage {
    let scale: CGFloat = 2
    let context = makeBitmap(width: Int(size.width * scale), height: Int(size.height * scale))!
    // Y down, like the window.
    context.translateBy(x: 0, y: CGFloat(context.height))
    context.scaleBy(x: scale, y: -scale)
    WindowSketch(context: context, size: size).draw(app)
    return context.makeImage()!
}

private struct WindowSketch {
    let context: CGContext
    let size: CGSize

    private static let accents: [UInt32] = [0xFF9F0A, 0x34C759, 0x0A84FF, 0xFF375F, 0xBF5AF2, 0x5AC8FA]

    func draw(_ app: DemoApp) {
        switch app {
        case .safari: safari()
        case .notes: notes()
        case .terminal: terminal()
        case .photos: photos()
        case .reminders: reminders()
        case .mail: mail()
        case .calendar: calendar()
        case .music: music()
        case .messages: messages()
        }
        for (index, button) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            context.setFillColor(color(UInt32(button)))
            context.fillEllipse(in: CGRect(x: 14 + 20 * index, y: 14, width: 12, height: 12))
        }
    }

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: UInt32, radius: CGFloat = 0) {
        guard width > 0, height > 0 else { return }
        let radius = min(radius, width / 2, height / 2)
        context.setFillColor(color(fill))
        context.addPath(
            CGPath(
                roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius,
                transform: nil))
        context.fillPath()
    }

    /// Lines of text, the last one shorter.
    private func text(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, lines: Int, _ fill: UInt32, height: CGFloat = 7, pitch: CGFloat = 18) {
        for line in 0..<lines {
            let part: CGFloat = lines > 1 && line == lines - 1 ? 0.55 : [1, 0.94, 0.98, 0.9][line % 4]
            box(x, y + CGFloat(line) * pitch, width * part, height, fill, radius: height / 2)
        }
    }

    private func base(_ fill: UInt32, sidebar: UInt32? = nil, width: CGFloat = 0) {
        box(0, 0, size.width, size.height, fill)
        if let sidebar { box(0, 0, width, size.height, sidebar) }
    }

    private func safari() {
        base(0xFFFFFF)
        box(0, 0, size.width, 44, 0xECECEF)
        box(size.width * 0.25, 10, size.width * 0.5, 24, 0xFFFFFF, radius: 8)
        text(size.width * 0.38, 19, size.width * 0.24, lines: 1, 0xB4B4BC)
        let margin = size.width * 0.12
        let width = size.width * 0.76
        text(margin, 78, width * 0.7, lines: 1, 0x26262B, height: 18)
        text(margin, 112, width * 0.35, lines: 1, 0xA7A7B0)
        box(margin, 142, width, 210, 0x7CC4E8, radius: 10)
        context.saveGState()
        context.addPath(
            CGPath(
                roundedRect: CGRect(x: margin, y: 142, width: width, height: 210), cornerWidth: 10, cornerHeight: 10,
                transform: nil))
        context.clip()
        context.setFillColor(color(0xFFE08A))
        context.fillEllipse(in: CGRect(x: margin + width * 0.7, y: 166, width: 56, height: 56))
        for (peak, height, fill) in [(0.28, 130.0, 0x4F8F8B), (0.66, 100.0, 0x3D7471)] as [(CGFloat, CGFloat, UInt32)] {
            context.setFillColor(color(fill))
            context.addLines(between: [
                CGPoint(x: margin + width * (peak - 0.42), y: 352), CGPoint(x: margin + width * peak, y: 352 - height),
                CGPoint(x: margin + width * (peak + 0.42), y: 352),
            ])
            context.fillPath()
        }
        context.restoreGState()
        for paragraph in 0..<3 { text(margin, 380 + CGFloat(paragraph) * 104, width, lines: 4, 0xC6C6CE) }
    }

    private func notes() {
        base(0xFFFDF5)
        box(0, 0, size.width, 44, 0xF6F1E1)
        text(28, 70, size.width * 0.55, lines: 1, 0x33302A, height: 15)
        for paragraph in 0..<5 {
            let y = 112 + CGFloat(paragraph) * 112
            if paragraph == 1 { box(20, y - 12, size.width - 40, 90, 0xFFE58A, radius: 8) }
            text(28, y, size.width - 64, lines: 4, paragraph == 1 ? 0xB99A3A : 0xCFC9B8)
        }
    }

    private func terminal() {
        base(0x1B1D26)
        box(0, 0, size.width, 40, 0x2A2D39)
        let widths: [CGFloat] = [0.3, 0.62, 0.5, 0.71, 0.4, 0.22, 0.56, 0.66, 0.34, 0.48]
        let inks: [UInt32] = [0x8BE9A8, 0x8B90A5, 0x8B90A5, 0x7FB8FF, 0x8B90A5, 0x8BE9A8, 0xFFCB6B, 0x8B90A5, 0xFF8FA3, 0x8B90A5]
        var line = 0
        while 62 + CGFloat(line) * 21 < size.height - 24 {
            let y = 62 + CGFloat(line) * 21
            let ink = inks[line % inks.count]
            if ink == 0x8BE9A8 { box(20, y, 10, 8, 0xFF79C6, radius: 4) }
            box(ink == 0x8BE9A8 ? 38 : 20, y, size.width * widths[line % widths.count], 8, ink, radius: 4)
            line += 1
        }
    }

    private func photos() {
        base(0xFFFFFF)
        box(0, 0, size.width, 40, 0xF1F1F4)
        let fills: [UInt32] = [0xF6A96B, 0x7CC4E8, 0x9BD18B, 0xE88FA8, 0xB9A2EA, 0xF3D36B, 0x6FB7B0, 0xD98C6B]
        let columns = max(3, Int(size.width / 120))
        let side = (size.width - 12) / CGFloat(columns)
        for index in 0..<columns * Int(ceil(size.height / side)) {
            let (column, row) = (CGFloat(index % columns), CGFloat(index / columns))
            box(8 + column * side, 48 + row * side, side - 4, side - 4, fills[(index * 5 + index / columns) % fills.count], radius: 4)
        }
    }

    private func reminders() {
        base(0xFFFFFF, sidebar: 0xF1F1F5, width: size.width * 0.28)
        for index in 0..<4 {
            box(
                16 + CGFloat(index % 2) * size.width * 0.125, 52 + CGFloat(index / 2) * 62, size.width * 0.115, 52, Self.accents[index],
                radius: 10)
        }
        text(size.width * 0.32, 60, size.width * 0.25, lines: 1, 0x0A84FF, height: 18)
        for index in 0..<Int((size.height - 110) / 40) {
            let y = 104 + CGFloat(index) * 40
            context.setStrokeColor(color(index < 3 ? 0x0A84FF : 0xC6C6CE))
            context.setLineWidth(2)
            context.strokeEllipse(in: CGRect(x: size.width * 0.32, y: y, width: 16, height: 16))
            if index < 3 { box(size.width * 0.32 + 4, y + 4, 8, 8, 0x0A84FF, radius: 4) }
            text(size.width * 0.32 + 30, y + 5, size.width * [0.4, 0.52, 0.33, 0.46][index % 4], lines: 1, index < 3 ? 0xD2D2DA : 0x8E8E98)
        }
    }

    private func mail() {
        let list = size.width * 0.38
        base(0xFFFFFF, sidebar: 0xF5F5F8, width: list)
        for index in 0..<Int(size.height / 70) {
            let y = 52 + CGFloat(index) * 70
            if index == 1 { box(8, y - 10, list - 16, 64, 0x0A84FF, radius: 8) }
            if index < 4, index != 1 { box(16, y + 2, 9, 9, 0x0A84FF, radius: 5) }
            text(34, y + 2, list * 0.45, lines: 1, index == 1 ? 0xFFFFFF : 0x4A4A52, height: 9)
            text(34, y + 20, list - 60, lines: 2, index == 1 ? 0xA9D2FF : 0xCACAD2, height: 6, pitch: 13)
        }
        let x = list + 28
        let width = size.width - list - 56
        box(x, 60, 36, 36, 0xF6A96B, radius: 18)
        text(x + 48, 64, width * 0.4, lines: 1, 0x33333A, height: 10)
        text(x + 48, 84, width * 0.6, lines: 1, 0xBDBDC6)
        for paragraph in 0..<4 { text(x, 128 + CGFloat(paragraph) * 108, width, lines: 4, 0xC6C6CE) }
    }

    private func calendar() {
        base(0xFFFFFF)
        text(24, 56, size.width * 0.35, lines: 1, 0x33333A, height: 16)
        let columns = 5
        let top: CGFloat = 96
        let width = (size.width - 32) / CGFloat(columns)
        let height = (size.height - top - 12) / 9
        for row in 0...9 { box(16, top + CGFloat(row) * height, size.width - 32, 1, 0xE6E6EB) }
        for column in 0...columns { box(16 + CGFloat(column) * width, top, 1, height * 9, 0xE6E6EB) }
        for (index, event) in [(0, 1, 2), (1, 0, 1), (1, 3, 3), (2, 2, 2), (3, 1, 1), (3, 5, 2), (4, 3, 2), (0, 6, 2), (4, 7, 1)]
            .enumerated()
        {
            box(
                18 + CGFloat(event.0) * width, top + CGFloat(event.1) * height + 2, width - 5, CGFloat(event.2) * height - 4,
                Self.accents[index % Self.accents.count], radius: 5)
        }
        box(16, top + height * 4.4, size.width - 32, 2, 0xFF3B30)
    }

    private func music() {
        base(0x1E1E22, sidebar: 0x29292F, width: size.width * 0.2)
        for index in 0..<9 {
            text(20, 60 + CGFloat(index) * 32, size.width * 0.12, lines: 1, index == 1 ? 0xFA2D48 : 0x7C7C86, height: 8)
        }
        let left = size.width * 0.2 + 28
        let columns = 4
        let side = (size.width - left - 8) / CGFloat(columns)
        text(left, 58, size.width * 0.2, lines: 1, 0xF2F2F5, height: 18)
        let fills: [UInt32] = [0xFA5C6E, 0x5E8BFF, 0xF3B24F, 0x58C99B, 0xB47CF0, 0x4FC3E0, 0xE87FB5, 0x8CC75A]
        for index in 0..<8 {
            let x = left + CGFloat(index % columns) * side
            let y = 100 + CGFloat(index / columns) * (side + 44)
            box(x, y, side - 20, side - 20, fills[index], radius: 10)
            context.setFillColor(color(0xFFFFFF, 0.28))
            context.fillEllipse(in: CGRect(x: x + side * 0.22, y: y + side * 0.2, width: side * 0.4, height: side * 0.4))
            text(x, y + side - 10, side * 0.55, lines: 1, 0x9A9AA4)
        }
        box(0, size.height - 64, size.width, 64, 0x34343B)
        box(size.width * 0.3, size.height - 34, size.width * 0.4, 5, 0x5B5B64, radius: 3)
        box(size.width * 0.3, size.height - 34, size.width * 0.17, 5, 0xFA2D48, radius: 3)
    }

    private func messages() {
        let list = size.width * 0.32
        base(0xFFFFFF, sidebar: 0xF3F3F7, width: list)
        for index in 0..<Int((size.height - 60) / 62) {
            let y = 56 + CGFloat(index) * 62
            box(16, y, 40, 40, Self.accents[(index + 1) % Self.accents.count], radius: 20)
            text(68, y + 6, list * 0.4, lines: 1, 0x55555E, height: 8)
            text(68, y + 24, list - 92, lines: 1, 0xCACAD2)
        }
        let bubbles: [(sent: Bool, width: CGFloat, lines: Int)] = [
            (false, 0.42, 2), (true, 0.34, 1), (true, 0.5, 3), (false, 0.3, 1), (false, 0.48, 2), (true, 0.38, 2), (false, 0.4, 2),
            (true, 0.3, 1),
        ]
        var y: CGFloat = 60
        for bubble in bubbles where y < size.height - 90 {
            let width = (size.width - list) * bubble.width
            let height = 22 + CGFloat(bubble.lines) * 16
            let x = bubble.sent ? size.width - width - 24 : list + 24
            box(x, y, width, height, bubble.sent ? 0x0A84FF : 0xE6E6EB, radius: 17)
            text(x + 16, y + 15, width - 32, lines: bubble.lines, bubble.sent ? 0xA9D2FF : 0xAEAEB8, height: 6, pitch: 16)
            y += height + 12
        }
        box(list + 24, size.height - 48, size.width - list - 48, 30, 0xF0F0F4, radius: 15)
    }
}

import AppKit
import StripCore

/// An application icon rendered at the size the strip shows it.
struct AppIcon {
    let scale: CGFloat
    let framed: Bool
    let bitmap: CGImage
    let visibleUnitRect: CGRect
    let applicationURL: URL?
    /// The mark without its background, for a framed icon that has one.
    let artwork: WindowIconArtwork?
}

/// Rendering an icon takes a while, so each process's icon is rendered once per scale and style.
final class AppIconCache {
    private var icons: [ProcessID: AppIcon]

    /// Starts with icons that are rendered already.
    init(_ icons: [ProcessID: AppIcon] = [:]) {
        self.icons = icons
    }

    /// `framed` separates the mark from the background, to spread the background over the whole window. Returns the
    /// cached icon when a new one cannot be drawn: AppKit restores its resources only some time after sleep.
    func icon(for pid: ProcessID, scale: CGFloat, framed: Bool) -> AppIcon? {
        let cached = icons[pid]
        if let cached, cached.scale == scale, cached.framed == framed { return cached }
        guard let icon = Self.render(pid, scale: scale, framed: framed) else { return cached }
        icons[pid] = icon
        return icon
    }

    private static func render(_ pid: ProcessID, scale: CGFloat, framed: Bool) -> AppIcon? {
        let app = NSRunningApplication(processIdentifier: pid)
        let pixels = max(framed ? 128 : 1, Int(ceil(StripIconRow.iconSize * scale)))
        guard let icon = app?.icon ?? app?.bundleURL.map({ NSWorkspace.shared.icon(forFile: $0.path) }),
              let context = makeBitmap(width: pixels, height: pixels) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        icon.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        guard let bitmap = context.makeImage() else { return nil }
        let visible = visibleUnitRect(in: context)
        return AppIcon(scale: scale, framed: framed, bitmap: bitmap, visibleUnitRect: visible, applicationURL: app?.bundleURL,
                       artwork: framed ? WindowIconArtwork.extract(from: context, visible: visible) : nil)
    }
}

import AppKit
import StripCore

/// The images of a card's decorations. They are loaded for every card before the motion, which depends on their sizes.
struct CardImages {
    struct Icon {
        let icon: AppIcon
        /// The mark to draw instead of the whole icon.
        let artwork: WindowIconArtwork?
        let badge: BadgeImage?
    }

    let rows: [(place: StripCardDecorations.RowPlace, icons: [Icon])]
    let letter: BadgeImage?
    /// False when an icon could not be loaded.
    let isComplete: Bool

    init(_ slot: StripSlotLayout, style: StripStyle, scale: CGFloat, maximumLetterWidth: CGFloat, cache: AppIconCache) {
        var complete = true
        func load(_ pids: [ProcessID]) -> [AppIcon] {
            let loaded = pids.compactMap { cache.icon(for: $0, scale: scale, framed: !style.snapshotsEnabled) }
            if loaded.count != pids.count || loaded.contains(where: { $0.scale != scale }) { complete = false }
            return loaded
        }
        func badge(for icon: AppIcon) -> BadgeImage? {
            icon.applicationURL.flatMap { style.badges[$0.standardizedFileURL.path] }.flatMap { .dockBadge($0, scale: scale) }
        }
        if style.snapshotsEnabled {
            // The cache can return a framed icon when a plain one cannot be drawn. Its mark is not used here.
            let icons = load(Array(slot.applicationPIDsInDesktopOrder.prefix(4)))
            rows = [(.corner, icons.map { Icon(icon: $0, artwork: nil, badge: badge(for: $0)) })]
        } else {
            let windows = slot.windowsInDesktopOrder
            var badged: Set<URL> = []
            rows = windowIconGroups(windows.map(\.frameAX)).map { group in
                let group = group.map { windows[$0] }
                let icons = load(group.map(\.pid)).map { icon in
                    // An app's badge appears once per card.
                    let isFirst = icon.applicationURL.map { badged.insert($0).inserted } == true
                    return Icon(icon: icon, artwork: icon.artwork, badge: isFirst ? badge(for: icon) : nil)
                }
                return (.centered(on: group), icons)
            }
        }
        letter = slot.key.isEmpty ? nil : BadgeImage.label(slot.key, scale: scale, maxWidth: maximumLetterWidth)
        isComplete = complete
    }

    var decorations: StripCardDecorations {
        StripCardDecorations(rows: rows.map { ($0.place, $0.icons.map(\.stripIcon)) }, letter: letter?.imageSize)
    }
}

extension CardImages.Icon {
    fileprivate var stripIcon: StripIcon {
        StripIcon(artwork == nil ? .icon(ink: icon.visibleUnitRect) : .mark, badge: badge?.imageSize)
    }
}

extension BadgeImage {
    fileprivate var imageSize: StripImageSize { StripImageSize(size: size, ink: visibleUnitRect) }
}

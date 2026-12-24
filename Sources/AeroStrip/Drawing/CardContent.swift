import AppKit
import StripCore

/// The kinds of card the user can choose from.
enum CardKind: String, CaseIterable { case icons, snapshots, blanks }

/// What a card shows besides its stage letter. A card with thumbnails and a card with icons each make it in their own way;
/// the motion, the icons, the badges and the letter are then drawn without knowing the kind. It is loaded for every card
/// before the motion, which depends on the sizes of the images.
struct CardContent {
    struct Icon {
        let pid: ProcessID
        let image: CGImage
        let picture: StripIcon.Picture
        let castsShadow: Bool
        let badge: BadgeImage?
    }

    struct Row {
        let place: StripCardDecorations.RowPlace
        let icons: [Icon]
    }

    enum Windows {
        /// The snapshots there are. Any other window is drawn as a silhouette.
        case thumbnails([WindowID: CGImage])
        /// Outlines filled with the backgrounds of the apps' icons. There is a group for each of `rows`.
        case outlines([WindowGroup])
    }

    /// Nil lets the desktop show between the windows.
    let background: CGColor?
    let windows: Windows
    let rows: [Row]
    /// False when an icon could not be loaded.
    let isComplete: Bool

    /// Snapshots of the windows, and the icons of up to four different apps in the corner. Without `snapshots` every window
    /// is a silhouette.
    static func thumbnails(_ slot: StripSlotLayout, from snapshots: WindowSnapshots?, badges: [String: String], scale: CGFloat,
                           cache: AppIconCache) -> CardContent {
        let images = slot.windows.compactMap { window in
            snapshots?.thumbnailImage(for: window.id, matching: window.windowSize).map { (window.id, $0) }
        }
        let (icons, isComplete) = cache.load(slot.applicationPIDsInDesktopOrder.prefix(4), scale: scale, framed: false)
        // The cache can return a framed icon when a plain one cannot be drawn. Its mark is not used here.
        let row = icons.map { pid, icon in
            Icon(pid: pid, image: icon.bitmap, picture: .icon(ink: icon.visibleUnitRect), castsShadow: true,
                 badge: icon.badge(from: badges, scale: scale))
        }
        // Keep the gaps between screenshots on the card.
        return CardContent(background: NSColor(white: 0.06, alpha: 0.16).cgColor,
                           windows: .thumbnails(Dictionary(images, uniquingKeysWith: { first, _ in first })),
                           rows: [Row(place: .corner, icons: row)], isComplete: isComplete)
    }

    /// Windows filled with the backgrounds of their icons, and the marks of the icons in the middle of the windows.
    static func icons(_ slot: StripSlotLayout, badges: [String: String], scale: CGFloat, cache: AppIconCache) -> CardContent {
        let windows = slot.windowsInDesktopOrder
        var badged: Set<URL> = []
        var groups: [WindowGroup] = [], rows: [Row] = [], isComplete = true
        for indices in windowIconGroups(windows.map(\.frameAX)) {
            let group = indices.map { windows[$0] }
            let loaded = cache.load(group.map(\.pid), scale: scale, framed: true)
            isComplete = isComplete && loaded.isComplete
            let backgrounds = loaded.icons.map { $0.icon.artwork?.background ?? ThumbnailLayer.placeholder }
            groups.append(WindowGroup(windows: group, backgrounds: backgrounds))
            rows.append(Row(place: .centered(on: group), icons: loaded.icons.map { pid, icon in
                // An app's badge appears once per card.
                let isFirst = icon.applicationURL.map { badged.insert($0).inserted } == true
                return Icon(pid: pid, image: icon.artwork?.mark ?? icon.bitmap,
                            picture: icon.artwork == nil ? .icon(ink: icon.visibleUnitRect) : .mark,
                            castsShadow: icon.artwork?.isNearWhite != true,
                            badge: isFirst ? icon.badge(from: badges, scale: scale) : nil)
            }))
        }
        return CardContent(background: nil, windows: .outlines(groups), rows: rows, isComplete: isComplete)
    }

    func decorations(letter: BadgeImage?) -> StripCardDecorations {
        StripCardDecorations(rows: rows.map { row in
            StripCardDecorations.Row(row.icons.map { StripIcon($0.picture, badge: $0.badge?.imageSize) }, at: row.place)
        },
                             letter: letter?.imageSize)
    }
}

extension AppIconCache {
    /// `isComplete` is false when an icon is missing or is only an old one at another scale.
    fileprivate func load(_ pids: some Collection<ProcessID>, scale: CGFloat,
                          framed: Bool) -> (icons: [(pid: ProcessID, icon: AppIcon)], isComplete: Bool) {
        let icons = pids.compactMap { pid in icon(for: pid, scale: scale, framed: framed).map { (pid: pid, icon: $0) } }
        return (icons, icons.count == pids.count && icons.allSatisfy { $0.icon.scale == scale })
    }
}

extension AppIcon {
    fileprivate func badge(from badges: [String: String], scale: CGFloat) -> BadgeImage? {
        applicationURL.flatMap { badges[$0.standardizedFileURL.path] }.flatMap { .dockBadge($0, scale: scale) }
    }
}

extension BadgeImage {
    fileprivate var imageSize: StripImageSize { StripImageSize(size: size, ink: visibleUnitRect) }
}

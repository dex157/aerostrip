import CoreGraphics

/// An image drawn by the app.
package struct StripImageSize {
    /// At the default size of the decorations.
    let size: CGSize
    /// The painted part, in the unit square.
    let ink: CGRect

    package init(size: CGSize, ink: CGRect) {
        self.size = size
        self.ink = ink
    }
}

/// An app icon to place on a card.
package struct StripIcon {
    package enum Picture {
        /// A whole icon with its transparent margin. `ink` is the painted part, in the unit square.
        case icon(ink: CGRect)
        /// Only the app's mark, on a card filled with the icon's own background.
        case mark
    }

    let picture: Picture
    let badge: StripImageSize?

    package init(_ picture: Picture, badge: StripImageSize?) {
        self.picture = picture
        self.badge = badge
    }
}

/// What to place on a card. The sizes are known only after the images are drawn.
package struct StripCardDecorations {
    package enum RowPlace {
        /// Along the bottom edge, from the corner next to the screen edge.
        case corner
        /// In the middle of windows that share one spot.
        case centered(on: [StripWindowLayout])
    }

    package struct Row {
        let place: RowPlace
        let icons: [StripIcon]

        package init(_ icons: [StripIcon], at place: RowPlace) {
            self.place = place
            self.icons = icons
        }
    }

    let rows: [Row]
    let letter: StripImageSize?

    package init(rows: [Row], letter: StripImageSize?) {
        self.rows = rows
        self.letter = letter
    }
}

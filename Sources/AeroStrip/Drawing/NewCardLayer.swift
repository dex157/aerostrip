import AppKit
import StripCore

/// The outline of the card that a carried window would get beside the others, with the letter of its workspace.
struct NewCardLayer {
    let layer = CAShapeLayer()
    private let letter = CALayer()

    init() {
        layer.isHidden = true
        layer.lineWidth = 2
        layer.lineJoin = .round
        layer.lineDashPattern = [6, 4]
        layer.addSublayer(letter)
    }

    func hide() { layer.isHidden = true }

    func show(_ quad: StripQuad, key: String, in panel: StripPanelGeometry, scale: CGFloat) {
        let corners = [quad.bottomLeft, quad.bottomRight, quad.topRight, quad.topLeft]
        let path = CGMutablePath()
        path.addLines(between: corners)
        path.closeSubpath()
        layer.path = path
        layer.strokeColor = NSColor.controlAccentColor.cgColor
        layer.fillColor = NSColor(white: 0.06, alpha: 0.45).cgColor
        layer.isHidden = false

        let image = BadgeImage.letter(key, scale: scale * panel.imageScale, maxWidth: panel.maximumLetterWidth)
        let size = image?.size ?? .zero, letterScale = panel.iconScale
        letter.contents = image?.image
        letter.contentsScale = scale
        letter.bounds = CGRect(x: 0, y: 0, width: size.width * letterScale, height: size.height * letterScale)
        // Part of a card can be past the edge of the screen.
        let area = panel.decorationArea, half = letter.bounds.width / 2
        let x = min(max(corners.map(\.x).reduce(0, +) / 4, area.lowerBound + half), area.upperBound - half)
        letter.position = CGPoint(x: x, y: corners.map(\.y).reduce(0, +) / 4)
    }
}

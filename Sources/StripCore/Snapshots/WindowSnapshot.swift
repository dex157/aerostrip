import CoreGraphics

/// The original window size in points is independent of the resolution of the captured image.
package struct WindowSnapshot {
    package let image: CGImage
    package let windowSize: CGSize

    package init(image: CGImage, windowSize: CGSize) {
        self.image = image
        self.windowSize = windowSize
    }

    /// A strip card can show an image a few points off its layout (an app's grid or reachable size), but never
    /// one stretched from a different layout: the card shows a silhouette until a compatible image arrives.
    package func thumbnailImage(matching size: CGSize) -> CGImage? {
        Self.isThumbnailCompatible(windowSize, size) ? image : nil
    }

    /// Whether a window still has the size its card was laid out for. Only then is it worth capturing.
    package static func matches(_ actual: CGSize, _ target: CGSize) -> Bool {
        abs(actual.width - target.width) <= 1 && abs(actual.height - target.height) <= 1
    }

    /// Per axis: up to 15% of the card's size in points, at least 4 pt and at most 24 pt.
    static func isThumbnailCompatible(_ actual: CGSize, _ target: CGSize) -> Bool {
        guard actual.width > 0, actual.height > 0, target.width > 0, target.height > 0 else { return false }
        func fits(_ actual: CGFloat, _ target: CGFloat) -> Bool {
            abs(actual - target) <= min(24, max(4, target * 0.15))
        }
        return fits(actual.width, target.width) && fits(actual.height, target.height)
    }
}

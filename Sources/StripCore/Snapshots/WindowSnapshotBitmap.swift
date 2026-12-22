import CoreGraphics
import Foundation

package enum WindowSnapshotBitmap {
    /// A parked window may temporarily supply a 1× surface in the top-left of a Retina buffer.
    /// Crop to the nominal 1× region so the preview isn't quarter-filled or shrunk by a 1× recapture.
    package static func copy(_ image: CGImage, nominalSize: CGSize) async -> CGImage? {
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        let rgba = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: rgba
        ), let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        // Allow for fractional window bounds and a pixel of antialiasing at the edge.
        let nominalWidth = Int(ceil(nominalSize.width)) + 1
        let nominalHeight = Int(ceil(nominalSize.height)) + 1
        let retina = image.width > nominalWidth && image.height > nominalHeight
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = context.bytesPerRow
        let cornerOffset = (image.height - 1) * bytesPerRow + (image.width - 1) * 4
        let bgR = Int(pixels[cornerOffset])
        let bgG = Int(pixels[cornerOffset + 1])
        let bgB = Int(pixels[cornerOffset + 2])
        let bgA = Int(pixels[cornerOffset + 3])

        @inline(__always)
        func matchesBg(_ row: UnsafePointer<UInt8>, _ x: Int) -> Bool {
            let i = x * 4
            return abs(Int(row[i]) - bgR) <= 2
                && abs(Int(row[i + 1]) - bgG) <= 2
                && abs(Int(row[i + 2]) - bgB) <= 2
                && abs(Int(row[i + 3]) - bgA) <= 2
        }

        var hasContent = false
        var hasOuterAlpha = false
        var outerMatchesSolidBg = retina
        var innerDiffersFromBg = false

        scan: for y in 0..<image.height {
            let row = pixels.advanced(by: y * bytesPerRow)
            for x in 0..<image.width {
                let alpha = row[x * 4 + 3]
                if alpha != 0 { hasContent = true }
                if !retina {
                    if hasContent { break scan }
                    continue
                }
                if x >= nominalWidth || y >= nominalHeight {
                    if alpha != 0 { hasOuterAlpha = true }
                    if outerMatchesSolidBg && !matchesBg(row, x) {
                        outerMatchesSolidBg = false
                    }
                    // Content beyond the 1× region: the whole buffer is the window.
                    if hasOuterAlpha && !outerMatchesSolidBg { break scan }
                } else if !innerDiffersFromBg && !matchesBg(row, x) {
                    innerDiffersFromBg = true
                }
            }
        }
        guard hasContent, let full = context.makeImage() else { return nil }
        let shouldCrop = retina && (!hasOuterAlpha || (outerMatchesSolidBg && innerDiffersFromBg))
        let width = shouldCrop ? min(image.width, max(1, Int(ceil(nominalSize.width)))) : image.width
        let height = shouldCrop ? min(image.height, max(1, Int(ceil(nominalSize.height)))) : image.height
        return shouldCrop ? full.cropping(to: CGRect(x: 0, y: 0, width: width, height: height)) : full
    }
}

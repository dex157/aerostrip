import CoreGraphics

/// A transparent 8-bit premultiplied RGBA bitmap.
func makeBitmap(width: Int, height: Int) -> CGContext? {
    CGContext(data: nil, width: max(1, width), height: max(1, height), bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
}

/// The part of the bitmap that is painted, from 0 to 1 on both axes, Y up.
func visibleUnitRect(in context: CGContext) -> CGRect {
    guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
    let width = context.width, height = context.height
    var left = width, right = -1, top = height, bottom = -1
    for row in 0..<height {
        let pixels = bytes.advanced(by: row * context.bytesPerRow)
        for x in 0..<width where pixels[4 * x + 3] >= 128 {
            left = min(left, x)
            right = max(right, x)
            top = min(top, row)
            bottom = row
        }
    }
    guard right >= left else { return .zero }
    // Bitmap scan lines start at the top. Decorations use AppKit's upward Y axis.
    let ink = CGRect(x: left, y: height - 1 - bottom, width: right + 1 - left, height: bottom + 1 - top)
    return ink.applying(CGAffineTransform(scaleX: 1 / CGFloat(width), y: 1 / CGFloat(height)))
}

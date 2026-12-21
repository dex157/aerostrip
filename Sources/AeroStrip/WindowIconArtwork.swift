import CoreGraphics

/// Separate the mark from the system-rendered icon, including custom app icons.
/// The caller supplies an 8-bit premultiplied RGBA bitmap. Work once per cached icon.
struct WindowIconArtwork {
    let mark: CGImage
    let background: CGColor
    let isNearWhite: Bool

    static func extract(from image: CGContext, visible: CGRect) -> Self? {
        guard let bytes = image.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = image.width, h = image.height
        let box = CGRect(x: visible.minX * CGFloat(w), y: (1 - visible.maxY) * CGFloat(h),
                         width: visible.width * CGFloat(w), height: visible.height * CGFloat(h)).integral
        guard box.width > 24, box.height > 24 else { return nil }
        func pixel(_ x: Int, _ y: Int) -> UnsafePointer<UInt8> {
            UnsafePointer(bytes + min(h - 1, max(0, y)) * image.bytesPerRow + min(w - 1, max(0, x)) * 4)
        }
        // Sample inside the bevel, avoiding the shadow and rounded corners. A median
        // ignores artwork crossing one edge and tolerates a vertical gradient.
        func sample(inset: CGFloat) -> (color: [Int], spread: Int)? {
            let rect = box.insetBy(dx: box.width * inset, dy: box.height * inset)
            var samples: [UnsafePointer<UInt8>] = []
            for i in -6...6 {
                let x = Int(box.midX + CGFloat(i) * box.width / 26)
                let y = Int(box.midY + CGFloat(i) * box.height / 26)
                samples += [pixel(x, Int(rect.minY)), pixel(x, Int(rect.maxY) - 1),
                            pixel(Int(rect.minX), y), pixel(Int(rect.maxX) - 1, y)]
            }
            samples.removeAll { $0[3] < 245 }
            guard samples.count >= 32 else { return nil }
            let color = (0..<3).map { c in Int(samples.map { $0[c] }.sorted()[samples.count / 2]) }
            let differences = samples.map { difference($0, color) }.sorted()
            return (color, differences[2 * differences.count / 3])
        }
        func difference(_ p: UnsafePointer<UInt8>, _ color: [Int]) -> Int {
            max(abs(Int(p[0]) - color[0]), abs(Int(p[1]) - color[1]), abs(Int(p[2]) - color[2]))
        }
        guard var base = sample(inset: 0.06) else { return nil }
        var inset: CGFloat = 0.05
        // A contrasting frame around a dark display (e.g. Ghostty) can be brighter than
        // the display itself. Sample inside it and discard the display's reflections.
        if base.spread > 24, let inner = sample(inset: 0.11), inner.spread < base.spread,
           zip(base.color, inner.color).contains(where: { abs($0 - $1) > 24 }) {
            base = inner
            inset = 0.13
        }
        guard base.spread < 48 else { return nil }
        let color = base.color
        let threshold = inset > 0.1 ? 108 : max(24, base.spread + 12)
        let crop = box.insetBy(dx: box.width * inset, dy: box.height * inset)
        guard let output = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: image.bitmapInfo.rawValue),
              let dest = output.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var count = 0
        for y in max(0, Int(crop.minY))..<min(h, Int(crop.maxY)) {
            for x in max(0, Int(crop.minX))..<min(w, Int(crop.maxX)) {
                let p = pixel(x, y)
                guard p[3] >= 245 else { continue }
                let alpha = min(32, difference(p, color) - threshold)
                guard alpha > 0 else { continue }
                let out = dest + y * output.bytesPerRow + x * 4
                for c in 0..<4 { out[c] = UInt8(Int(p[c]) * alpha / 32) }
                if alpha >= 16 { count += 1 }
            }
        }
        let coverage = CGFloat(count) / (crop.width * crop.height)
        guard (0.03...0.86).contains(coverage) else { return nil }
        let visibleMark = MacOSWorkspaceVisualAdapter.visibleUnitRect(in: output)
        let rect = CGRect(x: visibleMark.minX * CGFloat(w), y: (1 - visibleMark.maxY) * CGFloat(h),
                          width: visibleMark.width * CGFloat(w), height: visibleMark.height * CGFloat(h))
        guard let mark = output.makeImage()?.cropping(to: rect.insetBy(dx: -1, dy: -1)) else { return nil }
        let background = CGColor(red: CGFloat(color[0]) / 255, green: CGFloat(color[1]) / 255,
                                 blue: CGFloat(color[2]) / 255, alpha: 1)
        return Self(mark: mark, background: background, isNearWhite: color.allSatisfy { $0 >= 225 })
    }
}

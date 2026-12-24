import CoreGraphics
import Foundation

/// The pixels of a frame, 0xAARRGGBB, from the top row down.
struct Frame {
    let width: Int
    let height: Int
    var pixels: [UInt32]
}

/// Collects the frames of a GIF. It keeps only what changes from frame to frame, and all frames share one palette.
struct GifRecorder {
    private struct Patch {
        let x: Int, y: Int, width: Int, height: Int
        /// Zero where nothing changes.
        let pixels: [UInt32]
        /// In hundredths of a second.
        var delay: Int
    }

    private static let transparent = 255
    /// A channel that differs from what is shown by this much or less stays as it is.
    private static let tolerance = 3
    private var shown: Frame?
    private var patches: [Patch] = []

    mutating func add(_ frame: Frame, delay: Int) {
        let (width, height) = (frame.width, frame.height)
        guard var screen = shown else {
            patches = [Patch(x: 0, y: 0, width: width, height: height, pixels: frame.pixels, delay: delay)]
            shown = frame
            return
        }
        shown = nil
        var changes = [UInt32](repeating: 0, count: width * height)
        var (left, right, top, bottom) = (width, -1, height, -1)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = frame.pixels[y * width + x]
                guard Self.differ(pixel, screen.pixels[y * width + x]) else { continue }
                changes[y * width + x] = pixel
                screen.pixels[y * width + x] = pixel
                (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), y)
            }
        }
        shown = screen
        guard right >= 0 else {
            patches[patches.count - 1].delay += delay
            return
        }
        let pixels = (top...bottom).flatMap { changes[$0 * width + left...$0 * width + right] }
        patches.append(Patch(x: left, y: top, width: right - left + 1, height: bottom - top + 1, pixels: pixels, delay: delay))
    }

    private static func differ(_ a: UInt32, _ b: UInt32) -> Bool {
        a != b && [0, 8, 16].contains { abs(Int(a >> $0 & 0xFF) - Int(b >> $0 & 0xFF)) > tolerance }
    }

    func encoded() -> Data {
        guard let first = patches.first else { return Data() }
        var palette = Palette(patches.map(\.pixels), count: Self.transparent)
        var data = Data("GIF89a".utf8)
        func word(_ value: Int) { data += [UInt8(value & 0xFF), UInt8(value >> 8)] }
        word(first.width)
        word(first.height)
        data += [0xF7, 0, 0]
        for index in 0...255 {
            let color = index < palette.colors.count ? palette.colors[index] : 0
            data += [UInt8(color >> 16 & 0xFF), UInt8(color >> 8 & 0xFF), UInt8(color & 0xFF)]
        }
        data += [0x21, 0xFF, 11] + Data("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]
        var shown = [Int](repeating: Self.transparent, count: first.width * first.height)
        for patch in patches {
            var indices = [UInt8](repeating: 0, count: patch.pixels.count)
            for row in 0..<patch.height {
                for column in 0..<patch.width {
                    let (x, y) = (patch.x + column, patch.y + row)
                    let pixel = patch.pixels[row * patch.width + column]
                    guard pixel != 0 else {
                        indices[row * patch.width + column] = UInt8(Self.transparent)
                        continue
                    }
                    let index = palette.index(of: pixel, x: x, y: y)
                    let same = shown[y * first.width + x] == index
                    indices[row * patch.width + column] = UInt8(same ? Self.transparent : index)
                    shown[y * first.width + x] = index
                }
            }
            data += [0x21, 0xF9, 4, 0x05]
            word(patch.delay)
            data += [UInt8(Self.transparent), 0, 0x2C]
            [patch.x, patch.y, patch.width, patch.height].forEach(word)
            data += [0, 8]
            let compressed = lzw(indices)
            for start in stride(from: 0, to: compressed.count, by: 255) {
                let block = compressed[start..<min(start + 255, compressed.count)]
                data.append(UInt8(block.count))
                data += block
            }
            data.append(0)
        }
        data.append(0x3B)
        return data
    }
}

/// Up to `count` colors chosen by median cut.
private struct Palette {
    private(set) var colors: [UInt32] = []
    private var nearest = [Int16](repeating: -1, count: 1 << 18)

    init(_ images: [[UInt32]], count: Int) {
        var histogram = [Int](repeating: 0, count: 1 << 18)
        for image in images { for pixel in image where pixel != 0 { histogram[Self.bin(pixel)] += 1 } }
        typealias Entry = (channels: [Int], count: Int)
        func box(_ entries: [Entry]) -> (entries: [Entry], channel: Int, weight: Double) {
            let ranges = (0..<3).map { c in entries.map { $0.channels[c] }.max()! - entries.map { $0.channels[c] }.min()! }
            let channel = ranges.indices.max { ranges[$0] < ranges[$1] }!
            // The root keeps colors of small things, such as badges.
            return (entries, channel, Double(ranges[channel]) * pow(Double(entries.reduce(0) { $0 + $1.count }), 0.4))
        }
        let used = histogram.indices.filter { histogram[$0] > 0 }
        var boxes = [box(used.map { ([$0 >> 12, $0 >> 6 & 63, $0 & 63], histogram[$0]) })]
        while boxes.count < count, let widest = boxes.indices.max(by: { boxes[$0].weight < boxes[$1].weight }), boxes[widest].weight > 0 {
            let (entries, channel, _) = boxes.remove(at: widest)
            let sorted = entries.sorted { $0.channels[channel] < $1.channels[channel] }
            let half = sorted.reduce(0) { $0 + $1.count } / 2
            var (split, sum) = (0, 0)
            while split < sorted.count - 1, sum <= half {
                sum += sorted[split].count
                split += 1
            }
            boxes += [box(Array(sorted[..<split])), box(Array(sorted[split...]))]
        }
        colors = boxes.map { box in
            let total = box.entries.reduce(0) { $0 + $1.count }
            return (0..<3).reduce(UInt32(0)) { color, c in
                let mean = Double(box.entries.reduce(0) { $0 + $1.channels[c] * $1.count }) / Double(total)
                return color << 8 | UInt32((mean * 255 / 63).rounded())
            }
        }
    }

    /// Ordered dithering depends only on the place, so what does not move does not flicker.
    mutating func index(of pixel: UInt32, x: Int, y: Int) -> Int {
        let threshold = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5][(y & 3) * 4 + (x & 3)]
        let shift = (threshold - 8) / 2
        func dithered(_ value: UInt32) -> UInt32 { UInt32(min(255, max(0, Int(value & 0xFF) + shift))) }
        let bin = Self.bin(dithered(pixel >> 16) << 16 | dithered(pixel >> 8) << 8 | dithered(pixel))
        if nearest[bin] < 0 {
            let color = [bin >> 12, bin >> 6 & 63, bin & 63].map { $0 * 255 / 63 }
            func distance(_ other: UInt32) -> Int {
                let (r, g, b) = (Int(other >> 16 & 0xFF) - color[0], Int(other >> 8 & 0xFF) - color[1], Int(other & 0xFF) - color[2])
                return 3 * r * r + 4 * g * g + 2 * b * b
            }
            nearest[bin] = Int16(colors.indices.min { distance(colors[$0]) < distance(colors[$1]) }!)
        }
        return Int(nearest[bin])
    }

    private static func bin(_ pixel: UInt32) -> Int {
        Int((pixel >> 18 & 63) << 12 | (pixel >> 10 & 63) << 6 | pixel >> 2 & 63)
    }
}

/// GIF's variant of LZW for 8-bit indices.
private func lzw(_ indices: [UInt8]) -> [UInt8] {
    let clear = 256
    let end = 257
    var output: [UInt8] = []
    var (buffer, bits, width, next) = (0, 0, 9, 258)
    var table = [Int16](repeating: -1, count: 4096 * 256)
    func emit(_ code: Int) {
        buffer |= code << bits
        bits += width
        while bits >= 8 {
            output.append(UInt8(buffer & 0xFF))
            buffer >>= 8
            bits -= 8
        }
    }
    emit(clear)
    var prefix = Int(indices[0])
    for index in indices.dropFirst() {
        let entry = prefix << 8 | Int(index)
        if table[entry] >= 0 {
            prefix = Int(table[entry])
            continue
        }
        emit(prefix)
        if next < 4096 {
            table[entry] = Int16(next)
            if next == 1 << width { width += 1 }
            next += 1
        } else {
            emit(clear)
            table = [Int16](repeating: -1, count: table.count)
            (width, next) = (9, 258)
        }
        prefix = Int(index)
    }
    emit(prefix)
    emit(end)
    if bits > 0 { output.append(UInt8(buffer & 0xFF)) }
    return output
}

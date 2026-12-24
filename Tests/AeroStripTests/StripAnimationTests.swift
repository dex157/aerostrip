import Metal
import QuartzCore
import StripCore
import Testing

@testable import AeroStrip

/// What Core Animation shows while the cards move, frame by frame.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs Metal"))
struct StripAnimationTests {
    /// Card C is in all of them, so there is always a card to follow.
    enum Change: CaseIterable {
        case reorder, dropIn, resize

        var keys: [String] { self == .dropIn ? ["B", "A", "C"] : self == .reorder ? ["C", "A"] : ["A", "C"] }
        var dropInKey: String? { self == .dropIn ? "B" : nil }
    }

    /// The new layers show the cards where the old ones had them at that instant, and a card that fades in as bright.
    @Test(arguments: [StripEdge.left, .right], Change.allCases)
    func aRedrawInTheMiddleOfAShiftShowsTheCardsAsTheyWere(edge: StripEdge, change: Change) throws {
        for alignment in [StripAlignment.bottom, .top] {
            let strip = try OffscreenStrip(edge: edge, alignment: alignment)
            strip.show(["C"])
            strip.show(["A", "C"], dropInKey: "A")
            for _ in 1...2 {
                // The first frame of the redraw is the one that was on screen.
                strip.now += 0.12
                let before = strip.cards()
                strip.show(change.keys, dropInKey: change.dropInKey, narrow: change == .resize)
                let after = strip.cards()
                #expect(before["C"] != nil)
                for (key, card) in before {
                    let redrawn = try #require(after[key], "\(alignment) \(key)")
                    #expect(redrawn.isClose(to: card, within: 1), "\(alignment) \(key)")
                    // Cards that show through each other change the brightest pixel a little, and GPUs round differently.
                    #expect(abs(redrawn.brightness - card.brightness) <= 12, "\(alignment) \(key)")
                }
            }
        }
    }

    @Test(arguments: [(StripEdge.left, StripAlignment.bottom), (.right, .center), (.right, .top)])
    func cardsMoveSmoothlyAndStopInTheirPlaces(edge: StripEdge, alignment: StripAlignment) throws {
        let strip = try OffscreenStrip(edge: edge, alignment: alignment)
        strip.show(["B", "C"])
        strip.show(["A", "B", "C"], dropInKey: "A")
        let start = strip.now
        let end = start + (try #require(strip.drawn.motion.remainingShift(at: start)))
        var last = strip.cards()
        var traveled: CGFloat = 0
        while strip.now + 1.0 / 30 < end {
            strip.now += 1.0 / 30
            let cards = strip.cards()
            for (key, card) in cards {
                // The dropping card fades in, so at first only a part of it is bright enough to be found.
                guard let previous = last[key], key != "A" || strip.now > start + CardFade(drops: true, start: start).duration else {
                    continue
                }
                traveled += abs(card.frame.midY - previous.frame.midY)
                #expect(card.isClose(to: previous, within: 30), "\(key) \(strip.now - start)")
            }
            last = cards
        }
        #expect(traveled > 30)

        // Nothing jumps when the animations end and the layers show their own places.
        strip.now = end - 0.001
        let moving = strip.cards()
        strip.now = end + 0.001
        let resting = strip.cards()
        #expect(resting.count == 3)
        for (key, card) in moving { #expect(resting[key]?.isClose(to: card, within: 1) == true, "\(key)") }
        let still = try OffscreenStrip(edge: edge, alignment: alignment)
        still.show(["A", "B", "C"])
        still.now += 1
        #expect(still.cards() == resting)
    }
}

private struct ShownCard: Equatable {
    var frame: CGRect
    /// The brightest pixel of the card's color, up to 255.
    var brightness: Int

    func isClose(to other: ShownCard, within distance: CGFloat) -> Bool {
        let (a, b) = (frame, other.frame)
        return max(abs(a.minX - b.minX), abs(a.maxX - b.maxX), abs(a.minY - b.minY), abs(a.maxY - b.maxY)) <= distance
    }
}

/// A strip that Core Animation renders into a texture. Every card is filled with its own color, to find it in a frame.
private final class OffscreenStrip {
    private static let keys: [UInt32: String] = [0x800000: "A", 0x8000: "B", 0x80: "C"]

    private(set) var drawn = DrawnStrip()
    /// The layers are paused, and show the state of their animations at this moment.
    var now: CFTimeInterval = 100 {
        didSet { setTime() }
    }
    private let panel: StripPanelGeometry
    private var snapshots = WindowSnapshots()
    private let root = CALayer()
    private let texture: any MTLTexture
    private let queue: any MTLCommandQueue
    private let renderer: CARenderer

    init(edge: StripEdge, alignment: StripAlignment) throws {
        panel = StripPanelGeometry(
            visibleAX: CGRect(x: 0, y: 0, width: 1440, height: 900),
            coordinates: ScreenCoordinateSpace(primaryHeight: 900), edge: edge,
            metrics: StripMetrics(alignment: alignment))
        root.frame = CGRect(origin: .zero, size: panel.frameAppKit.size)
        let device = try #require(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(root.frame.width.rounded(.up)),
            height: Int(root.frame.height.rounded(.up)), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        texture = try #require(device.makeTexture(descriptor: descriptor))
        queue = try #require(device.makeCommandQueue())
        // With the same queue, a buffer committed after a frame completes after it.
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        renderer.layer = root
        renderer.bounds = root.bounds
        root.speed = 0
        setTime()
    }

    /// Does what `StripView` does.
    func show(_ keys: [String], dropInKey: String? = nil, narrow: Bool = false) {
        let stages = keys.map { stage($0, narrow: narrow) }
        let request = UUID()
        _ = snapshots.begin(request, stages: stages, periodic: true)
        for stage in stages {
            let window = stage.windows[0]
            _ = snapshots.publish(
                WindowSnapshot(image: Self.image(of: stage.key), windowSize: window.frameAX.size), for: window.id,
                request: request)
        }
        let update = drawn.presentation.update(
            to: stages, in: panel, dropInKey: dropInKey, origins: drawn.motionOrigins(at: now), physics: .balanced)
        let style = StripStyle(cards: .snapshots, animations: true, reduceMotion: false, badges: [:])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var drawing = StripDrawing(
            update, in: panel, style: style, scale: 1, previous: drawn, now: now, icons: AppIconCache(),
            snapshots: snapshots)
        drawing.drawCards()
        root.sublayers = drawing.cardLayers
        // A paused layer converts every time to the same moment, but a fade that continues began in the past.
        (root.speed, root.timeOffset) = (1, 0)
        _ = drawing.startAnimations(at: now)
        (root.speed, root.timeOffset) = (0, now)
        CATransaction.commit()
        CATransaction.flush()
        drawn = drawing.drawn
    }

    private func setTime() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.timeOffset = now
        CATransaction.commit()
        CATransaction.flush()
    }

    /// The cards that are visible now.
    func cards() -> [String: ShownCard] {
        let width = texture.width
        let height = texture.height
        clear()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        finish(queue.makeCommandBuffer())
        var pixels = [UInt32](repeating: 0, count: width * height)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        var cards: [String: ShownCard] = [:]
        pixels.withUnsafeBufferPointer { pixels in
            for y in 0..<height {
                for x in 0..<width {
                    // The high bits of red, green and blue.
                    let value = pixels[y * width + x]
                    let color = value & 0x808080
                    guard color != 0, let key = Self.keys[color] else { continue }
                    let pixel = CGRect(x: x, y: y, width: 1, height: 1)
                    let brightness = Int(max(value >> 16 & 0xFF, value >> 8 & 0xFF, value & 0xFF))
                    let card = cards[key]
                    cards[key] = ShownCard(frame: card?.frame.union(pixel) ?? pixel, brightness: max(card?.brightness ?? 0, brightness))
                }
            }
        }
        return cards
    }

    private func clear() {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let buffer = queue.makeCommandBuffer()
        buffer?.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        finish(buffer)
    }

    private func finish(_ buffer: (any MTLCommandBuffer)?) {
        buffer?.commit()
        buffer?.waitUntilCompleted()
    }

    private func stage(_ key: String, narrow: Bool) -> StripRenderStage {
        let id = WindowID(key.unicodeScalars.first!.value)
        return StripRenderStage(
            key: key,
            windows: [
                StripRenderWindow(id: id, pid: -1, frameAX: CGRect(x: 0, y: 0, width: narrow ? 1300 : 1440, height: 900))
            ])
    }

    private static func image(of key: String) -> CGImage {
        let context = makeBitmap(width: 16, height: 10)!
        context.setFillColor(CGColor(srgbRed: key == "A" ? 1 : 0, green: key == "B" ? 1 : 0, blue: key == "C" ? 1 : 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 10))
        return context.makeImage()!
    }
}

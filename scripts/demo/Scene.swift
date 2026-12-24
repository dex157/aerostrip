import AppKit
import Metal
import QuartzCore
import StripCore

/// Layers that Core Animation renders into a texture. They are paused and show their animations at `now`.
final class Canvas {
    let content = CALayer()
    let size: CGSize
    var now: CFTimeInterval = 100 {
        didSet { transaction { root.timeOffset = now } }
    }
    private let root = CALayer()
    private let texture: any MTLTexture
    private let queue: any MTLCommandQueue
    private let renderer: CARenderer

    init(size: CGSize, scale: CGFloat, background: CGColor) {
        self.size = size
        let device = MTLCreateSystemDefaultDevice()!
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int(size.height * scale), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        texture = device.makeTexture(descriptor: descriptor)!
        queue = device.makeCommandQueue()!
        renderer = CARenderer(
            mtlTexture: texture,
            options: [
                kCARendererMetalCommandQueue: queue, kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            ])
        root.frame = CGRect(x: 0, y: 0, width: texture.width, height: texture.height)
        root.backgroundColor = background
        content.anchorPoint = .zero
        content.bounds = CGRect(origin: .zero, size: size)
        content.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        root.addSublayer(content)
        renderer.layer = root
        renderer.bounds = root.bounds
        root.speed = 0
        transaction { root.timeOffset = now }
    }

    /// Runs `body` while the clock goes, so that the animations it adds begin at the times it asks for.
    func update(_ body: () -> Void) {
        transaction {
            (root.speed, root.timeOffset) = (1, 0)
            body()
            (root.speed, root.timeOffset) = (0, now)
        }
    }

    func render() -> Frame {
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        // On the same queue, a buffer committed after the frame completes after it.
        let buffer = queue.makeCommandBuffer()!
        buffer.commit()
        buffer.waitUntilCompleted()
        let (width, height) = (texture.width, texture.height)
        var pixels = [UInt32](repeating: 0, count: width * height)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        // The texture has the bottom row first.
        return Frame(width: width, height: height, pixels: (0..<height).reversed().flatMap { pixels[$0 * width..<($0 + 1) * width] })
    }

    private func transaction(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
        CATransaction.flush()
    }
}

struct DemoWorkspace {
    let key: String
    /// The windows and their places in the unit square, Y down, the topmost last.
    let windows: [(app: DemoApp, place: CGRect)]

    static let all: [DemoWorkspace] = [
        DemoWorkspace(
            key: "B",
            windows: [
                (.safari, CGRect(x: 0, y: 0, width: 0.62, height: 1)),
                (.notes, CGRect(x: 0.62, y: 0, width: 0.38, height: 1)),
            ]),
        DemoWorkspace(
            key: "C",
            windows: [
                (.terminal, CGRect(x: 0, y: 0, width: 0.56, height: 1)),
                (.photos, CGRect(x: 0.56, y: 0, width: 0.44, height: 0.5)),
                (.reminders, CGRect(x: 0.56, y: 0.5, width: 0.44, height: 0.5)),
            ]),
        DemoWorkspace(
            key: "M",
            windows: [
                (.mail, CGRect(x: 0, y: 0, width: 0.6, height: 1)),
                (.calendar, CGRect(x: 0.6, y: 0, width: 0.4, height: 1)),
            ]),
        DemoWorkspace(key: "T", windows: [(.messages, CGRect(x: 0, y: 0, width: 1, height: 1))]),
        DemoWorkspace(key: "P", windows: [(.music, CGRect(x: 0, y: 0, width: 1, height: 1))]),
    ]
}

/// A screen with a desktop, the windows of the current workspace and the strip, drawn by the code of the app.
final class DemoScreen {
    static let menuBarHeight: CGFloat = 26
    /// The room for windows. The cards are the same on a narrow screen that shows only the strip.
    private static let desktop = CGSize(width: 1044, height: 708)
    private static let gap: CGFloat = 8

    let layer = CALayer()
    private let canvas: Canvas
    private let config: AeroStripConfig
    private let badges: [String: String]
    private let showsWindows: Bool
    private let panel: StripPanelGeometry
    private let icons: AppIconCache
    private let scale: CGFloat
    private var snapshots = WindowSnapshots()
    private let strip = CALayer()
    private let windows = CALayer()
    private var drawn = DrawnStrip()
    private var current: String
    private var recent: [String]
    private let images: [WindowID: CGImage]

    init(
        on canvas: Canvas, frame: CGRect, config: AeroStripConfig, keys: String = "BCMTP", badges: [DemoApp: String] = [:],
        showsWindows: Bool = false, scale: CGFloat = 2
    ) {
        self.canvas = canvas
        self.config = config
        self.badges = Dictionary(uniqueKeysWithValues: badges.map { ($0.standardizedPath, $1) })
        self.showsWindows = showsWindows
        self.scale = scale
        current = String(keys.first!)
        recent = keys.dropFirst().map(String.init)
        let screen = CGRect(origin: .zero, size: frame.size)
        panel = StripPanelGeometry(
            visibleAX: CGRect(x: 0, y: Self.menuBarHeight, width: screen.width, height: screen.height - Self.menuBarHeight),
            coordinates: ScreenCoordinateSpace(primaryHeight: screen.height), edge: config.edge, metrics: config.metrics,
            marginX: config.marginX, marginY: config.marginY)
        let imageScale = scale * panel.imageScale
        icons = AppIconCache(
            Dictionary(
                uniqueKeysWithValues: DemoApp.allCases.map {
                    ($0.rawValue, $0.icon(scale: imageScale, framed: config.cards == .icons))
                }))
        images = Dictionary(
            uniqueKeysWithValues: DemoWorkspace.all.flatMap { workspace in
                Self.stage(workspace).windows.map { ($0.id, windowImage(DemoApp(rawValue: $0.pid)!, size: $0.frameAX.size)) }
            })
        layer.frame = frame
        layer.cornerRadius = 12
        layer.masksToBounds = true
        let wallpaper = CAGradientLayer()
        wallpaper.frame = screen
        wallpaper.colors = [color(0x2B3A67), color(0x4B6C9E), color(0x86A9B8)]
        wallpaper.startPoint = CGPoint(x: 0.2, y: 1)
        wallpaper.endPoint = CGPoint(x: 0.8, y: 0)
        let menuBar = CALayer()
        menuBar.frame = CGRect(x: 0, y: screen.height - Self.menuBarHeight, width: screen.width, height: Self.menuBarHeight)
        menuBar.backgroundColor = color(0x141A2C, 0.55)
        strip.frame = panel.frameAppKit
        windows.frame = screen
        layer.sublayers = [wallpaper, menuBar, strip, windows]
        canvas.update {
            canvas.content.addSublayer(layer)
            draw(dropIn: nil)
        }
    }

    /// What `StripState` does when AeroSpace switches.
    func switchWorkspace(to key: String) {
        let from = current
        recent = [from] + recent.filter { $0 != key }
        current = key
        canvas.update { draw(dropIn: from) }
    }

    /// The middle of a card at rest, in the coordinates of the canvas.
    func center(of key: String) -> CGPoint {
        let card = drawn.layout.slots.first { $0.key == key }!.hitRect
        return CGPoint(x: layer.frame.minX + strip.frame.minX + card.midX, y: layer.frame.minY + strip.frame.minY + card.midY)
    }

    private static func stage(_ workspace: DemoWorkspace) -> StripRenderStage {
        let index = DemoWorkspace.all.firstIndex { $0.key == workspace.key }!
        return StripRenderStage(
            key: workspace.key,
            windows: workspace.windows.enumerated().map { number, window in
                let frame = CGRect(
                    x: window.place.minX * desktop.width, y: window.place.minY * desktop.height,
                    width: window.place.width * desktop.width, height: window.place.height * desktop.height)
                return StripRenderWindow(
                    id: WindowID(10 * index + number + 1), pid: window.app.rawValue,
                    frameAX: frame.insetBy(dx: gap / 2, dy: gap / 2))
            })
    }

    private static func stage(_ key: String) -> StripRenderStage { stage(DemoWorkspace.all.first { $0.key == key }!) }

    /// Does what `StripView` does.
    private func draw(dropIn: String?) {
        let stages = recent.map { Self.stage($0) }
        let request = UUID()
        for window in snapshots.begin(request, stages: stages, periodic: true) {
            _ = snapshots.publish(
                WindowSnapshot(image: images[window.id]!, windowSize: window.frameAX.size), for: window.id, request: request)
        }
        let style = StripStyle(cards: config.cards, animations: config.animations, reduceMotion: false, badges: badges)
        let update = drawn.presentation.update(
            to: stages, in: panel, dropInKey: dropIn,
            origins: style.movesCards ? drawn.motionOrigins(at: canvas.now) : nil, physics: config.physics)
        var drawing = StripDrawing(
            update, in: panel, style: style, scale: scale, previous: drawn, now: canvas.now, icons: icons,
            snapshots: snapshots)
        drawing.drawCards()
        strip.sublayers = drawing.cardLayers
        _ = drawing.startAnimations(at: canvas.now)
        drawn = drawing.drawn
        if showsWindows { drawWindows() }
    }

    private func drawWindows() {
        let left = config.edge == .left ? layer.bounds.width - Self.desktop.width - 8 : 8
        windows.sublayers = Self.stage(current).windows.map { window in
            let frame = window.frameAX.offsetBy(dx: left, dy: Self.menuBarHeight + 8)
            let shadow = CALayer()
            shadow.frame = CGRect(x: frame.minX, y: layer.bounds.height - frame.maxY, width: frame.width, height: frame.height)
            shadow.shadowOpacity = 0.35
            shadow.shadowRadius = 10
            shadow.shadowOffset = CGSize(width: 0, height: -4)
            shadow.shadowPath = CGPath(roundedRect: shadow.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
            let content = CALayer()
            content.frame = shadow.bounds
            content.contents = images[window.id]
            content.minificationFilter = .trilinear
            content.cornerRadius = 10
            content.masksToBounds = true
            shadow.addSublayer(content)
            return shadow
        }
    }
}

extension DemoApp {
    fileprivate var standardizedPath: String { url.standardizedFileURL.path }
}

/// The pointer, for the recordings with clicks. `position` is its tip.
func makePointer() -> CALayer {
    let shape = CAShapeLayer()
    let path = CGMutablePath()
    path.addLines(
        between: [(0, 0), (0, -17), (4, -13.4), (6.6, -19.4), (9.4, -18.2), (6.8, -12.3), (12, -12)].map { CGPoint(x: $0.0, y: $0.1) })
    path.closeSubpath()
    shape.path = path
    shape.fillColor = color(0x000000)
    shape.strokeColor = color(0xFFFFFF)
    shape.lineWidth = 1.4
    shape.shadowOpacity = 0.4
    shape.shadowRadius = 2
    shape.shadowOffset = CGSize(width: 0, height: -1)
    shape.setAffineTransform(CGAffineTransform(scaleX: 1.6, y: 1.6))
    shape.zPosition = 1000
    return shape
}

func makeCaption(_ text: String, centeredAt point: CGPoint, scale: CGFloat) -> CALayer {
    let string = NSAttributedString(
        string: text,
        attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 17, weight: .medium), .foregroundColor: NSColor(white: 0.92, alpha: 1),
        ])
    let size = CGSize(width: ceil(string.size().width), height: ceil(string.size().height))
    let context = makeBitmap(width: Int(size.width * scale), height: Int(size.height * scale))!
    context.scaleBy(x: scale, y: scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    string.draw(at: .zero)
    NSGraphicsContext.restoreGraphicsState()
    let layer = CALayer()
    layer.frame = CGRect(
        x: (point.x - size.width / 2).rounded(), y: (point.y - size.height / 2).rounded(), width: size.width, height: size.height)
    layer.contents = context.makeImage()
    layer.contentsScale = scale
    return layer
}

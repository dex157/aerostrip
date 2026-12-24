// Renders the pictures of README.md. Run it with scripts/make-demo.sh.
import AppKit
import StripCore

let output = URL(fileURLWithPath: CommandLine.arguments[1])
/// Names of the pictures to make. Empty makes all of them.
let wanted = Set(CommandLine.arguments.dropFirst(2))
let framesPerSecond = 50.0
let background = color(0x171A21)

func config(_ change: (inout AeroStripConfig) -> Void) -> AeroStripConfig {
    var config = AeroStripConfig()
    change(&config)
    return config
}

func make(_ name: String, _ body: () throws -> Data) rethrows {
    guard wanted.isEmpty || wanted.contains(name) else { return }
    let data = try body()
    try! data.write(to: output.appendingPathComponent(name))
    print(name, data.count / 1024, "KB")
}

func png(_ canvas: Canvas) -> Data {
    let frame = canvas.render()
    let image = frame.pixels.withUnsafeBytes { bytes in
        CGImage(
            width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frame.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

/// Runs the events at their times and records the canvas.
func gif(
    _ canvas: Canvas, duration: TimeInterval, events: [(at: TimeInterval, run: () -> Void)],
    eachFrame: (TimeInterval) -> Void = { _ in }
) -> Data {
    var recorder = GifRecorder()
    var events = events[...]
    // The fades of the first drawing are over by then.
    let start = canvas.now + 10
    for frame in 0..<Int(duration * framesPerSecond) {
        let time = Double(frame) / framesPerSecond
        canvas.now = start + time
        while let event = events.first, event.at <= time {
            event.run()
            events.removeFirst()
        }
        eachFrame(time)
        recorder.add(canvas.render(), delay: Int(100 / framesPerSecond))
    }
    return recorder.encoded()
}

/// Screens next to each other, each with its settings above it.
func columns(
    _ variants: [(caption: String, config: AeroStripConfig)], screen: CGSize, scale: CGFloat, badges: [DemoApp: String] = [:],
    keys: String = "BCMTP", showsWindows: Bool = false
) -> (canvas: Canvas, screens: [DemoScreen]) {
    let margin: CGFloat = 24
    let caption: CGFloat = 34
    let canvas = Canvas(
        size: CGSize(width: margin + CGFloat(variants.count) * (screen.width + margin), height: screen.height + 2 * margin + caption),
        scale: scale, background: background)
    let screens = variants.enumerated().map { index, variant in
        let frame = CGRect(x: margin + CGFloat(index) * (screen.width + margin), y: margin, width: screen.width, height: screen.height)
        let captionScale = showsWindows ? 2.0 : 1.0
        let text = makeCaption(variant.caption, centeredAt: .zero, scale: 3)
        text.position = CGPoint(x: frame.midX, y: frame.maxY + margin / 2 + caption / 2)
        text.setAffineTransform(CGAffineTransform(scaleX: captionScale, y: captionScale))
        canvas.update { canvas.content.addSublayer(text) }
        return DemoScreen(on: canvas, frame: frame, config: variant.config, keys: keys, badges: badges, showsWindows: showsWindows)
    }
    return (canvas, screens)
}

func still(_ scene: (canvas: Canvas, screens: [DemoScreen])) -> Data {
    scene.canvas.now += 10
    return png(scene.canvas)
}

let badges: [DemoApp: String] = [.mail: "12", .messages: "3", .reminders: "5"]
let slice = CGSize(width: 260, height: 700)

make("demo.gif") {
    let canvas = Canvas(size: CGSize(width: 1200, height: 750), scale: 1.2, background: background)
    let screen = DemoScreen(
        on: canvas, frame: CGRect(origin: .zero, size: canvas.size), config: AeroStripConfig(), badges: badges,
        showsWindows: true)
    let pointer = makePointer()
    canvas.update { canvas.content.addSublayer(pointer) }
    // The last three come faster than the cards settle. The strip ends as it began, so the recording loops.
    let clicks: [(at: TimeInterval, key: String)] = [(1.2, "M"), (3.0, "P"), (4.8, "T"), (6.4, "M"), (6.75, "C"), (7.1, "B")]
    let rest = CGPoint(x: 760, y: 330)
    var (from, to) = (rest, rest)
    var (next, isMoving) = (0, false)
    return gif(canvas, duration: 9, events: clicks.map { click in (click.at, { screen.switchWorkspace(to: click.key) }) }) { time in
        // The pointer sets out for the next card when the previous click is done.
        while next < clicks.count, time > clicks[next].at {
            (from, isMoving) = (to, false)
            next += 1
        }
        let travel: TimeInterval = next > 3 ? 0.3 : 0.7
        let arrival = next < clicks.count ? clicks[next].at - 0.05 : 8.4
        if !isMoving, time >= arrival - travel { (to, isMoving) = (next < clicks.count ? screen.center(of: clicks[next].key) : rest, true) }
        let part = min(1, max(0, (time - arrival + travel) / travel))
        let eased = part * part * (3 - 2 * part)
        canvas.update { pointer.position = CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased) }
    }
}

make("carry.gif") {
    let canvas = Canvas(size: CGSize(width: 1200, height: 750), scale: 1.2, background: background)
    let screen = DemoScreen(
        on: canvas, frame: CGRect(origin: .zero, size: canvas.size), config: config { $0.cards = .snapshots }, keys: "BCMT",
        showsWindows: true)
    // Its windows are as wide as when the recording ends, so that it loops.
    screen.move(.notes, to: "T")
    screen.move(.notes, to: "B")
    let pointer = makePointer()
    canvas.update { canvas.content.addSublayer(pointer) }
    let rest = CGPoint(x: 700, y: 330)
    // Onto a card and back to the screen, then below the cards and back.
    let carries: [(start: () -> CGPoint, end: () -> CGPoint, key: String)] = [
        ({ screen.titleBar(of: .notes) }, { screen.center(of: "T") }, "T"),
        ({ screen.center(of: .notes, on: "T") }, { rest }, "B"),
        ({ screen.titleBar(of: .notes) }, { CGPoint(x: screen.center(of: "T").x, y: 75) }, "N"),
        ({ screen.center(of: .notes, on: "N") }, { rest }, "B"),
    ]
    let period: TimeInterval = 2.6
    var (from, start, end) = (rest, rest, rest)
    var isCarrying = false
    let events = carries.enumerated().flatMap { index, carry -> [(at: TimeInterval, run: () -> Void)] in
        let begin = Double(index) * period
        return [
            (begin, { (from, start, end) = (index == 0 ? rest : end, carry.start(), carry.end()) }),
            (begin + 0.9, { isCarrying = true }),
            (
                begin + 2.2,
                {
                    isCarrying = false
                    screen.move(.notes, to: carry.key)
                }
            ),
        ]
    }
    return gif(canvas, duration: period * Double(carries.count), events: events) { time in
        func moving(_ a: CGPoint, _ b: CGPoint, _ part: Double) -> CGPoint {
            let part = min(1, max(0, part)), eased = part * part * (3 - 2 * part)
            return CGPoint(x: a.x + (b.x - a.x) * eased, y: a.y + (b.y - a.y) * eased)
        }
        let step = time.truncatingRemainder(dividingBy: period)
        let point = !isCarrying && step < 1.5 ? moving(from, start, (step - 0.3) / 0.5) : moving(start, end, (step - 0.9) / 0.9)
        canvas.update { pointer.position = point }
        if isCarrying { screen.carry(.notes, from: start, to: point, newKey: "N") }
    }
}

make("cards.png") {
    still(
        columns(
            CardKind.allCases.map { cards in ("cards = \"\(cards.rawValue)\"", config { $0.cards = cards }) }, screen: slice, scale: 2,
            badges: badges))
}

make("edge.png") {
    still(
        columns(
            StripEdge.allCases.map { edge in ("edge = \"\(edge.rawValue)\"", config { $0.edge = edge }) },
            screen: CGSize(width: 1200, height: 750), scale: 0.7, showsWindows: true))
}

make("perspective.png") {
    still(
        columns(
            [0, 0.5, 1].map { value in
                ("perspective = \(value == 0.5 ? "0.5" : "\(Int(value))")", config { ($0.perspective, $0.cards) = (value, .snapshots) })
            }, screen: CGSize(width: 300, height: 700), scale: 1.5))
}

make("shrink.png") {
    still(
        columns(
            StripShrink.allCases.map { shrink in ("shrink = \"\(shrink.rawValue)\"", config { $0.shrink = shrink }) }, screen: slice,
            scale: 1.5))
}

/// Switches back and forth on every screen at once, and ends as it began.
func motionGif(_ variants: [(caption: String, config: AeroStripConfig)]) -> Data {
    let (canvas, screens) = columns(variants, screen: slice, scale: 1.2, keys: "BCMT")
    let switches: [(at: TimeInterval, key: String)] = [(0.8, "M"), (2.4, "T"), (4.0, "M"), (5.6, "C"), (7.2, "B")]
    return gif(canvas, duration: 8.4, events: switches.map { step in (step.at, { screens.forEach { $0.switchWorkspace(to: step.key) } }) })
}

make("align.gif") {
    motionGif(StripAlignment.allCases.map { align in ("align = \"\(align.rawValue)\"", config { $0.align = align }) })
}

make("damping.gif") {
    motionGif(
        [0, 0.5, 1].map { value in
            ("damping = \(value == 0.5 ? "0.5" : "\(Int(value))")", config { ($0.damping, $0.align) = (value, .bottom) })
        })
}

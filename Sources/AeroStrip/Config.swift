import Foundation
import StripCore

/// `~/.config/aerostrip/aerostrip.toml` (or `$XDG_CONFIG_HOME/aerostrip/aerostrip.toml`).
/// Missing keys keep their defaults; the file is written with the defaults on first launch.
struct AeroStripConfig: Equatable {
    /// Card size, spacing, projection and alignment for the strip geometry.
    var metrics: StripMetrics {
        var metrics = StripMetrics.workspacePreview(sizePercent: size / Self.fullCardHeight * 100, spacing: spacing,
                                                    perspectivePercent: perspective * 100)
        metrics.alignment = align
        if !snapshotsEnabled { metrics.minimumWindowSide = 40 }
        // `marginY` already keeps the column off the top and bottom edges.
        metrics.alignmentMargin = 0
        return metrics
    }

    var edge: StageStrip.Edge = .right
    var align: StripAlignment = .center
    /// Gap between the strip and the screen edge it sits on, in points.
    var marginX: CGFloat = 0
    /// Gap above and below the strip, in points.
    var marginY: CGFloat = 16
    /// Largest card height, in points.
    var size: CGFloat = Self.fullCardHeight
    /// Gap between cards, in points.
    var spacing: CGFloat = 16
    /// Fraction from 0 (flat) to 1 (full turn).
    var perspective: CGFloat = 1

    /// Card height at the default size: `StripMetrics.workspacePreview` makes the slot pitch
    /// 106 × 1.19 × scale plus the spacing.
    static let fullCardHeight: CGFloat = 106 * 1.19
    static let sizeRange: ClosedRange<CGFloat> = 32...(fullCardHeight * 1.4)
    static let spacingRange: ClosedRange<CGFloat> = 0...48
    var shrink: StripShrink = .down
    var animations = true
    var shadows = true
    var iconsFollowWindows = false
    var speed = 0.5
    var damping = 0.5
    /// 0 is half the default, 0.5 is the default, 1 is double, on a log scale.
    var physics: MotionPhysics {
        let base = MotionPhysics.balanced
        return MotionPhysics(mass: base.mass,
                             dampingRatio: base.dampingRatio * Self.scale(damping),
                             stiffness: base.stiffness * Self.scale(speed) * Self.scale(speed))
    }

    static func scale<T: BinaryFloatingPoint>(_ t: T) -> T {
        T(pow(2.0, 2 * Double(min(max(t, 0), 1)) - 1))
    }
    var snapshotsEnabled = true
    var snapshotInterval: TimeInterval = 3

    static let defaultText = """
    # AeroStrip — a stage strip on top of AeroSpace.
    # The file is reloaded as soon as it is saved.

    [strip]
    # Screen edge: "left" or "right". Leave room for the strip in AeroSpace (gaps.outer.left/right).
    edge = "right"
    # Where the column of cards sits: "center", "top" or "bottom".
    # "bottom" pins the column to the bottom; a new card drops in from above.
    # "top" pins the column to the top; a new card goes to the bottom of the column and rises from below.
    align = "center"
    # Gap between the strip and the screen edge it sits on, in points.
    margin-x = 0
    # Gap above and below the strip, in points. With "top" or "bottom" it is the gap between the column
    # and that screen edge.
    margin-y = 16
    # Height of the largest card, in points: 32…177.
    size = 126
    # Gap between cards, in points: 0…48.
    spacing = 16
    # Perspective (cards turned toward the screen center), 0…1: 0 is flat, 1 is the full turn.
    perspective = 1.0
    # Cards shrink along the strip: "down" toward the bottom of the screen, "up" toward the top, "off" keeps them all the same size.
    shrink = "down"
    # Shadows under windows, app icons and badges.
    shadows = true
    # Arrange up to four icons in the usual bottom corner to match the workspace's window layout.
    icons-follow-windows = false

    [physics]
    # Spring physics of the strip: the card drop and the cards shifting.
    # true animates the strip; false moves cards into place instantly.
    enabled = true
    # Every value is 0…1: 0 is half the default, 0.5 is the default, 1 is double.
    # Speed of the strip animations: how fast cards move and drop in.
    speed = 0.5
    # Damping. Lower values bounce more; 1 settles almost without overshoot.
    damping = 0.5

    [snapshots]
    # Set to false to skip capture and show window outlines with centered icons and Dock badges.
    enabled = true
    # Refresh visible cards every N seconds (minimum 0.5). Set to 0 for capture on entry only.
    interval = 3

    """

    static var url: URL {
        let base = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("aerostrip/aerostrip.toml")
    }

    /// Reads the file, creating it with the defaults if it is missing. Unknown keys and bad values are
    /// reported and ignored.
    static func load() -> AeroStripConfig {
        let url = Self.url
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? defaultText.write(to: url, atomically: true, encoding: .utf8)
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return AeroStripConfig() }
        return parse(text)
    }

    static func parse(_ text: String) -> AeroStripConfig {
        var config = AeroStripConfig()
        var section = ""
        for (number, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = stripComment(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { warn(number, "expected key = value"); continue }
            let key = section.isEmpty ? parts[0] : "\(section).\(parts[0])"
            let value = parts[1]
            let string = value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"") ? String(value.dropFirst().dropLast()) : nil
            let number_ = Double(value)
            let bool = value == "true" ? true : value == "false" ? false : nil
            switch key {
            case "strip.edge":
                switch string { case "left": config.edge = .left; case "right": config.edge = .right; default: warn(number, "edge: \"left\" or \"right\"") }
            case "strip.align":
                if let v = string.flatMap(StripAlignment.init(rawValue:)) { config.align = v } else { warn(number, "align: \"center\", \"top\" or \"bottom\"") }
            case "strip.margin-x":
                if let v = number_, v >= 0 { config.marginX = v } else { warn(number, "margin-x: a number from 0") }
            case "strip.margin-y":
                if let v = number_, v >= 0 { config.marginY = v } else { warn(number, "margin-y: a number from 0") }
            case "strip.size":
                if let v = number_ { config.size = min(max(v, sizeRange.lowerBound), sizeRange.upperBound) } else { warn(number, "size: a number 32…177") }
            case "strip.spacing":
                if let v = number_ { config.spacing = min(max(v, spacingRange.lowerBound), spacingRange.upperBound) } else { warn(number, "spacing: a number 0…48") }
            case "strip.perspective":
                if let v = number_ { config.perspective = min(max(v, 0), 1) } else { warn(number, "perspective: a number 0…1") }
            case "strip.shrink":
                if let v = string.flatMap(StripShrink.init(rawValue:)) { config.shrink = v } else { warn(number, "shrink: \"down\", \"up\" or \"off\"") }
            case "physics.enabled":
                if let v = bool { config.animations = v } else { warn(number, "enabled: true or false") }
            case "strip.shadows":
                if let v = bool { config.shadows = v } else { warn(number, "shadows: true or false") }
            case "strip.icons-follow-windows":
                if let v = bool { config.iconsFollowWindows = v } else { warn(number, "icons-follow-windows: true or false") }
            case "physics.speed":
                if let v = number_ { config.speed = min(max(v, 0), 1) } else { warn(number, "speed: a number 0…1") }
            case "physics.damping":
                if let v = number_ { config.damping = min(max(v, 0), 1) } else { warn(number, "damping: a number 0…1") }
            case "snapshots.enabled":
                if let v = bool { config.snapshotsEnabled = v } else { warn(number, "enabled: true or false") }
            case "snapshots.interval":
                if let v = number_, v.isFinite, v == 0 || v >= 0.5 { config.snapshotInterval = v }
                else { warn(number, "interval: 0 or a number from 0.5") }
            default:
                warn(number, "unknown key \(key)")
            }
        }
        return config
    }

    private static func stripComment(_ line: String) -> String {
        var inString = false
        for (i, c) in line.enumerated() {
            if c == "\"" { inString.toggle() }
            if c == "#", !inString { return String(line.prefix(i)) }
        }
        return line
    }

    private static func warn(_ index: Int, _ message: String) {
        Log.warn("config", "\(url.path):\(index + 1): \(message)")
    }
}

/// Calls back on the main queue whenever the config file is saved: written in place, or replaced by an editor
/// that writes a new file and renames it over the old one.
final class ConfigWatcher {
    private var directory: DispatchSourceFileSystemObject?
    private var file: DispatchSourceFileSystemObject?
    private var pending = false
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        directory = Self.source(AeroStripConfig.url.deletingLastPathComponent().path, [.write]) { [weak self] in self?.changed() }
        watchFile()
    }

    private func watchFile() {
        file?.cancel()
        file = Self.source(AeroStripConfig.url.path, [.write, .extend, .rename, .delete]) { [weak self] in self?.changed() }
    }

    private func changed() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.pending = false
            // A replaced file is a new inode: watch the new one.
            self.watchFile()
            self.onChange()
        }
    }

    private static func source(_ path: String, _ mask: DispatchSource.FileSystemEvent, handler: @escaping () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}

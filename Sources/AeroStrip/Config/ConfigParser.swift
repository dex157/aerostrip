import CoreGraphics
import StripCore

extension AeroStripConfig {
    struct Warning: Equatable {
        let line: Int
        let message: String
    }

    /// Reads the part of TOML the config uses. Unknown keys and bad values are reported and keep the default.
    static func parse(_ text: String) -> (config: AeroStripConfig, warnings: [Warning]) {
        var config = AeroStripConfig()
        var warnings: [Warning] = []
        var section = ""
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = strippingComment(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let problem = parts.count == 2
                ? config.set(section.isEmpty ? parts[0] : "\(section).\(parts[0])", to: ConfigValue(text: parts[1])) : "expected key = value"
            if let problem { warnings.append(Warning(line: index + 1, message: problem)) }
        }
        return (config, warnings)
    }

    /// Returns what is wrong with the key or the value, if anything.
    private mutating func set(_ key: String, to value: ConfigValue) -> String? {
        func store<T>(_ value: T?, in path: WritableKeyPath<Self, T>, _ expected: String) -> String? {
            guard let value else { return expected }
            self[keyPath: path] = value
            return nil
        }
        switch key {
        case "strip.edge": return store(value.option(), in: \.edge, "edge: \"left\" or \"right\"")
        case "strip.align": return store(value.option(), in: \.align, "align: \"center\", \"top\" or \"bottom\"")
        case "strip.margin-x": return store(value.number(from: 0), in: \.marginX, "margin-x: a number from 0")
        case "strip.margin-y": return store(value.number(from: 0), in: \.marginY, "margin-y: a number from 0")
        case "strip.size": return store(value.number(clampedTo: Self.sizeRange), in: \.size, "size: a number 32…177")
        case "strip.spacing": return store(value.number(clampedTo: Self.spacingRange), in: \.spacing, "spacing: a number 0…48")
        case "strip.perspective": return store(value.number(clampedTo: 0...1), in: \.perspective, "perspective: a number 0…1")
        case "strip.shrink": return store(value.option(), in: \.shrink, "shrink: \"down\", \"up\" or \"off\"")
        case "physics.enabled": return store(value.bool, in: \.animations, "enabled: true or false")
        case "physics.speed": return store(value.number(clampedTo: 0...1), in: \.speed, "speed: a number 0…1")
        case "physics.damping": return store(value.number(clampedTo: 0...1), in: \.damping, "damping: a number 0…1")
        case "snapshots.enabled": return store(value.bool, in: \.snapshotsEnabled, "enabled: true or false")
        case "snapshots.interval":
            let interval = value.number.flatMap { $0 == 0 || $0 >= 0.5 ? $0 : nil }
            return store(interval, in: \.snapshotInterval, "interval: 0 or a number from 0.5")
        default: return "unknown key \(key)"
        }
    }

    private static func strippingComment(_ line: String) -> String {
        var inString = false
        return String(line.prefix { character in
            if character == "\"" { inString.toggle() }
            return inString || character != "#"
        })
    }
}

/// The right side of `key = value`, read as the type its key needs.
private struct ConfigValue {
    let text: String

    var number: Double? { Double(text).flatMap { $0.isFinite ? $0 : nil } }
    var bool: Bool? { Bool(text) }

    func number(from minimum: Double) -> CGFloat? { number.flatMap { $0 >= minimum ? CGFloat($0) : nil } }

    func number<T: BinaryFloatingPoint>(clampedTo range: ClosedRange<T>) -> T? {
        number.map { min(max(T($0), range.lowerBound), range.upperBound) }
    }

    /// A quoted string that names a case.
    func option<T: RawRepresentable>() -> T? where T.RawValue == String {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return nil }
        return T(rawValue: String(text.dropFirst().dropLast()))
    }
}

import Foundation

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
        guard let option = ConfigOption.all.first(where: { $0.key == key }) else { return "unknown key \(key)" }
        return option.set(&self, value) ? nil : "\(option.name): \(option.expected)"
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
struct ConfigValue {
    let text: String

    var number: Double? { Double(text).flatMap { $0.isFinite ? $0 : nil } }
    var bool: Bool? { Bool(text) }
    /// The text inside quotes.
    var string: String? { text.count >= 2 && text.hasPrefix("\"") && text.hasSuffix("\"") ? String(text.dropFirst().dropLast()) : nil }
}

import CoreGraphics
import StripCore

/// An option of `aerostrip.toml`. The parser, its warnings and the file written on first launch all come from `all`.
struct ConfigOption {
    /// Section and name: `strip.size`.
    let key: String
    /// What the file says about the option above its value.
    let help: String
    /// The values it takes, for the file and for warnings.
    let expected: String
    /// The value as it is written in the file.
    let text: (AeroStripConfig) -> String
    /// Returns false and changes nothing when the value is not one of `expected`.
    let set: (inout AeroStripConfig, ConfigValue) -> Bool

    var section: Substring { key.prefix { $0 != "." } }
    var name: Substring { key.drop { $0 != "." }.dropFirst() }

    static let all: [ConfigOption] = [
        choice("strip.edge", \.edge, "Screen edge. Leave room for the strip in AeroSpace (gaps.outer.left/right)."),
        choice("strip.align", \.align, """
            Where the column of cards sits.
            "bottom" pins the column to the bottom; a new card drops in from above.
            "top" pins the column to the top; a new card goes to the bottom of the column and rises from below.
            """),
        number("strip.margin-x", \.marginX, "a number from 0", "Gap between the strip and the screen edge it sits on, in points.") {
            $0 >= 0 ? $0 : nil
        },
        number("strip.margin-y", \.marginY, "a number from 0", """
            Gap above and below the strip, in points. With "top" or "bottom" it is the gap between the column
            and that screen edge.
            """) { $0 >= 0 ? $0 : nil },
        number("strip.size", \.size, in: 32...177, "Height of the largest card, in points."),
        number("strip.spacing", \.spacing, in: 0...48, "Gap between cards, in points."),
        number("strip.perspective", \.perspective, in: 0...1,
               "Perspective (cards turned toward the screen center): 0 is flat, 1 is the full turn."),
        choice("strip.shrink", \.shrink, """
            Cards shrink along the strip: "down" toward the bottom of the screen, "up" toward the top, "off" keeps them all
            the same size.
            """),
        choice("strip.cards", \.cards, """
            What the cards show. "icons" fills each window with the color of its app and puts the icon in the middle.
            "snapshots" shows live window previews; macOS then asks for the Screen Recording permission and shows its
            recording indicator during captures. "blanks" shows gray windows instead of the previews and needs no permission.
            """),
        flag("physics.enabled", \.animations, """
            Spring physics of the strip: the card drop and the cards shifting.
            true animates the strip; false moves cards into place instantly.
            """),
        number("physics.speed", \.speed, in: 0...1, """
            Speed of the strip animations: how fast cards move and drop in.
            0 is half the default, 0.5 is the default, 1 is double.
            """),
        number("physics.damping", \.damping, in: 0...1, """
            Damping, on the same scale. Lower values bounce more; 1 settles almost without overshoot.
            """),
        flag("badges.enabled", \.badgesEnabled, """
            Set to true to show Dock badges on the app icons. AeroStrip then asks for the Accessibility permission until you
            give it. See "Permissions" in the README.
            """),
        number("snapshots.interval", \.snapshotInterval, "0 or a number from 0.5",
               "With cards = \"snapshots\", refresh visible cards every N seconds. Set to 0 for capture on entry only.") { $0 == 0 || $0 >= 0.5 ? $0 : nil },
    ]

    /// The file with every option at its default.
    static var defaultFile: String {
        let config = AeroStripConfig()
        var lines = ["# AeroStrip — a stage strip on top of AeroSpace.", "# The file is reloaded as soon as it is saved."]
        var section: Substring = ""
        for option in all {
            if option.section != section {
                section = option.section
                lines += ["", "[\(section)]"]
            }
            lines += option.help.split(separator: "\n").map { "# \($0)" }
            lines += ["# Value: \(option.expected).", "\(option.name) = \(option.text(config))"]
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension ConfigOption {
    private static func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ path: WritableKeyPath<AeroStripConfig, T>,
                                                                   _ help: String) -> ConfigOption where T.RawValue == String {
        let names = T.allCases.map { "\"\($0.rawValue)\"" }
        return option(key, path, names.dropLast().joined(separator: ", ") + " or " + names.last!, help,
                      text: { "\"\($0.rawValue)\"" }, read: { $0.string.flatMap(T.init) })
    }

    private static func flag(_ key: String, _ path: WritableKeyPath<AeroStripConfig, Bool>, _ help: String) -> ConfigOption {
        option(key, path, "true or false", help, text: { "\($0)" }, read: \.bool)
    }

    /// A number outside `range` is moved to its nearest end.
    private static func number<T: BinaryFloatingPoint>(_ key: String, _ path: WritableKeyPath<AeroStripConfig, T>,
                                                       in range: ClosedRange<Double>, _ help: String) -> ConfigOption {
        number(key, path, "a number \(number(range.lowerBound))…\(number(range.upperBound))", help) {
            min(max($0, range.lowerBound), range.upperBound)
        }
    }

    private static func number<T: BinaryFloatingPoint>(_ key: String, _ path: WritableKeyPath<AeroStripConfig, T>, _ expected: String,
                                                       _ help: String, accept: @escaping (Double) -> Double?) -> ConfigOption {
        option(key, path, expected, help, text: { number(Double($0)) }, read: { $0.number.flatMap(accept).map { T($0) } })
    }

    private static func number(_ value: Double) -> String { value == value.rounded() ? "\(Int(value))" : "\(value)" }

    private static func option<T>(_ key: String, _ path: WritableKeyPath<AeroStripConfig, T>, _ expected: String, _ help: String,
                                  text: @escaping (T) -> String, read: @escaping (ConfigValue) -> T?) -> ConfigOption {
        ConfigOption(key: key, help: help, expected: expected, text: { text($0[keyPath: path]) }, set: { config, value in
            guard let value = read(value) else { return false }
            config[keyPath: path] = value
            return true
        })
    }
}

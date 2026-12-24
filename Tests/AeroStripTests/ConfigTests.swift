import Foundation
import Testing
@testable import AeroStrip

struct ConfigTests {
    @Test func cardHeightCanGoDownTo32Points() {
        #expect(AeroStripConfig.parse("[strip]\nsize = 20").config.size == 32)
        #expect(AeroStripConfig.parse("[strip]\nsize = 32").config.size == 32)
        #expect(AeroStripConfig.parse("[strip]\nsize = 48").config.size == 48)
        #expect(AeroStripConfig.parse("[strip]\nsize = 76").config.size == 76)
    }

    @Test func intervalCanDisablePeriodicCapture() {
        #expect(AeroStripConfig.parse("[snapshots]\ninterval = 0").config.snapshotInterval == 0)
        #expect(AeroStripConfig.parse("[snapshots]\ninterval = 5").config.snapshotInterval == 5)
    }

    @Test func onlySnapshotCardsCapturePeriodically() {
        let untimed = AeroStripConfig.parse("[strip]\ncards = \"snapshots\"\n[snapshots]\ninterval = 0").config
        #expect(untimed.cards == .snapshots && !untimed.capturesPeriodically)
        for kind in CardKind.allCases {
            let config = AeroStripConfig.parse("[strip]\ncards = \"\(kind.rawValue)\"\n[snapshots]\ninterval = 5").config
            #expect(config.cards == kind && config.snapshotInterval == 5)
            #expect(config.capturesPeriodically == (kind == .snapshots))
            // Only an icon in the middle of a window needs room.
            #expect((config.metrics.minimumWindowSide > 0) == (kind == .icons))
        }
    }

    @Test func defaultFileKeepsTheDefaults() {
        let (config, warnings) = AeroStripConfig.parse(ConfigOption.defaultFile)
        #expect(config == AeroStripConfig())
        #expect(warnings.isEmpty)
        // Both need a permission.
        #expect(!config.badgesEnabled && config.cards != .snapshots)
    }

    /// The defaults of two options could be swapped, or two keys could set the same property.
    @Test func everyOptionSetsItsOwnValue() {
        let others = ["strip.edge": "\"left\"", "strip.align": "\"top\"", "strip.margin-x": "1", "strip.margin-y": "2", "strip.size": "33",
                      "strip.spacing": "4", "strip.perspective": "0.25", "strip.shrink": "\"off\"", "strip.cards": "\"blanks\"",
                      "physics.enabled": "false", "physics.speed": "0.75", "physics.damping": "0.125", "badges.enabled": "true",
                      "snapshots.interval": "7"]
        for option in ConfigOption.all {
            let (config, warnings) = AeroStripConfig.parse("\(option.key) = \(others[option.key] ?? "?")")
            #expect(warnings.isEmpty, "\(option.key)")
            for other in ConfigOption.all {
                #expect(other.text(config) == (other.key == option.key ? others[other.key] : other.text(AeroStripConfig())))
            }
        }
    }

    @Test func readmeListsEveryOptionWithItsDefault() throws {
        let readme = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../README.md").standardized
        let rows = try String(contentsOf: readme, encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("|") }
        for option in ConfigOption.all {
            let row = rows.first { $0.contains("`\(option.key)`") }
            #expect(row?.contains("`\(option.text(AeroStripConfig()))`") == true, "\(option.key)")
        }
    }

    @Test func warningsNameTheValuesAnOptionTakes() {
        let text = "[strip]\nalign = \"middle\"\nsize = big\n[snapshots]\ninterval = 0.1"
        #expect(AeroStripConfig.parse(text).warnings.map(\.message)
            == ["align: \"center\", \"top\" or \"bottom\"", "size: a number 32…177", "interval: 0 or a number from 0.5"])
    }

    @Test func badConfigLinesAreReportedAndKeepTheDefaults() {
        let text = """
        [strip]
        edge = left
        align = "top" # the newest card is at the bottom
        margin-x = -1
        colour = "red"
        nonsense
        """
        let (config, warnings) = AeroStripConfig.parse(text)
        #expect(config == { var config = AeroStripConfig(); config.align = .top; return config }())
        #expect(warnings.map(\.line) == [2, 4, 5, 6])
    }
}

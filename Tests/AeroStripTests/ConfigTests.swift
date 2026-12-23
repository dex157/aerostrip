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

    @Test func snapshotsCanBeDisabledIndependentlyOfTheTimer() {
        let untimed = AeroStripConfig.parse("[snapshots]\nenabled = true\ninterval = 0").config
        #expect(untimed.snapshotsEnabled && !untimed.capturesPeriodically)
        let config = AeroStripConfig.parse("[snapshots]\nenabled = false\ninterval = 5").config
        #expect(!config.snapshotsEnabled && !config.capturesPeriodically)
        #expect(config.metrics.minimumWindowSide > 0)
        let timed = AeroStripConfig.parse("[snapshots]\nenabled = true").config
        #expect(timed.metrics.minimumWindowSide == 0 && timed.capturesPeriodically)
        #expect(config.snapshotInterval == 5)
        #expect(config.animations)
    }

    @Test func defaultFileMatchesBuiltInDefaultsWithSnapshotsOff() {
        #expect(!AeroStripConfig().snapshotsEnabled)
        let config = AeroStripConfig.parse(AeroStripConfig.defaultText).config
        #expect(!config.snapshotsEnabled)
        #expect(config.snapshotInterval == AeroStripConfig().snapshotInterval)
        #expect(AeroStripConfig.parse(AeroStripConfig.defaultText).warnings.isEmpty)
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

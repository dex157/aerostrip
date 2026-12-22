import Testing
@testable import AeroStrip

struct LaunchCheckTests {
    @Test func launchReportsWhatIsMissing() {
        #expect(LaunchCheck.problem(isInstalled: false, isResponding: { true }) == .notInstalled)
        #expect(LaunchCheck.problem(isInstalled: true, isResponding: { false }) == .notResponding)
        #expect(LaunchCheck.problem(isInstalled: true, isResponding: { true }) == nil)
    }
}

import Testing
@testable import AeroStrip

struct DockBadgeTests {
    @Test
    func readsTheLabelOfEveryAppThatHasOne() {
        let output = """
            "LSASN"=ASN:0x0-0x5b05b:
            "pid"=10
            "StatusLabel"={ "label"="3" }
            "pid"=11
            "StatusLabel"={ "label"="" }
            "pid"=12
            "StatusLabel"={ "label"=kCFNULL }
            "pid"=13
            "pid"=14
            "StatusLabel"={ "label"="•" }
            """
        #expect(badgeLabels(inAppInfo: output) == [10: "3", 14: "•"])
    }

    @Test
    func outputWithoutAppsIsAFailure() {
        #expect(badgeLabels(inAppInfo: "") == nil)
        #expect(badgeLabels(inAppInfo: "\"pid\"=10") == [:])
    }
}

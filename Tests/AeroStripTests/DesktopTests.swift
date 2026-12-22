import CoreGraphics
import StripCore
import Testing
@testable import AeroStrip

struct DesktopTests {
    @Test func onlyNativeFullScreenOnTheStripDisplayCounts() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        func shows(_ layout: AeroLayout, at bounds: CGRect, onScreen: Bool = true) -> Bool {
            showsNativeFullScreen(on: screen, windows: [AeroWindow(id: 1, workspace: "A", layout: layout, pid: 1)],
                                  entries: [DesktopWindowEntry(id: 1, boundsAX: bounds, isOnScreen: onScreen)])
        }
        #expect(shows(.nativeFullScreen, at: screen))
        #expect(!shows(.nativeFullScreen, at: screen, onScreen: false))
        #expect(!shows(.nativeFullScreen, at: screen.offsetBy(dx: screen.width, dy: 0)))
        #expect(!shows(.tiles(.horizontal), at: screen))
    }
}

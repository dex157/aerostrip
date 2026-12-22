import CoreGraphics
import StripCore
import Testing

struct WindowIconGroupsTests {
    private let frame = CGRect(x: 0, y: 0, width: 800, height: 600)

    @Test func onlyOverlappingWindowsShareCenteredIcons() {
        let top = frame.offsetBy(dx: 0, dy: -610)
        let right = frame.offsetBy(dx: 800, dy: 0)
        #expect(windowIconGroups([frame, right, top]) == [[0], [1], [2]])
        #expect(windowIconGroups([top, frame, frame.offsetBy(dx: 0, dy: 30), frame.offsetBy(dx: 0, dy: 60)]) == [[0], [1, 2, 3]])
        #expect(windowIconGroups([frame, frame.offsetBy(dx: 30, dy: 0), right, right]) == [[0, 1], [2, 3]])
        #expect(windowIconGroups(Array(repeating: frame, count: 5)) == [[0, 1, 2, 3, 4]])
    }
}

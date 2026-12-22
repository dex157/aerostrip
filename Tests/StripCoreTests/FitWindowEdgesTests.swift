import CoreGraphics
import StripCore
import Testing

struct FitWindowEdgesTests {
    @Test func narrowIconTilesBorrowSpaceWithoutBreakingRowsOrAccordions() {
        let stacked: [ClosedRange<CGFloat>] = [0...7, 9...120, 11...120, 0...120]
        #expect(fitWindowEdges(stacked, minimum: 40) == [0...40, 42...120, 44...120, 0...120])
        #expect(fitWindowEdges([0...111, 113...120], minimum: 40) == [0...78, 80...120])
        #expect(fitWindowEdges([0...10, 10...25, 25...90], minimum: 40) == [0...30, 30...60, 60...90])
        #expect(fitWindowEdges([0...49, 51...120], minimum: 40) == [0...49, 51...120])
        #expect(fitWindowEdges(stacked, minimum: 0) == stacked)
    }
}

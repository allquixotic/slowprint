import Foundation
import Testing
@testable import SlowprintCore

@Suite("Pacing planner")
struct PacingPlannerTests {
    @Test
    func simplexUsesOnePagePerSheetAndNoTrailingDelay() throws {
        let delay = try PacingDelay(seconds: 60)
        let plan = try PacingPlanner.plan(
            pageCount: 3,
            duplex: .simplex,
            basis: .sheet,
            delay: delay
        )

        #expect(plan.map(\.pages) == [
            [PageIndex(zeroBased: 0)],
            [PageIndex(zeroBased: 1)],
            [PageIndex(zeroBased: 2)],
        ])
        #expect(plan.map(\.delayAfter.milliseconds) == [60_000, 60_000, 0])
    }

    @Test
    func duplexGroupsConsecutivePages() throws {
        let plan = try PacingPlanner.plan(
            pageCount: 4,
            duplex: .longEdge,
            basis: .sheet,
            delay: try PacingDelay(seconds: 12)
        )
        #expect(plan.map(\.pages) == [
            [PageIndex(zeroBased: 0), PageIndex(zeroBased: 1)],
            [PageIndex(zeroBased: 2), PageIndex(zeroBased: 3)],
        ])
        #expect(plan.map(\.delayAfter.milliseconds) == [12_000, 0])
    }

    @Test
    func oddDuplexLeavesOneFinalPage() throws {
        let plan = try PacingPlanner.plan(
            pageCount: 5,
            duplex: .shortEdge,
            basis: .sheet,
            delay: try PacingDelay(seconds: 5)
        )
        #expect(plan.map(\.pages.count) == [2, 2, 1])
        #expect(plan.last?.pages == [PageIndex(zeroBased: 4)])
        #expect(plan.last?.delayAfter == .zero)
    }

    @Test
    func impressionBasisChargesPerPrintedSide() throws {
        let plan = try PacingPlanner.plan(
            pageCount: 5,
            duplex: .longEdge,
            basis: .impression,
            delay: try PacingDelay(seconds: 7.5)
        )
        #expect(plan.map(\.delayAfter.milliseconds) == [15_000, 15_000, 0])
    }

    @Test
    func zeroDelayRemainsZero() throws {
        let plan = try PacingPlanner.plan(
            pageCount: 2,
            duplex: .simplex,
            basis: .impression,
            delay: .zero
        )
        #expect(plan.allSatisfy { $0.delayAfter == .zero })
    }

    @Test(arguments: [0, -1])
    func rejectsNonpositivePageCount(_ count: Int) throws {
        #expect(throws: SlowprintCoreError.invalidPageCount(count)) {
            try PacingPlanner.plan(
                pageCount: count,
                duplex: .simplex,
                basis: .sheet,
                delay: .zero
            )
        }
    }

    @Test
    func delayRangeIsValidated() {
        #expect(throws: SlowprintCoreError.self) {
            try PacingDelay(milliseconds: -1)
        }
        #expect(throws: SlowprintCoreError.self) {
            try PacingDelay(milliseconds: 86_400_001)
        }
    }

    @Test
    func oneHourImpressionUnitCanDoubleForDuplex() throws {
        let plan = try PacingPlanner.plan(
            pageCount: 4,
            duplex: .longEdge,
            basis: .impression,
            delay: try PacingDelay(seconds: 3_600)
        )
        #expect(plan.first?.delayAfter.milliseconds == 7_200_000)
    }
}

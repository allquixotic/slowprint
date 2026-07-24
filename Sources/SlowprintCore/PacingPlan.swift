import Foundation

public struct PageIndex: Codable, Comparable, Hashable, Sendable {
    public let zeroBased: Int

    public init(zeroBased: Int) {
        precondition(zeroBased >= 0)
        self.zeroBased = zeroBased
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.zeroBased < rhs.zeroBased
    }
}

public struct SheetPlan: Codable, Equatable, Identifiable, Sendable {
    public let id: Int
    public let pages: [PageIndex]
    public let delayAfter: PacingDelay

    public init(id: Int, pages: [PageIndex], delayAfter: PacingDelay) {
        self.id = id
        self.pages = pages
        self.delayAfter = delayAfter
    }
}

public enum PacingPlanner {
    public static func plan(
        pageCount: Int,
        duplex: DuplexMode,
        basis: PauseBasis,
        delay: PacingDelay
    ) throws -> [SheetPlan] {
        guard pageCount > 0 else {
            throw SlowprintCoreError.invalidPageCount(pageCount)
        }

        let pagesPerSheet = duplex.isDuplex ? 2 : 1
        var sheets: [SheetPlan] = []
        sheets.reserveCapacity((pageCount + pagesPerSheet - 1) / pagesPerSheet)

        var start = 0
        while start < pageCount {
            let end = min(start + pagesPerSheet, pageCount)
            let pages = (start ..< end).map(PageIndex.init(zeroBased:))
            let isFinal = end == pageCount
            let delayUnits = basis == .impression ? pages.count : 1
            let delayAfter = isFinal ? .zero : try delay.multiplied(by: delayUnits)
            sheets.append(
                SheetPlan(id: sheets.count, pages: pages, delayAfter: delayAfter)
            )
            start = end
        }
        return sheets
    }
}

public protocol PacingSleeping: Sendable {
    func sleep(for duration: Duration) async throws
}

public struct SystemPacingSleeper: PacingSleeping {
    private let clock = ContinuousClock()

    public init() {}

    public func sleep(for duration: Duration) async throws {
        try await clock.sleep(for: duration)
    }
}

import Foundation

public struct PrinterDescriptor: Codable, Hashable, Identifiable, Sendable {
    public let id: PrinterID
    public let name: String
    public let displayName: String
    public let uri: String?
    public let makeAndModel: String?
    public let isDefault: Bool

    public init(
        id: PrinterID,
        name: String,
        displayName: String,
        uri: String? = nil,
        makeAndModel: String? = nil,
        isDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.uri = uri
        self.makeAndModel = makeAndModel
        self.isDefault = isDefault
    }

    public var identifiesSlowprint: Bool {
        [id.rawValue, name, displayName, uri ?? "", makeAndModel ?? ""]
            .contains { value in
                value.localizedCaseInsensitiveContains("slowprint")
            }
    }
}

public enum DestinationCatalog {
    public static func eligible(
        from printers: [PrinterDescriptor]
    ) -> [PrinterDescriptor] {
        printers
            .filter { !$0.identifiesSlowprint }
            .sorted {
                if $0.isDefault != $1.isDefault { return $0.isDefault }
                return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
    }
}

public enum DuplexMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case simplex = "one-sided"
    case longEdge = "two-sided-long-edge"
    case shortEdge = "two-sided-short-edge"

    public var id: String { rawValue }
    public var isDuplex: Bool { self != .simplex }

    public var label: String {
        switch self {
        case .simplex: "Off (one-sided)"
        case .longEdge: "On (long-edge)"
        case .shortEdge: "On (short-edge)"
        }
    }
}

public enum PauseBasis: String, CaseIterable, Codable, Identifiable, Sendable {
    case sheet
    case impression

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .sheet: "Per physical sheet"
        case .impression: "Per printed side"
        }
    }
}

public struct PacingDelay: Codable, Comparable, Hashable, Sendable {
    // Configuration UI caps one unit at one hour. Effective impression pacing
    // can multiply that unit, so value type allows up to one day.
    public static let allowedRange: ClosedRange<Int64> = 0 ... 86_400_000

    public let milliseconds: Int64

    public init(milliseconds: Int64) throws {
        guard Self.allowedRange.contains(milliseconds) else {
            throw SlowprintCoreError.invalidDelay(milliseconds)
        }
        self.milliseconds = milliseconds
    }

    public init(seconds: Double) throws {
        guard seconds.isFinite else {
            throw SlowprintCoreError.invalidDelay(Int64.max)
        }
        try self.init(milliseconds: Int64((seconds * 1_000).rounded()))
    }

    public static let sixtySeconds = PacingDelay(uncheckedMilliseconds: 60_000)
    public static let zero = PacingDelay(uncheckedMilliseconds: 0)

    public var seconds: Double { Double(milliseconds) / 1_000 }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.milliseconds < rhs.milliseconds
    }

    public func multiplied(by count: Int) throws -> Self {
        let (result, overflow) = milliseconds.multipliedReportingOverflow(by: Int64(count))
        guard !overflow else { throw SlowprintCoreError.delayOverflow }
        return try Self(milliseconds: result)
    }

    public var duration: Duration {
        .milliseconds(milliseconds)
    }

    private init(uncheckedMilliseconds: Int64) {
        self.milliseconds = uncheckedMilliseconds
    }
}

public enum SlowprintCoreError: Error, Equatable, LocalizedError, Sendable {
    case invalidDelay(Int64)
    case delayOverflow
    case invalidPageCount(Int)
    case unavailableDestination(PrinterID)
    case unsupportedSetting(PrinterSettingID, String)
    case payloadAlreadyCleaned
    case payloadCreationFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidDelay(value):
            "Delay \(value) ms is outside 0...86,400,000 ms."
        case .delayOverflow:
            "Calculated pacing delay overflowed."
        case let .invalidPageCount(count):
            "Page count must be positive; received \(count)."
        case let .unavailableDestination(id):
            "Destination \(id.rawValue) is no longer available."
        case let .unsupportedSetting(id, value):
            "Destination does not support \(id.rawValue)=\(value)."
        case .payloadAlreadyCleaned:
            "Source payload has already been cleaned up."
        case let .payloadCreationFailed(message):
            "Could not create source payload: \(message)"
        }
    }
}

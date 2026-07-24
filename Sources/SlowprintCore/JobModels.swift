import Foundation

public struct IncomingPrintJob: Sendable {
    public let id: SourceJobID
    public let title: String
    public let owner: String?
    public let payload: SourcePayload
    public let receivedAt: Date

    public init(
        id: SourceJobID = .random(),
        title: String,
        owner: String? = nil,
        payload: SourcePayload,
        receivedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.owner = owner
        self.payload = payload
        self.receivedAt = receivedAt
    }
}

public enum SourceJobState: Codable, Equatable, Sendable {
    case queued
    case validating
    case slicing(completedSheets: Int, totalSheets: Int)
    case submitting(sheet: Int, totalSheets: Int)
    case waitingForPrinter(sheet: Int, totalSheets: Int)
    case cooling(sheet: Int, totalSheets: Int, milliseconds: Int64)
    case completed
    case cancelled
    case failed(message: String)
}

public struct SourceJobSnapshot: Codable, Identifiable, Sendable {
    public let id: SourceJobID
    public let title: String
    public let state: SourceJobState
    public let receivedAt: Date

    public init(
        id: SourceJobID,
        title: String,
        state: SourceJobState,
        receivedAt: Date
    ) {
        self.id = id
        self.title = title
        self.state = state
        self.receivedAt = receivedAt
    }
}

public enum DestinationJobState: Int, Codable, Sendable {
    case pending = 3
    case held = 4
    case processing = 5
    case stopped = 6
    case cancelled = 7
    case aborted = 8
    case completed = 9
    case unknown = -1

    public var isTerminal: Bool {
        switch self {
        case .cancelled, .aborted, .completed: true
        default: false
        }
    }
}

public struct DestinationPrintOptions: Equatable, Sendable {
    public let duplex: DuplexMode
    public let valuesByWireName: [String: String]

    public init(
        duplex: DuplexMode,
        valuesByWireName: [String: String]
    ) {
        self.duplex = duplex
        self.valuesByWireName = valuesByWireName
    }
}

public protocol PrinterCataloging: Sendable {
    func printers() async throws -> [PrinterDescriptor]
}

public protocol PrinterCapabilityProviding: Sendable {
    func capabilities(for printer: PrinterDescriptor) async throws -> RawPrinterCapabilities
}

public protocol DestinationPrinting: Sendable {
    func submit(
        pdf: borrowing Data,
        title: String,
        to printer: PrinterDescriptor,
        options: DestinationPrintOptions
    ) async throws -> DestinationJobID

    func state(
        of job: DestinationJobID,
        on printer: PrinterDescriptor
    ) async throws -> DestinationJobState

    func cancel(
        job: DestinationJobID,
        on printer: PrinterDescriptor
    ) async throws
}

public protocol PDFSlicing: Sendable {
    func pageCount(in payload: PayloadSnapshot) async throws -> Int
    func slice(
        payload: PayloadSnapshot,
        pages: [PageIndex]
    ) async throws -> Data
}

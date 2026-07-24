import Foundation
import SlowprintCore

public struct IPPJobRecord: Identifiable, Sendable {
    public let id: Int32
    public let sourceJobID: SourceJobID
    public let title: String
    public let owner: String?
    public let createdAt: Date
    public var state: SourceJobState

    public init(
        id: Int32,
        sourceJobID: SourceJobID,
        title: String,
        owner: String?,
        createdAt: Date = .now,
        state: SourceJobState = .queued
    ) {
        self.id = id
        self.sourceJobID = sourceJobID
        self.title = title
        self.owner = owner
        self.createdAt = createdAt
        self.state = state
    }

    public var ippState: Int32 {
        switch state {
        case .queued, .validating: 3
        case .slicing, .submitting, .waitingForPrinter, .cooling: 5
        case .completed: 9
        case .cancelled: 7
        case .failed: 8
        }
    }

    public var stateReason: String {
        switch state {
        case .queued: "job-incoming"
        case .validating: "job-data-insufficient"
        case .slicing: "job-transforming"
        case .submitting, .waitingForPrinter: "job-printing"
        case .cooling: "job-hold-until-specified"
        case .completed: "job-completed-successfully"
        case .cancelled: "job-canceled-by-user"
        case .failed: "aborted-by-system"
        }
    }
}

public actor IPPJobRegistry {
    private var records: [Int32: IPPJobRecord] = [:]
    private var idBySource: [SourceJobID: Int32] = [:]
    private var nextID: Int32 = 1
    private let retainedJobLimit: Int

    public init(retainedJobLimit: Int = 100) {
        self.retainedJobLimit = max(retainedJobLimit, 10)
    }

    public func create(
        sourceJobID: SourceJobID,
        title: String,
        owner: String?
    ) -> IPPJobRecord {
        let id = nextID
        nextID = nextID == Int32.max ? 1 : nextID + 1
        let record = IPPJobRecord(
            id: id,
            sourceJobID: sourceJobID,
            title: title,
            owner: owner
        )
        records[id] = record
        idBySource[sourceJobID] = id
        trimTerminalRecords()
        return record
    }

    public func record(id: Int32) -> IPPJobRecord? {
        records[id]
    }

    public func all() -> [IPPJobRecord] {
        records.values.sorted { $0.id < $1.id }
    }

    public func update(
        sourceJobID: SourceJobID,
        state: SourceJobState
    ) {
        guard let id = idBySource[sourceJobID], var record = records[id] else { return }
        record.state = state
        records[id] = record
    }

    private func trimTerminalRecords() {
        guard records.count > retainedJobLimit else { return }
        let terminalIDs = records.values
            .filter { $0.ippState >= 7 }
            .sorted { $0.createdAt < $1.createdAt }
            .map(\.id)
        for id in terminalIDs.prefix(records.count - retainedJobLimit) {
            if let removed = records.removeValue(forKey: id) {
                idBySource.removeValue(forKey: removed.sourceJobID)
            }
        }
    }
}

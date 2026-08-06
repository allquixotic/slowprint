import Foundation
import SlowprintCore

public struct CUPSDestinationPrinter: DestinationPrinting {
    public init() {}

    public func submit(
        pdf: consuming Data,
        title: String,
        to printer: PrinterDescriptor,
        options: DestinationPrintOptions
    ) async throws -> DestinationJobID {
        let ownedPDF = pdf
        return try await Task.detached(priority: .utility) {
            var wireOptions = options.valuesByWireName
            wireOptions["sides"] = options.duplex.rawValue
            let sortedOptions = wireOptions
                .sorted { $0.key < $1.key }
                .map { (name: $0.key, value: $0.value) }
            let jobID = try CUPSBridge.submitPDF(
                printerIdentifier: printer.id.rawValue,
                title: title,
                pdf: ownedPDF,
                options: sortedOptions
            )
            return DestinationJobID(rawValue: String(jobID))
        }.value
    }

    public func state(
        of job: DestinationJobID,
        on printer: PrinterDescriptor
    ) async throws -> DestinationJobState {
        guard let jobID = Int32(job.rawValue) else {
            throw CUPSError.invalidJobID(job.rawValue)
        }
        return try await Task.detached(priority: .utility) {
            let rawState = try CUPSBridge.jobState(
                printerIdentifier: printer.id.rawValue,
                jobID: jobID
            )
            return DestinationJobState(rawValue: rawState) ?? .unknown
        }.value
    }

    public func cancel(
        job: DestinationJobID,
        on printer: PrinterDescriptor
    ) async throws {
        guard let jobID = Int32(job.rawValue) else {
            throw CUPSError.invalidJobID(job.rawValue)
        }
        try await Task.detached(priority: .utility) {
            try CUPSBridge.cancelJob(
                printerIdentifier: printer.id.rawValue,
                jobID: jobID
            )
        }.value
    }
}

public enum SlowprintCUPSModule: Sendable {
    public static var runtimeVersion: String {
        CUPSBridge.runtimeVersion
    }
}

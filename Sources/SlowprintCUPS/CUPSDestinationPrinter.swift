import CCUPSBridge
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
            try Self.submitSynchronously(
                pdf: ownedPDF,
                title: title,
                printer: printer,
                options: options
            )
        }.value
    }

    public func state(
        of job: DestinationJobID,
        on printer: PrinterDescriptor
    ) async throws -> DestinationJobState {
        try await Task.detached(priority: .utility) {
            try Self.stateSynchronously(of: job, on: printer)
        }.value
    }

    public func cancel(
        job: DestinationJobID,
        on printer: PrinterDescriptor
    ) async throws {
        try await Task.detached(priority: .utility) {
            try Self.cancelSynchronously(job: job, on: printer)
        }.value
    }

    private static func submitSynchronously(
        pdf: Data,
        title: String,
        printer: PrinterDescriptor,
        options: DestinationPrintOptions
    ) throws -> DestinationJobID {
        var wireOptions = options.valuesByWireName
        wireOptions["sides"] = options.duplex.rawValue
        let sortedOptions = wireOptions.sorted { $0.key < $1.key }
        let names = OwnedCStringArray(sortedOptions.map(\.key))
        let values = OwnedCStringArray(sortedOptions.map(\.value))
        var jobID: Int32 = 0
        var errorPointer: UnsafeMutablePointer<CChar>?
        defer { sp_free_error(errorPointer) }

        let result = try pdf.withUnsafeBytes { rawBuffer -> Int32 in
            guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                throw CUPSError.operation("Child PDF is empty.")
            }
            return printer.id.rawValue.withCString { printerID in
                title.withCString { titlePointer in
                    names.pointers.withUnsafeBufferPointer { nameBuffer in
                        values.pointers.withUnsafeBufferPointer { valueBuffer in
                            sp_submit_pdf(
                                printerID,
                                titlePointer,
                                bytes,
                                rawBuffer.count,
                                nameBuffer.baseAddress,
                                valueBuffer.baseAddress,
                                nameBuffer.count,
                                &jobID,
                                &errorPointer
                            )
                        }
                    }
                }
            }
        }
        guard result != 0 else {
            throw CUPSBridgeSupport.bridgeError(errorPointer)
        }
        return DestinationJobID(rawValue: String(jobID))
    }

    private static func stateSynchronously(
        of job: DestinationJobID,
        on printer: PrinterDescriptor
    ) throws -> DestinationJobState {
        guard let jobID = Int32(job.rawValue) else {
            throw CUPSError.invalidJobID(job.rawValue)
        }
        var rawState: Int32 = -1
        var errorPointer: UnsafeMutablePointer<CChar>?
        defer { sp_free_error(errorPointer) }
        let result = printer.id.rawValue.withCString { printerID in
            sp_job_state(printerID, jobID, &rawState, &errorPointer)
        }
        guard result != 0 else {
            throw CUPSBridgeSupport.bridgeError(errorPointer)
        }
        return DestinationJobState(rawValue: Int(rawState)) ?? .unknown
    }

    private static func cancelSynchronously(
        job: DestinationJobID,
        on printer: PrinterDescriptor
    ) throws {
        guard let jobID = Int32(job.rawValue) else {
            throw CUPSError.invalidJobID(job.rawValue)
        }
        var errorPointer: UnsafeMutablePointer<CChar>?
        defer { sp_free_error(errorPointer) }
        let result = printer.id.rawValue.withCString { printerID in
            sp_cancel_job(printerID, jobID, &errorPointer)
        }
        guard result != 0 else {
            throw CUPSBridgeSupport.bridgeError(errorPointer)
        }
    }
}

public enum SlowprintCUPSModule: Sendable {
    public static var runtimeVersion: String {
        CUPSBridgeSupport.runtimeVersion
    }
}

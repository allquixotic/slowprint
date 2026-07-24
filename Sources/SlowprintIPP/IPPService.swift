import Foundation
import SlowprintCore

public struct IPPPrintSubmission: Sendable {
    public let title: String
    public let owner: String?
    public let document: Data
    public let attributes: [IPPAttributeGroup]

    public init(
        title: String,
        owner: String?,
        document: Data,
        attributes: [IPPAttributeGroup]
    ) {
        self.title = title
        self.owner = owner
        self.document = document
        self.attributes = attributes
    }
}

public protocol IPPServiceDelegate: Sendable {
    func accept(
        _ submission: IPPPrintSubmission,
        sourceJobID: SourceJobID
    ) async throws
    func cancel(sourceJobID: SourceJobID) async throws
}

public enum IPPServiceError: Error, LocalizedError, Sendable {
    case invalidRequest(String)
    case unsupportedDocumentFormat(String)
    case jobNotFound(Int32)

    public var errorDescription: String? {
        switch self {
        case let .invalidRequest(message): message
        case let .unsupportedDocumentFormat(format):
            "Document format \(format) is not supported."
        case let .jobNotFound(id): "IPP job \(id) was not found."
        }
    }
}

public actor IPPPrinterService {
    public let registry: IPPJobRegistry
    private let delegate: any IPPServiceDelegate
    private let serviceName: String
    private let serviceUUID: UUID
    private var printerURI: String

    public init(
        serviceName: String,
        serviceUUID: UUID = UUID(),
        printerURI: String = "ipp://localhost/ipp/print",
        registry: IPPJobRegistry = IPPJobRegistry(),
        delegate: any IPPServiceDelegate
    ) {
        self.serviceName = serviceName
        self.serviceUUID = serviceUUID
        self.printerURI = printerURI
        self.registry = registry
        self.delegate = delegate
    }

    public func setPrinterURI(_ uri: String) {
        printerURI = uri
    }

    public func handle(_ request: IPPMessage) async -> IPPMessage {
        guard let operation = IPPOperation(rawValue: request.code) else {
            return response(
                to: request,
                status: .serverErrorOperationNotSupported,
                statusMessage: "Operation 0x\(String(request.code, radix: 16)) is not supported."
            )
        }

        do {
            switch operation {
            case .getPrinterAttributes:
                return await printerAttributesResponse(to: request)
            case .validateJob:
                try validatePrintAttributes(request)
                return response(to: request, status: .successfulOK)
            case .printJob:
                return try await printJob(request)
            case .getJobAttributes:
                return try await jobAttributesResponse(to: request)
            case .getJobs:
                return await jobsResponse(to: request)
            case .cancelJob:
                return try await cancelJob(request)
            case .identifyPrinter:
                return response(to: request, status: .successfulOK)
            }
        } catch let error as IPPServiceError {
            let status: IPPStatus
            switch error {
            case .unsupportedDocumentFormat:
                status = .clientErrorDocumentFormatNotSupported
            case .jobNotFound:
                status = .clientErrorNotFound
            case .invalidRequest:
                status = .clientErrorBadRequest
            }
            return response(
                to: request,
                status: status,
                statusMessage: error.localizedDescription
            )
        } catch {
            return response(
                to: request,
                status: .serverErrorInternalError,
                statusMessage: error.localizedDescription
            )
        }
    }

    private func printJob(_ request: IPPMessage) async throws -> IPPMessage {
        try validatePrintRequest(request)
        let title = request.attribute(named: "job-name")?.firstString ?? "Untitled"
        let owner = request.attribute(named: "requesting-user-name")?.firstString
        let sourceID = SourceJobID.random()
        let record = await registry.create(
            sourceJobID: sourceID,
            title: title,
            owner: owner
        )
        do {
            try await delegate.accept(
                IPPPrintSubmission(
                    title: title,
                    owner: owner,
                    document: request.document,
                    attributes: request.groups
                ),
                sourceJobID: sourceID
            )
        } catch {
            await registry.update(
                sourceJobID: sourceID,
                state: .failed(message: error.localizedDescription)
            )
            throw error
        }
        return response(
            to: request,
            status: .successfulOK,
            groups: [.init(tag: .jobAttributes, attributes: jobAttributes(record))]
        )
    }

    private func validatePrintRequest(_ request: IPPMessage) throws {
        try validatePrintAttributes(request)
        guard !request.document.isEmpty,
              request.document.prefix(1_024).range(of: Data("%PDF-".utf8)) != nil
        else {
            throw IPPServiceError.invalidRequest("Print-Job document is not a PDF.")
        }
    }

    private func validatePrintAttributes(_ request: IPPMessage) throws {
        let format = request.attribute(named: "document-format")?.firstString
            ?? "application/pdf"
        guard format.caseInsensitiveCompare("application/pdf") == .orderedSame else {
            throw IPPServiceError.unsupportedDocumentFormat(format)
        }
    }

    private func jobAttributesResponse(to request: IPPMessage) async throws -> IPPMessage {
        guard let jobID = request.attribute(named: "job-id")?.firstInteger,
              let record = await registry.record(id: jobID)
        else {
            throw IPPServiceError.jobNotFound(
                request.attribute(named: "job-id")?.firstInteger ?? -1
            )
        }
        return response(
            to: request,
            status: .successfulOK,
            groups: [.init(tag: .jobAttributes, attributes: jobAttributes(record))]
        )
    }

    private func jobsResponse(to request: IPPMessage) async -> IPPMessage {
        let groups = await registry.all().map {
            IPPAttributeGroup(tag: .jobAttributes, attributes: jobAttributes($0))
        }
        return response(to: request, status: .successfulOK, groups: groups)
    }

    private func cancelJob(_ request: IPPMessage) async throws -> IPPMessage {
        guard let jobID = request.attribute(named: "job-id")?.firstInteger,
              let record = await registry.record(id: jobID)
        else {
            throw IPPServiceError.jobNotFound(
                request.attribute(named: "job-id")?.firstInteger ?? -1
            )
        }
        try await delegate.cancel(sourceJobID: record.sourceJobID)
        await registry.update(sourceJobID: record.sourceJobID, state: .cancelled)
        return response(to: request, status: .successfulOK)
    }

    private func printerAttributesResponse(to request: IPPMessage) async -> IPPMessage {
        let queuedCount = Int32(await registry.all().filter { $0.ippState < 7 }.count)
        let attributes: [IPPAttribute] = [
            .init(name: "printer-uri-supported", tag: .uri, string: printerURI),
            .init(name: "uri-authentication-supported", tag: .keyword, string: "none"),
            .init(name: "uri-security-supported", tag: .keyword, string: "none"),
            .init(name: "printer-name", tag: .nameWithoutLanguage, string: serviceName),
            .init(name: "printer-info", tag: .textWithoutLanguage, string: "slowprint paced virtual printer"),
            .init(name: "printer-location", tag: .textWithoutLanguage, string: "This Mac"),
            .init(
                name: "printer-more-info",
                tag: .uri,
                string: "https://github.com/allquixotic/slowprint"
            ),
            .init(
                name: "printer-up-time",
                tag: .integer,
                integer: Int32(clamping: Int(ProcessInfo.processInfo.systemUptime))
            ),
            .init(name: "printer-make-and-model", tag: .textWithoutLanguage, string: "slowprint Virtual IPP Printer"),
            .init(
                name: "printer-uuid",
                tag: .uri,
                string: "urn:uuid:\(serviceUUID.uuidString.lowercased())"
            ),
            .init(name: "printer-state", tag: .enumeration, integer: 3),
            .init(name: "printer-state-reasons", tag: .keyword, string: "none"),
            .init(name: "printer-is-accepting-jobs", boolean: true),
            .init(name: "queued-job-count", tag: .integer, integer: queuedCount),
            .init(name: "ipp-versions-supported", tag: .keyword, strings: ["2.0", "2.1"]),
            .init(
                name: "operations-supported",
                tag: .enumeration,
                integers: IPPOperation.allCases.map { Int32($0.rawValue) }
            ),
            .init(name: "charset-configured", tag: .charset, string: "utf-8"),
            .init(name: "charset-supported", tag: .charset, string: "utf-8"),
            .init(name: "natural-language-configured", tag: .naturalLanguage, string: "en-us"),
            .init(name: "generated-natural-language-supported", tag: .naturalLanguage, string: "en-us"),
            .init(name: "document-format-default", tag: .mimeMediaType, string: "application/pdf"),
            .init(name: "document-format-supported", tag: .mimeMediaType, string: "application/pdf"),
            .init(name: "compression-supported", tag: .keyword, string: "none"),
            .init(name: "color-supported", boolean: true),
            .init(name: "multiple-document-jobs-supported", boolean: false),
            .init(name: "pdl-override-supported", tag: .keyword, string: "attempted"),
            .init(name: "sides-default", tag: .keyword, string: "one-sided"),
            .init(
                name: "sides-supported",
                tag: .keyword,
                strings: ["one-sided", "two-sided-long-edge", "two-sided-short-edge"]
            ),
            .init(name: "print-quality-default", tag: .enumeration, integer: 4),
            .init(name: "print-quality-supported", tag: .enumeration, integers: [3, 4, 5]),
            .init(name: "media-default", tag: .keyword, string: "na_letter_8.5x11in"),
            .init(
                name: "media-supported",
                tag: .keyword,
                strings: ["na_letter_8.5x11in", "iso_a4_210x297mm"]
            ),
            .init(
                name: "copies-supported",
                tag: .rangeOfInteger,
                values: [.range(1 ... 1)]
            ),
            .init(name: "copies-default", tag: .integer, integer: 1),
        ]
        return response(
            to: request,
            status: .successfulOK,
            groups: [.init(tag: .printerAttributes, attributes: attributes)]
        )
    }

    private func jobAttributes(_ record: IPPJobRecord) -> [IPPAttribute] {
        [
            .init(name: "job-id", tag: .integer, integer: record.id),
            .init(name: "job-uri", tag: .uri, string: "\(printerURI)/jobs/\(record.id)"),
            .init(name: "job-printer-uri", tag: .uri, string: printerURI),
            .init(name: "job-name", tag: .nameWithoutLanguage, string: record.title),
            .init(name: "job-originating-user-name", tag: .nameWithoutLanguage, string: record.owner ?? "unknown"),
            .init(name: "job-state", tag: .enumeration, integer: record.ippState),
            .init(name: "job-state-reasons", tag: .keyword, string: record.stateReason),
            .init(
                name: "time-at-creation",
                tag: .integer,
                integer: Int32(clamping: Int(record.createdAt.timeIntervalSince1970))
            ),
        ]
    }

    private func response(
        to request: IPPMessage,
        status: IPPStatus,
        statusMessage: String? = nil,
        groups: [IPPAttributeGroup] = []
    ) -> IPPMessage {
        var operationAttributes: [IPPAttribute] = [
            .init(name: "attributes-charset", tag: .charset, string: "utf-8"),
            .init(name: "attributes-natural-language", tag: .naturalLanguage, string: "en-us"),
        ]
        if let statusMessage {
            operationAttributes.append(
                .init(name: "status-message", tag: .textWithoutLanguage, string: statusMessage)
            )
        }
        return IPPMessage(
            version: request.version,
            code: status.rawValue,
            requestID: request.requestID,
            groups: [
                IPPAttributeGroup(
                    tag: .operationAttributes,
                    attributes: operationAttributes
                ),
            ] + groups
        )
    }
}

import Foundation
import SlowprintCore
import Testing
@testable import SlowprintIPP

@Suite("IPP printer service")
struct IPPServiceTests {
    @Test
    func printerAttributesPreserveRequestIDAndGroupOrder() async {
        let delegate = MockIPPDelegate()
        let service = IPPPrinterService(
            serviceName: "slowprint-test",
            delegate: delegate
        )
        let response = await service.handle(
            request(operation: .getPrinterAttributes, requestID: 77)
        )

        #expect(response.code == IPPStatus.successfulOK.rawValue)
        #expect(response.requestID == 77)
        #expect(response.groups.first?.tag == .operationAttributes)
        #expect(response.groups.dropFirst().first?.tag == .printerAttributes)
        #expect(response.attribute(named: "document-format-supported")?.firstString == "application/pdf")
        #expect(response.attribute(named: "operations-supported") != nil)
    }

    @Test
    func printJobCreatesRegistryRecordAndForwardsOnlyDocument() async {
        let delegate = MockIPPDelegate()
        let registry = IPPJobRegistry()
        let service = IPPPrinterService(
            serviceName: "slowprint-test",
            registry: registry,
            delegate: delegate
        )
        let pdf = Data("%PDF-1.7\nfixture\n%%EOF".utf8)
        let response = await service.handle(
            request(
                operation: .printJob,
                requestID: 5,
                extraAttributes: [
                    .init(name: "job-name", tag: .nameWithoutLanguage, string: "Binder"),
                    .init(name: "requesting-user-name", tag: .nameWithoutLanguage, string: "sean"),
                    .init(name: "document-format", tag: .mimeMediaType, string: "application/pdf"),
                ],
                document: pdf
            )
        )

        #expect(response.code == IPPStatus.successfulOK.rawValue)
        #expect(response.attribute(named: "job-id")?.firstInteger == 1)
        let submissions = await delegate.submissions()
        #expect(submissions.count == 1)
        #expect(submissions.first?.title == "Binder")
        #expect(submissions.first?.document == pdf)
        #expect(await registry.all().count == 1)
    }

    @Test
    func unsupportedFormatAndNonPDFAreRejected() async {
        let service = IPPPrinterService(
            serviceName: "slowprint-test",
            delegate: MockIPPDelegate()
        )
        let unsupported = await service.handle(
            request(
                operation: .printJob,
                extraAttributes: [
                    .init(name: "document-format", tag: .mimeMediaType, string: "image/pwg-raster"),
                ],
                document: Data([1, 2, 3])
            )
        )
        #expect(unsupported.code == IPPStatus.clientErrorDocumentFormatNotSupported.rawValue)

        let invalid = await service.handle(
            request(operation: .printJob, document: Data("not a PDF".utf8))
        )
        #expect(invalid.code == IPPStatus.clientErrorBadRequest.rawValue)
    }

    @Test
    func validateJobAcceptsAttributesWithoutDocumentBytes() async {
        let service = IPPPrinterService(
            serviceName: "slowprint-test",
            delegate: MockIPPDelegate()
        )
        let response = await service.handle(
            request(
                operation: .validateJob,
                extraAttributes: [
                    .init(name: "document-format", tag: .mimeMediaType, string: "application/pdf"),
                ]
            )
        )
        #expect(response.code == IPPStatus.successfulOK.rawValue)
    }

    @Test
    func unknownOperationReturnsOperationNotSupported() async {
        let service = IPPPrinterService(
            serviceName: "slowprint-test",
            delegate: MockIPPDelegate()
        )
        let response = await service.handle(
            IPPMessage(code: 0x7FFF, requestID: 4, groups: [])
        )
        #expect(response.code == IPPStatus.serverErrorOperationNotSupported.rawValue)
        #expect(response.requestID == 4)
    }

    private func request(
        operation: IPPOperation,
        requestID: UInt32 = 1,
        extraAttributes: [IPPAttribute] = [],
        document: Data = Data()
    ) -> IPPMessage {
        IPPMessage(
            code: operation.rawValue,
            requestID: requestID,
            groups: [
                .init(
                    tag: .operationAttributes,
                    attributes: [
                        .init(name: "attributes-charset", tag: .charset, string: "utf-8"),
                        .init(
                            name: "attributes-natural-language",
                            tag: .naturalLanguage,
                            string: "en-us"
                        ),
                    ] + extraAttributes
                ),
            ],
            document: document
        )
    }
}

private actor MockIPPDelegate: IPPServiceDelegate {
    private var accepted: [IPPPrintSubmission] = []
    private var cancelled: [SourceJobID] = []

    func accept(
        _ submission: IPPPrintSubmission,
        sourceJobID: SourceJobID
    ) {
        accepted.append(submission)
    }

    func cancel(sourceJobID: SourceJobID) {
        cancelled.append(sourceJobID)
    }

    func submissions() -> [IPPPrintSubmission] {
        accepted
    }
}

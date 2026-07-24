import Foundation
import SlowprintCore
import Testing
@testable import SlowprintIPP

@Suite("IPP HTTP integration", .serialized)
struct IPPHTTPIntegrationTests {
    @Test
    func loopbackGetPrinterAttributesRoundTrip() async throws {
        let service = IPPPrinterService(
            serviceName: "slowprint-integration",
            delegate: IntegrationDelegate()
        )
        let server = IPPHTTPServer()
        let endpoint = try await server.start(
            configuration: IPPServerConfiguration(host: "127.0.0.1"),
            processor: IPPRequestProcessor(service: service)
        )

        do {
            let requestMessage = IPPMessage(
                code: IPPOperation.getPrinterAttributes.rawValue,
                requestID: 42,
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
                        ]
                    ),
                ]
            )
            let url = URL(string: "http://127.0.0.1:\(endpoint.port)/ipp/print")
            guard let url else {
                Issue.record("Could not create loopback URL")
                try await server.stop()
                return
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
            request.httpBody = try IPPCodec.encode(requestMessage)
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            #expect(http?.statusCode == 200)

            let decoded = try IPPCodec.decode(data)
            #expect(decoded.code == IPPStatus.successfulOK.rawValue)
            #expect(decoded.requestID == 42)
            #expect(decoded.attribute(named: "printer-name")?.firstString == "slowprint-integration")
            try await server.stop()
        } catch {
            try? await server.stop()
            throw error
        }
    }
}

private actor IntegrationDelegate: IPPServiceDelegate {
    func accept(
        _ submission: IPPPrintSubmission,
        sourceJobID: SourceJobID
    ) {}

    func cancel(sourceJobID: SourceJobID) {}
}

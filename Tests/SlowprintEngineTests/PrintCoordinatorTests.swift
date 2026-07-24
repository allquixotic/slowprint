import Foundation
import SlowprintCore
import SlowprintEngine
import SlowprintIPP
import Testing

@Suite("Paced print coordinator")
struct PrintCoordinatorTests {
    @Test
    func duplexJobSubmitsTinyPDFsSeriallyAndSleepsPerImpression() async throws {
        let fixture = try await makeFixture(
            pageCount: 3,
            configuration: SlowprintConfiguration(
                destinationID: printer.id,
                delay: try PacingDelay(seconds: 2),
                pauseBasis: .impression,
                duplex: .longEdge,
                selectedValues: [PrinterSettingID(rawValue: "quality"): "5"]
            )
        )
        let sourceID = SourceJobID(rawValue: "source-1")
        try await fixture.coordinator.accept(
            submission(title: "Binder"),
            sourceJobID: sourceID
        )
        let final = try await waitForTerminal(fixture.coordinator, id: sourceID)

        #expect(final?.state == .completed)
        #expect(await fixture.slicer.requestedPages() == [[0, 1], [2]])
        let submissions = await fixture.destination.submissions()
        #expect(submissions.map(\.pdf) == [Data([0, 1]), Data([2])])
        #expect(submissions.map(\.options.duplex) == [.longEdge, .longEdge])
        #expect(submissions.first?.options.valuesByWireName["print-quality"] == "5")
        #expect(await fixture.sleeper.durations() == [.seconds(4)])
    }

    @Test
    func destinationFailureStopsFutureSheetsAndMarksSourceFailed() async throws {
        let fixture = try await makeFixture(
            pageCount: 4,
            configuration: SlowprintConfiguration(
                destinationID: printer.id,
                delay: try PacingDelay(seconds: 10),
                duplex: .longEdge
            ),
            behavior: .abort
        )
        let sourceID = SourceJobID(rawValue: "source-fail")
        try await fixture.coordinator.accept(
            submission(title: "Failure"),
            sourceJobID: sourceID
        )
        let final = try await waitForTerminal(fixture.coordinator, id: sourceID)

        guard case .failed = final?.state else {
            Issue.record("Expected failed source state")
            return
        }
        #expect(await fixture.destination.submissions().count == 1)
        #expect(await fixture.slicer.requestedPages().count == 1)
        #expect(await fixture.sleeper.durations().isEmpty)
    }

    @Test
    func cancellationCancelsActiveDestinationAndPreventsNextSheet() async throws {
        let fixture = try await makeFixture(
            pageCount: 4,
            configuration: SlowprintConfiguration(
                destinationID: printer.id,
                delay: .zero,
                duplex: .longEdge
            ),
            behavior: .processingUntilCancelled
        )
        let sourceID = SourceJobID(rawValue: "source-cancel")
        try await fixture.coordinator.accept(
            submission(title: "Cancel"),
            sourceJobID: sourceID
        )
        try await waitForFirstSubmission(fixture.destination)
        try await fixture.coordinator.cancel(sourceJobID: sourceID)
        let final = try await waitForTerminal(fixture.coordinator, id: sourceID)

        #expect(final?.state == .cancelled)
        #expect(await fixture.destination.cancelledJobIDs() == ["1"])
        #expect(await fixture.destination.submissions().count == 1)
    }

    @Test
    func missingDestinationFailsBeforeSlicingOrSubmission() async throws {
        let store = MemoryConfigurationStore(
            SlowprintConfiguration(
                destinationID: PrinterID(rawValue: "missing")
            )
        )
        let slicer = MockSlicer(pageCount: 2)
        let destination = MockDestinationPrinter()
        let coordinator = PrintCoordinator(
            configurationStore: store,
            catalog: MockCatalog(printers: [printer]),
            capabilityProvider: MockCapabilities(),
            destinationPrinter: destination,
            slicer: slicer,
            sleeper: RecordingSleeper(),
            ippRegistry: IPPJobRegistry()
        )
        let sourceID = SourceJobID(rawValue: "missing-destination")
        try await coordinator.accept(
            submission(title: "Missing"),
            sourceJobID: sourceID
        )
        let final = try await waitForTerminal(coordinator, id: sourceID)

        guard case .failed = final?.state else {
            Issue.record("Expected missing destination failure")
            return
        }
        #expect(await slicer.requestedPages().isEmpty)
        #expect(await destination.submissions().isEmpty)
    }

    private struct Fixture {
        let coordinator: PrintCoordinator
        let slicer: MockSlicer
        let destination: MockDestinationPrinter
        let sleeper: RecordingSleeper
    }

    private func makeFixture(
        pageCount: Int,
        configuration: SlowprintConfiguration,
        behavior: MockDestinationPrinter.Behavior = .complete
    ) async throws -> Fixture {
        let store = MemoryConfigurationStore(configuration)
        let slicer = MockSlicer(pageCount: pageCount)
        let destination = MockDestinationPrinter(behavior: behavior)
        let sleeper = RecordingSleeper()
        let coordinator = PrintCoordinator(
            configurationStore: store,
            catalog: MockCatalog(printers: [Self.printer]),
            capabilityProvider: MockCapabilities(),
            destinationPrinter: destination,
            slicer: slicer,
            sleeper: sleeper,
            ippRegistry: IPPJobRegistry(),
            pollInterval: .milliseconds(1)
        )
        return Fixture(
            coordinator: coordinator,
            slicer: slicer,
            destination: destination,
            sleeper: sleeper
        )
    }

    private func submission(title: String) -> IPPPrintSubmission {
        IPPPrintSubmission(
            title: title,
            owner: "tester",
            document: Data("%PDF-test".utf8),
            attributes: []
        )
    }

    private func waitForTerminal(
        _ coordinator: PrintCoordinator,
        id: SourceJobID
    ) async throws -> SourceJobSnapshot? {
        for _ in 0 ..< 2_000 {
            if let snapshot = await coordinator.snapshots().first(where: { $0.id == id }) {
                switch snapshot.state {
                case .completed, .cancelled, .failed:
                    return snapshot
                default:
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("Coordinator did not reach a terminal state")
        return nil
    }

    private func waitForFirstSubmission(
        _ destination: MockDestinationPrinter
    ) async throws {
        for _ in 0 ..< 2_000 {
            if await !destination.submissions().isEmpty {
                return
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("Coordinator did not submit first destination job")
    }

    private static let printer = PrinterDescriptor(
        id: PrinterID(rawValue: "printer-1"),
        name: "printer-1",
        displayName: "Mock HP",
        makeAndModel: "HP Mock"
    )

    private var printer: PrinterDescriptor { Self.printer }
}

private actor MemoryConfigurationStore: ConfigurationPersisting {
    private var configuration: SlowprintConfiguration

    init(_ configuration: SlowprintConfiguration) {
        self.configuration = configuration
    }

    func load() -> SlowprintConfiguration {
        configuration
    }

    func save(_ configuration: SlowprintConfiguration) {
        self.configuration = configuration
    }
}

private struct MockCatalog: PrinterCataloging {
    let printersValue: [PrinterDescriptor]

    init(printers: [PrinterDescriptor]) {
        printersValue = printers
    }

    func printers() async throws -> [PrinterDescriptor] {
        printersValue
    }
}

private struct MockCapabilities: PrinterCapabilityProviding {
    func capabilities(
        for printer: PrinterDescriptor
    ) async throws -> RawPrinterCapabilities {
        RawPrinterCapabilities(
            printer: printer,
            supported: [
                "sides": DuplexMode.allCases.map(\.rawValue),
                "print-quality": ["3", "4", "5"],
            ],
            defaults: ["print-quality": "4"]
        )
    }
}

private actor MockSlicer: PDFSlicing {
    private let count: Int
    private var requests: [[Int]] = []

    init(pageCount: Int) {
        count = pageCount
    }

    func pageCount(in payload: PayloadSnapshot) -> Int {
        count
    }

    func slice(payload: PayloadSnapshot, pages: [PageIndex]) -> Data {
        let indices = pages.map(\.zeroBased)
        requests.append(indices)
        return Data(indices.map(UInt8.init))
    }

    func requestedPages() -> [[Int]] {
        requests
    }
}

private actor RecordingSleeper: PacingSleeping {
    private var values: [Duration] = []

    func sleep(for duration: Duration) async throws {
        values.append(duration)
        await Task.yield()
    }

    func durations() -> [Duration] {
        values
    }
}

private actor MockDestinationPrinter: DestinationPrinting {
    enum Behavior: Sendable {
        case complete
        case abort
        case processingUntilCancelled
    }

    struct Submission: Sendable {
        let pdf: Data
        let options: DestinationPrintOptions
    }

    private let behavior: Behavior
    private var submitted: [Submission] = []
    private var cancelled: Set<String> = []

    init(behavior: Behavior = .complete) {
        self.behavior = behavior
    }

    func submit(
        pdf: consuming Data,
        title: String,
        to printer: PrinterDescriptor,
        options: DestinationPrintOptions
    ) -> DestinationJobID {
        submitted.append(Submission(pdf: pdf, options: options))
        return DestinationJobID(rawValue: String(submitted.count))
    }

    func state(
        of job: DestinationJobID,
        on printer: PrinterDescriptor
    ) -> DestinationJobState {
        switch behavior {
        case .complete: .completed
        case .abort: .aborted
        case .processingUntilCancelled:
            cancelled.contains(job.rawValue) ? .cancelled : .processing
        }
    }

    func cancel(
        job: DestinationJobID,
        on printer: PrinterDescriptor
    ) {
        cancelled.insert(job.rawValue)
    }

    func submissions() -> [Submission] {
        submitted
    }

    func cancelledJobIDs() -> Set<String> {
        cancelled
    }
}

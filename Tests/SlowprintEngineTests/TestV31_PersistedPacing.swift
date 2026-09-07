import Foundation
import SlowprintCore
import SlowprintEngine
import SlowprintIPP
import Testing

@Suite("V31 persisted pacing reaches the coordinator")
struct TestV31_PersistedPacing {
    @Test(arguments: [0.0, 0.1, 7.5, 180.0, 3_600.0], DuplexMode.allCases)
    @MainActor
    func savedDelayControlsOnlyFutureJobs(
        seconds: Double,
        duplex: DuplexMode
    ) async throws {
        for basis in PauseBasis.allCases {
            let directory = FileManager.default.temporaryDirectory
                .appending(component: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appending(component: "configuration.json")
            let writer = JSONConfigurationStore(url: url)
            let saveQueue = ConfigurationSaveQueue(store: writer)
            var configuration = SlowprintConfiguration(
                destinationID: pacingPrinter.id,
                delay: try PacingDelay(seconds: seconds),
                pauseBasis: basis,
                duplex: duplex
            )
            saveQueue.enqueue(SlowprintConfiguration(delay: .sixtySeconds))
            saveQueue.enqueue(configuration)
            try await saveQueue.flush()

            // A separate store models the long-lived agent, which must reload
            // disk at acceptance instead of caching its startup configuration.
            let agentStore = JSONConfigurationStore(url: url)
            #expect(await agentStore.load() == configuration)
            let events = PacingEvents()
            let destination = PacingDestination(events: events)
            let coordinator = PrintCoordinator(
                configurationStore: agentStore,
                catalog: PacingCatalog(),
                capabilityProvider: PacingCapabilities(),
                destinationPrinter: destination,
                slicer: PacingSlicer(),
                sleeper: EventSleeper(events: events),
                ippRegistry: IPPJobRegistry(),
                pollInterval: .milliseconds(1)
            )
            let firstID = SourceJobID(rawValue: "first")
            try await coordinator.accept(submission(), sourceJobID: firstID)
            // Hold the first child at the destination while settings change,
            // so reloading configuration between sheets cannot pass by luck.
            for _ in 0 ..< 2_000 {
                if await !destination.duplexValues.isEmpty { break }
                try await Task.sleep(for: .milliseconds(1))
            }
            #expect(await destination.duplexValues.count == 1)

            configuration.delay = try PacingDelay(seconds: 23.5)
            saveQueue.enqueue(configuration)
            try await saveQueue.flush()
            let secondID = SourceJobID(rawValue: "second")
            try await coordinator.accept(submission(), sourceJobID: secondID)
            await destination.releaseFirstChild()
            try await waitForCompletion(coordinator, id: secondID)
            #expect(await coordinator.snapshots().first { $0.id == firstID }?.state == .completed)

            let sheetCount = duplex.isDuplex ? 3 : 5
            let units = duplex.isDuplex && basis == .impression ? 2.0 : 1.0
            var expected: [PacingEvent] = []
            for (jobIndex, delay) in [seconds, 23.5].enumerated() {
                for sheet in 0 ..< sheetCount {
                    let childID = jobIndex * sheetCount + sheet + 1
                    expected += [.submitted(childID), .processing(childID),
                                 .slept(.milliseconds(1)), .completed(childID)]
                    if sheet < sheetCount - 1, delay > 0 {
                        expected.append(.slept(.seconds(delay * units)))
                    }
                }
            }
            // This sequence proves the next child is submitted only after
            // destination completion AND the saved delay, with no final pause.
            #expect(await events.values == expected)
            #expect(await destination.duplexValues == Array(repeating: duplex, count: sheetCount * 2))
            await coordinator.shutdown()
        }
    }

    private func submission() -> IPPPrintSubmission {
        IPPPrintSubmission(title: "Pacing regression", owner: nil,
                           document: Data("%PDF-test".utf8), attributes: [])
    }

    private func waitForCompletion(_ coordinator: PrintCoordinator, id: SourceJobID) async throws {
        for _ in 0 ..< 2_000 {
            if let state = await coordinator.snapshots().first(where: { $0.id == id })?.state {
                if state == .completed { return }
                if case .failed = state {
                    Issue.record("Unexpected job failure: \(state)")
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("Coordinator did not finish")
    }
}

private let pacingPrinter = PrinterDescriptor(
    id: PrinterID(rawValue: "mock"), name: "mock", displayName: "Mock destination"
)

private enum PacingEvent: Equatable, Sendable {
    case submitted(Int), processing(Int), completed(Int), slept(Duration)
}

private actor PacingEvents {
    var values: [PacingEvent] = []
    func append(_ event: PacingEvent) { values.append(event) }
}

private struct PacingCatalog: PrinterCataloging {
    func printers() async throws -> [PrinterDescriptor] { [pacingPrinter] }
}

private struct PacingCapabilities: PrinterCapabilityProviding {
    func capabilities(for printer: PrinterDescriptor) async throws -> RawPrinterCapabilities {
        RawPrinterCapabilities(printer: printer, supported: [:], defaults: [:])
    }
}

private struct PacingSlicer: PDFSlicing {
    func pageCount(in payload: PayloadSnapshot) async throws -> Int { 5 }
    func slice(payload: PayloadSnapshot, pages: [PageIndex]) async throws -> Data {
        Data(pages.map { UInt8($0.zeroBased) })
    }
}

private struct EventSleeper: PacingSleeping {
    let events: PacingEvents
    func sleep(for duration: Duration) async throws {
        await events.append(.slept(duration))
    }
}

private actor PacingDestination: DestinationPrinting {
    let events: PacingEvents
    var duplexValues: [DuplexMode] = []
    private var polled: Set<DestinationJobID> = []
    private var firstChildReleased = false
    private var firstChildGate: CheckedContinuation<Void, Never>?

    init(events: PacingEvents) { self.events = events }

    func submit(pdf: consuming Data, title: String, to printer: PrinterDescriptor,
                options: DestinationPrintOptions) async throws -> DestinationJobID {
        duplexValues.append(options.duplex)
        await events.append(.submitted(duplexValues.count))
        return DestinationJobID(rawValue: String(duplexValues.count))
    }

    func state(of job: DestinationJobID, on printer: PrinterDescriptor) async throws -> DestinationJobState {
        let id = try #require(Int(job.rawValue))
        if id == 1, !firstChildReleased {
            await withCheckedContinuation { firstChildGate = $0 }
        }
        if polled.insert(job).inserted {
            await events.append(.processing(id))
            return .processing
        }
        await events.append(.completed(id))
        return .completed
    }

    func releaseFirstChild() {
        firstChildReleased = true
        firstChildGate?.resume()
        firstChildGate = nil
    }

    func cancel(job: DestinationJobID, on printer: PrinterDescriptor) async throws {
        Issue.record("Unexpected cancellation")
    }
}

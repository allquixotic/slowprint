import Foundation
import SlowprintAgentKit
import SlowprintCore
import SlowprintCUPS
import SlowprintIPP
import Testing

@Suite("Background agent runtime")
struct SlowprintAgentRuntimeTests {
    @Test
    func listenerBindsBeforeQueueAppearsAndStopReversesOwnership() async throws {
        let events = EventRecorder()
        let runtime = makeRuntime(events: events)

        try await runtime.start()
        #expect(
            await events.values() == [
                "descriptor.prepare",
                "listener.start",
                "queue.ensure",
            ]
        )

        try await runtime.stop()
        #expect(
            await events.values() == [
                "descriptor.prepare",
                "listener.start",
                "queue.ensure",
                "coordinator.shutdown",
                "queue.remove",
                "listener.stop",
            ]
        )

        try await runtime.stop()
        #expect(await events.values().count == 6)
    }

    @Test
    func failedQueueCreationLeavesNeitherListenerNorQueue() async {
        let events = EventRecorder()
        let runtime = makeRuntime(events: events, failQueueCreation: true)

        await #expect(throws: MockFailure.expected) {
            try await runtime.start()
        }
        #expect(
            await events.values() == [
                "descriptor.prepare",
                "listener.start",
                "queue.ensure",
                "queue.remove",
                "listener.stop",
            ]
        )
    }

    @Test
    func destinationChangeRegeneratesDescriptorAndRefreshesQueue() async throws {
        let events = EventRecorder()
        let runtime = makeRuntime(events: events)

        try await runtime.start()
        try await runtime.refreshQueueGeometry()

        #expect(
            await events.values() == [
                "descriptor.prepare",
                "listener.start",
                "queue.ensure",
                "descriptor.prepare",
                "queue.refresh",
            ]
        )
    }

    private func makeRuntime(
        events: EventRecorder,
        failQueueCreation: Bool = false
    ) -> SlowprintAgentRuntime {
        SlowprintAgentRuntime(
            configurationStore: MockConfigurationStore(),
            listener: MockListener(events: events),
            queueManager: MockQueueManager(
                events: events,
                failEnsure: failQueueCreation
            ),
            queueDescriptorProvider: MockQueueDescriptorProvider(events: events),
            coordinator: MockCoordinator(events: events),
            registry: IPPJobRegistry(),
            serviceUUID: UUID(uuidString: "01234567-89AB-CDEF-0123-456789ABCDEF")
                ?? UUID()
        )
    }
}

private enum MockFailure: Error {
    case expected
}

private actor EventRecorder {
    private var events: [String] = []

    func append(_ event: String) {
        events.append(event)
    }

    func values() -> [String] {
        events
    }
}

private struct MockConfigurationStore: ConfigurationPersisting {
    func load() -> SlowprintConfiguration {
        SlowprintConfiguration()
    }

    func save(_ configuration: SlowprintConfiguration) {}
}

private struct MockListener: AgentIPPServing {
    let events: EventRecorder

    func start(
        configuration: IPPServerConfiguration,
        processor: IPPRequestProcessor
    ) async throws -> IPPServerEndpoint {
        await events.append("listener.start")
        return IPPServerEndpoint(host: configuration.host, port: configuration.port)
    }

    func stop() async throws {
        await events.append("listener.stop")
    }
}

private struct MockQueueManager: AgentQueueManaging {
    let events: EventRecorder
    let failEnsure: Bool

    func ensure(_ registration: LocalPrinterRegistration) async throws {
        await events.append("queue.ensure")
        if failEnsure {
            throw MockFailure.expected
        }
    }

    func refresh(_ registration: LocalPrinterRegistration) async throws {
        await events.append("queue.refresh")
    }

    func removeOwnedPrinter(named name: String) async throws {
        await events.append("queue.remove")
    }
}

private struct MockQueueDescriptorProvider: AgentQueueDescriptorPreparing {
    let events: EventRecorder

    func prepare(configuration: SlowprintConfiguration) async throws -> URL {
        await events.append("descriptor.prepare")
        return URL(fileURLWithPath: "/tmp/slowprint.ppd")
    }
}

private actor MockCoordinator: AgentPrintCoordinating {
    let events: EventRecorder

    init(events: EventRecorder) {
        self.events = events
    }

    func accept(
        _ submission: IPPPrintSubmission,
        sourceJobID: SourceJobID
    ) async throws {}

    func cancel(sourceJobID: SourceJobID) async throws {}

    func snapshots() -> [SourceJobSnapshot] {
        []
    }

    func shutdown() async {
        await events.append("coordinator.shutdown")
    }
}

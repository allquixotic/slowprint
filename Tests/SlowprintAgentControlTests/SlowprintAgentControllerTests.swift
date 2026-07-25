import Foundation
import SlowprintAgentControl
import SlowprintCore
import Testing

@Suite("Background agent controller")
@MainActor
struct SlowprintAgentControllerTests {
    @Test
    func startPersistsIntentAndStopRemovesQueueAfterGracefulRequest() async throws {
        let events = ControlEventRecorder()
        let service = MockAgentService(events: events)
        let client = MockAgentClient(events: events)
        let queue = MockQueueRemover(events: events)
        let intent = MockIntentStore()
        let controller = SlowprintAgentController(
            service: service,
            client: client,
            queueRemover: queue,
            intentStore: intent
        )

        let snapshot = try await controller.start()
        #expect(snapshot.port == 8_631)
        #expect(intent.isEnabled)

        try await controller.stop()
        #expect(!intent.isEnabled)
        #expect(
            await events.values() == [
                "service.register",
                "client.snapshot",
                "client.prepare",
                "service.unregister",
                "queue.remove",
            ]
        )
    }

    @Test
    func unreachableAgentStillUnregistersAndRemovesStaleQueue() async throws {
        let events = ControlEventRecorder()
        let service = MockAgentService(events: events, status: .enabled)
        let client = MockAgentClient(events: events, failPrepare: true)
        let controller = SlowprintAgentController(
            service: service,
            client: client,
            queueRemover: MockQueueRemover(events: events),
            intentStore: MockIntentStore(isEnabled: true)
        )

        try await controller.stop()
        #expect(
            await events.values() == [
                "client.prepare",
                "service.unregister",
                "queue.remove",
            ]
        )
    }

    @Test
    func firstRegistrationAcceptsTahoeNotFoundStatus() async throws {
        let events = ControlEventRecorder()
        let service = MockAgentService(events: events, status: .notFound)
        let controller = SlowprintAgentController(
            service: service,
            client: MockAgentClient(events: events),
            queueRemover: MockQueueRemover(events: events),
            intentStore: MockIntentStore()
        )

        _ = try await controller.start()
        #expect(
            await events.values() == [
                "service.register",
                "client.snapshot",
            ]
        )
    }

    @Test
    func unreachableRegisteredAgentIsReregisteredAfterUpgrade() async throws {
        let events = ControlEventRecorder()
        let service = MockAgentService(events: events, status: .enabled)
        let client = MockAgentClient(events: events, failedSnapshots: 1)
        let controller = SlowprintAgentController(
            service: service,
            client: client,
            queueRemover: MockQueueRemover(events: events),
            intentStore: MockIntentStore(isEnabled: true),
            readinessAttempts: 1,
            readinessDelay: .zero
        )

        _ = try await controller.start()
        #expect(
            await events.values() == [
                "client.snapshot",
                "client.prepare",
                "service.unregister",
                "service.register",
                "client.snapshot",
            ]
        )
    }

    @Test
    func destinationChangeRefreshesQueueThroughAgent() async throws {
        let events = ControlEventRecorder()
        let controller = SlowprintAgentController(
            service: MockAgentService(events: events, status: .enabled),
            client: MockAgentClient(events: events),
            queueRemover: MockQueueRemover(events: events),
            intentStore: MockIntentStore(isEnabled: true)
        )

        try await controller.refreshQueueGeometry()

        #expect(await events.values() == ["client.refresh-geometry"])
    }
}

private actor ControlEventRecorder {
    private var events: [String] = []

    func append(_ event: String) {
        events.append(event)
    }

    func values() -> [String] {
        events
    }
}

@MainActor
private final class MockAgentService: AgentServiceRegistering {
    private(set) var status: AgentRegistrationStatus
    let events: ControlEventRecorder

    init(
        events: ControlEventRecorder,
        status: AgentRegistrationStatus = .notRegistered
    ) {
        self.events = events
        self.status = status
    }

    func register() async throws {
        await events.append("service.register")
        status = .enabled
    }

    func unregister() async throws {
        await events.append("service.unregister")
        status = .notRegistered
    }
}

private actor MockAgentClient: AgentXPCCommunicating {
    let events: ControlEventRecorder
    let failPrepare: Bool
    private var failedSnapshots: Int

    init(
        events: ControlEventRecorder,
        failPrepare: Bool = false,
        failedSnapshots: Int = 0
    ) {
        self.events = events
        self.failPrepare = failPrepare
        self.failedSnapshots = failedSnapshots
    }

    func snapshot() async throws -> SlowprintAgentSnapshot {
        await events.append("client.snapshot")
        if failedSnapshots > 0 {
            failedSnapshots -= 1
            throw MockControlFailure.expected
        }
        return SlowprintAgentSnapshot(port: 8_631, jobs: [])
    }

    func cancel(sourceJobID: SourceJobID) async throws {}

    func refreshQueueGeometry() async throws {
        await events.append("client.refresh-geometry")
    }

    func prepareForStop() async throws {
        await events.append("client.prepare")
        if failPrepare {
            throw MockControlFailure.expected
        }
    }
}

private struct MockQueueRemover: AgentQueueRemoving {
    let events: ControlEventRecorder

    func removeOwnedPrinter(named name: String) async throws {
        await events.append("queue.remove")
    }
}

@MainActor
private final class MockIntentStore: AgentIntentStoring {
    var isEnabled: Bool

    init(isEnabled: Bool = false) {
        self.isEnabled = isEnabled
    }
}

private enum MockControlFailure: Error {
    case expected
}

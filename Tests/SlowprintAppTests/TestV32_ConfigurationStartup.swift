import Foundation
import SlowprintAgentControl
import SlowprintCore
import Testing
@testable import SlowprintApp

@Suite("V32 settings startup and persistence")
@MainActor
struct TestV32_ConfigurationStartup {
    @Test
    func controlsWaitForLoadAndLatestEditSurvivesRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(component: "configuration.json")
        let disk = JSONConfigurationStore(url: url)
        try await disk.save(SlowprintConfiguration(delay: try PacingDelay(seconds: 180)))
        let store = SuspendedLoadStore(disk: disk)
        let model = makeModel(store: store)
        #expect(model.isLoadingConfiguration)

        let startup = Task { await model.start() }
        await store.waitForLoad()
        #expect(model.isLoadingConfiguration)
        await store.resumeLoad()
        await startup.value
        #expect(!model.isLoadingConfiguration)
        #expect(model.configuration.delay.seconds == 180)

        model.setDelay(seconds: 17)
        model.setDelay(seconds: 181.5)
        model.setPauseBasis(.impression)
        model.setDuplex(.longEdge)
        #expect(model.configuration.delay.seconds == 181.5)
        await model.prepareForTermination()

        let relaunched = makeModel(store: JSONConfigurationStore(url: url))
        await relaunched.start()
        #expect(relaunched.configuration.delay.milliseconds == 181_500)
        #expect(relaunched.configuration.pauseBasis == .impression)
        #expect(relaunched.configuration.duplex == .longEdge)
        await relaunched.prepareForTermination()
    }

    private func makeModel(store: any ConfigurationPersisting) -> SlowprintAppModel {
        SlowprintAppModel(
            configurationStore: store,
            catalog: EmptyCatalog(),
            capabilityProvider: EmptyCapabilities(),
            agentController: SlowprintAgentController(
                service: StoppedService(),
                client: UnusedClient(),
                queueRemover: NoQueue(),
                intentStore: StoppedIntent()
            )
        )
    }
}

private actor SuspendedLoadStore: ConfigurationPersisting {
    let disk: JSONConfigurationStore
    private var loadContinuation: CheckedContinuation<Void, Never>?
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var hasStarted = false

    init(disk: JSONConfigurationStore) { self.disk = disk }

    func load() async -> SlowprintConfiguration {
        await withCheckedContinuation { continuation in
            loadContinuation = continuation
            hasStarted = true
            startedContinuation?.resume()
            startedContinuation = nil
        }
        return await disk.load()
    }

    func waitForLoad() async {
        if hasStarted { return }
        await withCheckedContinuation { startedContinuation = $0 }
    }

    func resumeLoad() {
        loadContinuation?.resume()
        loadContinuation = nil
    }

    func save(_ configuration: SlowprintConfiguration) async throws {
        try await disk.save(configuration)
    }
}

private struct EmptyCatalog: PrinterCataloging {
    func printers() async throws -> [PrinterDescriptor] { [] }
}

private struct EmptyCapabilities: PrinterCapabilityProviding {
    func capabilities(for printer: PrinterDescriptor) async throws -> RawPrinterCapabilities {
        throw SlowprintCoreError.unavailableDestination(printer.id)
    }
}

@MainActor private final class StoppedService: AgentServiceRegistering {
    var status: AgentRegistrationStatus { .notRegistered }
    func register() async throws { Issue.record("Unexpected agent registration") }
    func unregister() async throws { Issue.record("Unexpected agent unregistration") }
}

@MainActor private final class StoppedIntent: AgentIntentStoring {
    var isEnabled = false
}

private struct NoQueue: AgentQueueRemoving {
    func removeOwnedPrinter(named name: String) async throws {}
}

private struct UnusedClient: AgentXPCCommunicating {
    func snapshot() async throws -> SlowprintAgentSnapshot {
        throw SlowprintAgentControlError.invalidResponse
    }
    func refreshQueueGeometry() async throws { Issue.record("Unexpected refresh") }
    func cancel(sourceJobID: SourceJobID) async throws { Issue.record("Unexpected cancellation") }
    func prepareForStop() async throws { Issue.record("Unexpected stop") }
}

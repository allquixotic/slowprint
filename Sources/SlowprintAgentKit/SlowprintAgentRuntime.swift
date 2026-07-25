import Foundation
import SlowprintAgentControl
import SlowprintCore
import SlowprintCUPS
import SlowprintEngine
import SlowprintIPP
import SlowprintPDF

public protocol AgentIPPServing: Sendable {
    func start(
        configuration: IPPServerConfiguration,
        processor: IPPRequestProcessor
    ) async throws -> IPPServerEndpoint
    func stop() async throws
}

public protocol AgentQueueManaging: Sendable {
    func ensure(_ registration: LocalPrinterRegistration) async throws
    func removeOwnedPrinter(named name: String) async throws
}

public protocol AgentPrintCoordinating: IPPServiceDelegate {
    func snapshots() async -> [SourceJobSnapshot]
    func shutdown() async
}

extension IPPHTTPServer: AgentIPPServing {}
extension PrintCoordinator: AgentPrintCoordinating {}

public actor CUPSAgentQueueManager: AgentQueueManaging {
    private let backend: CUPSLocalPrinterRegistrationBackend
    private let registrar: AutomaticQueueRegistrar<CUPSLocalPrinterRegistrationBackend>

    public init(backend: CUPSLocalPrinterRegistrationBackend = .init()) {
        self.backend = backend
        registrar = AutomaticQueueRegistrar(backend: backend)
    }

    public func ensure(_ registration: LocalPrinterRegistration) async throws {
        try await registrar.ensure(registration)
    }

    public func removeOwnedPrinter(named name: String) async throws {
        try await backend.removeOwnedPrinter(named: name)
        await registrar.invalidate()
    }
}

public enum SlowprintAgentRuntimeError: Error, LocalizedError, Sendable {
    case notRunning

    public var errorDescription: String? {
        switch self {
        case .notRunning: "The slowprint background agent is not ready."
        }
    }
}

public actor SlowprintAgentRuntime: SlowprintAgentRuntimeControlling {
    private let configurationStore: any ConfigurationPersisting
    private let listener: any AgentIPPServing
    private let queueManager: any AgentQueueManaging
    private let coordinator: any AgentPrintCoordinating
    private let printerService: IPPPrinterService
    private let queueDescriptorURL: URL
    private var port: Int?
    private var isStarting = false

    public init(
        configurationStore: any ConfigurationPersisting,
        listener: any AgentIPPServing,
        queueManager: any AgentQueueManaging,
        coordinator: any AgentPrintCoordinating,
        registry: IPPJobRegistry,
        serviceUUID: UUID,
        queueDescriptorURL: URL
    ) {
        self.configurationStore = configurationStore
        self.listener = listener
        self.queueManager = queueManager
        self.coordinator = coordinator
        self.queueDescriptorURL = queueDescriptorURL
        printerService = IPPPrinterService(
            serviceName: "slowprint",
            serviceUUID: serviceUUID,
            registry: registry,
            delegate: coordinator
        )
    }

    public static func live(
        configurationStore: JSONConfigurationStore,
        serviceUUID: UUID,
        queueDescriptorURL: URL
    ) -> SlowprintAgentRuntime {
        let registry = IPPJobRegistry()
        let coordinator = PrintCoordinator(
            configurationStore: configurationStore,
            catalog: CUPSPrinterCatalog(),
            capabilityProvider: CUPSPrinterCapabilityProvider(),
            destinationPrinter: CUPSDestinationPrinter(),
            slicer: PDFKitSlicer(),
            ippRegistry: registry
        )
        return SlowprintAgentRuntime(
            configurationStore: configurationStore,
            listener: IPPHTTPServer(),
            queueManager: CUPSAgentQueueManager(),
            coordinator: coordinator,
            registry: registry,
            serviceUUID: serviceUUID,
            queueDescriptorURL: queueDescriptorURL
        )
    }

    public func start() async throws {
        guard port == nil, !isStarting else {
            return
        }
        isStarting = true
        defer { isStarting = false }

        let configuration = await configurationStore.load()
        let endpoint = try await listener.start(
            configuration: IPPServerConfiguration(
                host: "127.0.0.1",
                port: 8_631,
                memoryBodyLimitBytes: configuration.memorySpoolLimitBytes
            ),
            processor: IPPRequestProcessor(service: printerService)
        )
        let deviceURI = "ipp://127.0.0.1:\(endpoint.port)\(endpoint.resourcePath)"
        await printerService.setPrinterURI(deviceURI)

        do {
            try await queueManager.ensure(
                LocalPrinterRegistration(
                    name: "slowprint",
                    deviceURI: deviceURI,
                    driverDescriptorURL: queueDescriptorURL
                )
            )
            port = endpoint.port
        } catch {
            try? await queueManager.removeOwnedPrinter(named: "slowprint")
            try? await listener.stop()
            throw error
        }
    }

    public func stop() async throws {
        guard port != nil else {
            return
        }

        await coordinator.shutdown()
        var firstError: Error?
        do {
            try await queueManager.removeOwnedPrinter(named: "slowprint")
        } catch {
            firstError = error
        }
        do {
            try await listener.stop()
        } catch {
            if firstError == nil {
                firstError = error
            }
        }
        port = nil
        if let firstError {
            throw firstError
        }
    }

    public func snapshot() async throws -> SlowprintAgentSnapshot {
        guard let port else {
            throw SlowprintAgentRuntimeError.notRunning
        }
        return SlowprintAgentSnapshot(
            port: port,
            jobs: await coordinator.snapshots()
        )
    }

    public func cancel(sourceJobID: SourceJobID) async throws {
        guard port != nil else {
            throw SlowprintAgentRuntimeError.notRunning
        }
        try await coordinator.cancel(sourceJobID: sourceJobID)
    }

    public func prepareForStop() async throws {
        try await stop()
    }
}

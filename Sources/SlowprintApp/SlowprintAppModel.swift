import Foundation
import Observation
import SlowprintAgentControl
import SlowprintCore
import SlowprintCUPS

@MainActor
@Observable
final class SlowprintAppModel {
    enum ServiceState: Equatable {
        case stopped
        case starting
        case stopping
        case running(port: Int)
        case failed(String)

        var label: String {
            switch self {
            case .stopped: "Stopped"
            case .starting: "Starting…"
            case .stopping: "Stopping…"
            case let .running(port): "Background service running on port \(port)"
            case .failed: "Needs attention"
            }
        }

        var isRunning: Bool {
            if case .running = self { true } else { false }
        }
    }

    var configuration = SlowprintConfiguration()
    var printers: [PrinterDescriptor] = []
    var settings: [PrinterSettingDescriptor] = []
    var jobs: [SourceJobSnapshot] = []
    var serviceState: ServiceState = .stopped
    var isRefreshing = false
    private(set) var isLoadingConfiguration = true
    var errorMessage: String?
    private(set) var isAgentRegistered = false

    var canStopService: Bool {
        isAgentRegistered || serviceState.isRunning || serviceState == .starting
    }

    @ObservationIgnored private let configurationStore: any ConfigurationPersisting
    @ObservationIgnored private let catalog: any PrinterCataloging
    @ObservationIgnored private let capabilityProvider: any PrinterCapabilityProviding
    @ObservationIgnored private let adapterRegistry = PrinterAdapterRegistry.standard
    @ObservationIgnored private let agentController: SlowprintAgentController
    @ObservationIgnored private let configurationSaveQueue: ConfigurationSaveQueue
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false

    convenience init() {
        let configurationURL = URL.applicationSupportDirectory
            .appending(component: "slowprint", directoryHint: .isDirectory)
            .appending(component: "configuration.json", directoryHint: .notDirectory)
        let store = JSONConfigurationStore(url: configurationURL)
        self.init(
            configurationStore: store,
            catalog: CUPSPrinterCatalog(),
            capabilityProvider: CUPSPrinterCapabilityProvider(),
            agentController: SlowprintAgentController(
                service: SystemAgentServiceRegistration(),
                client: SlowprintAgentXPCClient(),
                queueRemover: CUPSAgentQueueRemover(),
                intentStore: UserDefaultsAgentIntentStore()
            )
        )
    }

    init(
        configurationStore: any ConfigurationPersisting,
        catalog: any PrinterCataloging,
        capabilityProvider: any PrinterCapabilityProviding,
        agentController: SlowprintAgentController
    ) {
        self.configurationStore = configurationStore
        self.catalog = catalog
        self.capabilityProvider = capabilityProvider
        self.agentController = agentController
        configurationSaveQueue = ConfigurationSaveQueue(store: configurationStore)
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        configuration = await configurationStore.load()
        isLoadingConfiguration = false
        await refreshPrinters()
        await startServiceIfDesired()
        startPolling()
    }

    func refreshPrinters() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            printers = try await catalog.printers()
            if configuration.destinationID == nil {
                configuration.destinationID = printers.first?.id
                try await persistConfigurationAndWait()
            } else if let destinationID = configuration.destinationID,
                      !printers.contains(where: { $0.id == destinationID })
            {
                configuration.destinationID = printers.first?.id
                configuration.selectedValues = [:]
                try await persistConfigurationAndWait()
            }
            try await refreshSettings()
            try await refreshQueueGeometryIfRunning()
        } catch {
            report(error)
        }
    }

    func selectDestination(_ id: PrinterID?) async {
        guard !isRefreshing, configuration.destinationID != id else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        configuration.destinationID = id
        configuration.selectedValues = [:]
        do {
            try await persistConfigurationAndWait()
            try await refreshSettings()
            try await refreshQueueGeometryIfRunning()
        } catch {
            report(error)
        }
    }

    func setDelay(seconds: Double) {
        do {
            configuration.delay = try PacingDelay(seconds: seconds)
            persistConfiguration()
        } catch {
            report(error)
        }
    }

    func setPauseBasis(_ basis: PauseBasis) {
        configuration.pauseBasis = basis
        persistConfiguration()
    }

    func setDuplex(_ duplex: DuplexMode) {
        configuration.duplex = duplex
        persistConfiguration()
    }

    func setValue(_ value: String?, for setting: PrinterSettingDescriptor) {
        if let value {
            configuration.selectedValues[setting.id] = value
        } else {
            configuration.selectedValues.removeValue(forKey: setting.id)
        }
        persistConfiguration()
    }

    func startService() async {
        guard !serviceState.isRunning,
              serviceState != .starting,
              serviceState != .stopping
        else {
            return
        }
        serviceState = .starting
        do {
            let snapshot = try await agentController.start()
            try await agentController.refreshQueueGeometry()
            updateRegistrationStatus()
            apply(snapshot)
        } catch {
            updateRegistrationStatus()
            serviceState = .failed(error.localizedDescription)
            report(error)
        }
    }

    func stopService() async {
        guard serviceState != .stopping else { return }
        serviceState = .stopping
        do {
            try await agentController.stop()
            updateRegistrationStatus()
            serviceState = .stopped
        } catch {
            updateRegistrationStatus()
            serviceState = .failed(error.localizedDescription)
            report(error)
        }
    }

    func cancel(job: SourceJobSnapshot) async {
        do {
            try await agentController.cancel(sourceJobID: job.id)
            apply(try await agentController.snapshot())
        } catch {
            report(error)
        }
    }

    func dismissError() {
        errorMessage = nil
    }

    func prepareForTermination() async {
        pollingTask?.cancel()
        pollingTask = nil
        do {
            try await configurationSaveQueue.flush()
        } catch {
            report(error)
        }
    }

    private func refreshSettings() async throws {
        guard let destinationID = configuration.destinationID,
              let printer = printers.first(where: { $0.id == destinationID })
        else {
            settings = []
            return
        }
        let capabilities = try await capabilityProvider.capabilities(for: printer)
        settings = adapterRegistry.settings(for: capabilities)
        configuration = configuration.reconciled(
            printers: printers,
            settings: settings
        )
        try await persistConfigurationAndWait()
    }

    private func persistConfiguration() {
        let save = configurationSaveQueue.enqueue(configuration)
        Task { [weak self] in
            do {
                try await save.value
            } catch {
                self?.report(error)
            }
        }
    }

    private func persistConfigurationAndWait() async throws {
        try await configurationSaveQueue.enqueue(configuration).value
    }

    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task {
            while !Task.isCancelled {
                await refreshAgentSnapshot()
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
            }
        }
    }

    private func startServiceIfDesired() async {
        serviceState = .starting
        do {
            guard let snapshot = try await agentController.startIfDesired() else {
                updateRegistrationStatus()
                serviceState = .stopped
                return
            }
            try await agentController.refreshQueueGeometry()
            updateRegistrationStatus()
            apply(snapshot)
        } catch {
            updateRegistrationStatus()
            serviceState = .failed(error.localizedDescription)
            report(error)
        }
    }

    private func refreshAgentSnapshot() async {
        let registrationStatus = agentController.registrationStatus
        isAgentRegistered = registrationStatus == .enabled
            || registrationStatus == .requiresApproval
        switch registrationStatus {
        case .enabled:
            do {
                apply(try await agentController.snapshot())
            } catch {
                if serviceState.isRunning, serviceState != .stopping {
                    serviceState = .starting
                }
            }
        case .notRegistered:
            serviceState = .stopped
        case .requiresApproval:
            serviceState = .failed(
                SlowprintAgentControlError.requiresApproval.localizedDescription
            )
        case .notFound:
            serviceState = .failed(
                SlowprintAgentControlError.serviceNotFound.localizedDescription
            )
        }
    }

    private func updateRegistrationStatus() {
        let status = agentController.registrationStatus
        isAgentRegistered = status == .enabled || status == .requiresApproval
    }

    private func refreshQueueGeometryIfRunning() async throws {
        guard serviceState.isRunning else { return }
        try await agentController.refreshQueueGeometry()
    }

    private func apply(_ snapshot: SlowprintAgentSnapshot) {
        jobs = snapshot.jobs
        serviceState = .running(port: snapshot.port)
    }

    private func report(_ error: Error) {
        errorMessage = error.localizedDescription
    }
}

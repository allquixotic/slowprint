import Foundation
import Observation
import ServiceManagement
import SlowprintCore
import SlowprintCUPS
import SlowprintEngine
import SlowprintIPP
import SlowprintPDF

@MainActor
@Observable
final class SlowprintAppModel {
    enum ServiceState: Equatable {
        case stopped
        case starting
        case running(port: Int)
        case failed(String)

        var label: String {
            switch self {
            case .stopped: "Stopped"
            case .starting: "Starting…"
            case let .running(port): "Running on port \(port)"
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
    var errorMessage: String?
    var launchAtLogin = false

    @ObservationIgnored private let configurationStore: JSONConfigurationStore
    @ObservationIgnored private let catalog = CUPSPrinterCatalog()
    @ObservationIgnored private let capabilityProvider = CUPSPrinterCapabilityProvider()
    @ObservationIgnored private let adapterRegistry = PrinterAdapterRegistry.standard
    @ObservationIgnored private let registry = IPPJobRegistry()
    @ObservationIgnored private let server = IPPHTTPServer()
    @ObservationIgnored private let publisher = BonjourPrinterPublisher()
    @ObservationIgnored private let queueRegistrar = AutomaticQueueRegistrar(
        backend: CUPSLocalPrinterRegistrationBackend()
    )
    @ObservationIgnored private let coordinator: PrintCoordinator
    @ObservationIgnored private let printerService: IPPPrinterService
    @ObservationIgnored private let serviceUUID: UUID
    @ObservationIgnored private var servicePort: Int
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false

    init() {
        let configurationURL = URL.applicationSupportDirectory
            .appending(component: "slowprint", directoryHint: .isDirectory)
            .appending(component: "configuration.json", directoryHint: .notDirectory)
        let store = JSONConfigurationStore(url: configurationURL)
        configurationStore = store

        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: "slowprint.serviceUUID"),
           let uuid = UUID(uuidString: stored)
        {
            serviceUUID = uuid
        } else {
            let uuid = UUID()
            serviceUUID = uuid
            defaults.set(uuid.uuidString.lowercased(), forKey: "slowprint.serviceUUID")
        }
        let storedPort = defaults.integer(forKey: "slowprint.servicePort")
        servicePort = (1 ... 65_535).contains(storedPort) ? storedPort : 0

        let newCoordinator = PrintCoordinator(
            configurationStore: store,
            catalog: catalog,
            capabilityProvider: capabilityProvider,
            destinationPrinter: CUPSDestinationPrinter(),
            slicer: PDFKitSlicer(),
            ippRegistry: registry
        )
        coordinator = newCoordinator
        printerService = IPPPrinterService(
            serviceName: "slowprint",
            serviceUUID: serviceUUID,
            registry: registry,
            delegate: newCoordinator
        )
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        configuration = await configurationStore.load()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        await refreshPrinters()
        await startService()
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
                try await configurationStore.save(configuration)
            } else if let destinationID = configuration.destinationID,
                      !printers.contains(where: { $0.id == destinationID })
            {
                configuration.destinationID = printers.first?.id
                configuration.selectedValues = [:]
                try await configurationStore.save(configuration)
            }
            try await refreshSettings()
        } catch {
            report(error)
        }
    }

    func selectDestination(_ id: PrinterID?) async {
        guard configuration.destinationID != id else { return }
        configuration.destinationID = id
        configuration.selectedValues = [:]
        do {
            try await configurationStore.save(configuration)
            try await refreshSettings()
        } catch {
            report(error)
        }
    }

    func setDelay(seconds: Double) async {
        do {
            configuration.delay = try PacingDelay(seconds: seconds)
            try await configurationStore.save(configuration)
        } catch {
            report(error)
        }
    }

    func setPauseBasis(_ basis: PauseBasis) async {
        configuration.pauseBasis = basis
        await persistConfiguration()
    }

    func setDuplex(_ duplex: DuplexMode) async {
        configuration.duplex = duplex
        await persistConfiguration()
    }

    func setValue(_ value: String?, for setting: PrinterSettingDescriptor) async {
        if let value {
            configuration.selectedValues[setting.id] = value
        } else {
            configuration.selectedValues.removeValue(forKey: setting.id)
        }
        await persistConfiguration()
    }

    func startService() async {
        guard !serviceState.isRunning, serviceState != .starting else { return }
        serviceState = .starting
        do {
            let endpoint = try await server.start(
                configuration: IPPServerConfiguration(
                    port: servicePort,
                    memoryBodyLimitBytes: configuration.memorySpoolLimitBytes
                ),
                processor: IPPRequestProcessor(service: printerService)
            )
            if servicePort == 0 {
                servicePort = endpoint.port
                UserDefaults.standard.set(endpoint.port, forKey: "slowprint.servicePort")
            }
            let deviceURI = "ipp://localhost:\(endpoint.port)\(endpoint.resourcePath)"
            await printerService.setPrinterURI(deviceURI)
            try await queueRegistrar.ensure(
                LocalPrinterRegistration(
                    name: "slowprint",
                    deviceURI: deviceURI
                )
            )
            publisher.publish(
                name: configuration.serviceName,
                port: endpoint.port,
                uuid: serviceUUID
            )
            serviceState = .running(port: endpoint.port)
        } catch {
            publisher.stop()
            do {
                try await server.stop()
            } catch {
                report(error)
            }
            await queueRegistrar.invalidate()
            serviceState = .failed(error.localizedDescription)
            report(error)
        }
    }

    func stopService() async {
        publisher.stop()
        do {
            try await server.stop()
            await queueRegistrar.invalidate()
            serviceState = .stopped
        } catch {
            serviceState = .failed(error.localizedDescription)
            report(error)
        }
    }

    func cancel(job: SourceJobSnapshot) async {
        do {
            try await coordinator.cancel(sourceJobID: job.id)
            jobs = await coordinator.snapshots()
        } catch {
            report(error)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) async {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try await SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            report(error)
        }
    }

    func dismissError() {
        errorMessage = nil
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
        try await configurationStore.save(configuration)
    }

    private func persistConfiguration() async {
        do {
            try await configurationStore.save(configuration)
        } catch {
            report(error)
        }
    }

    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task {
            while !Task.isCancelled {
                jobs = await coordinator.snapshots()
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
            }
        }
    }

    private func report(_ error: Error) {
        errorMessage = error.localizedDescription
    }
}

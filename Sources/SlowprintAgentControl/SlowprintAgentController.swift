import ServiceManagement
import SlowprintCUPS
import SlowprintCore

@MainActor
public final class SlowprintAgentController {
    private let service: any AgentServiceRegistering
    private let client: any AgentXPCCommunicating
    private let queueRemover: any AgentQueueRemoving
    private let intentStore: any AgentIntentStoring
    private let readinessAttempts: Int
    private let readinessDelay: Duration

    public init(
        service: any AgentServiceRegistering,
        client: any AgentXPCCommunicating,
        queueRemover: any AgentQueueRemoving,
        intentStore: any AgentIntentStoring,
        readinessAttempts: Int = 40,
        readinessDelay: Duration = .milliseconds(125)
    ) {
        self.service = service
        self.client = client
        self.queueRemover = queueRemover
        self.intentStore = intentStore
        self.readinessAttempts = max(readinessAttempts, 1)
        self.readinessDelay = readinessDelay
    }

    public var registrationStatus: AgentRegistrationStatus {
        service.status
    }

    public var wantsAgentEnabled: Bool {
        intentStore.isEnabled
    }

    public func startIfDesired() async throws -> SlowprintAgentSnapshot? {
        guard intentStore.isEnabled else {
            if service.status != .notRegistered {
                try await stop()
            } else {
                try await queueRemover.removeOwnedPrinter(named: "slowprint")
            }
            return nil
        }
        return try await start()
    }

    @discardableResult
    public func start() async throws -> SlowprintAgentSnapshot {
        intentStore.isEnabled = true
        switch service.status {
        case .notRegistered, .notFound:
            try await service.register()
        case .enabled:
            do {
                return try await waitUntilReady()
            } catch {
                // SMAppService requires re-registration after an embedded
                // helper or its plist changes during an app upgrade.
                try? await client.prepareForStop()
                try await service.unregister()
                try await service.register()
            }
        case .requiresApproval:
            throw SlowprintAgentControlError.requiresApproval
        }
        return try await waitUntilReady()
    }

    public func stop() async throws {
        intentStore.isEnabled = false

        if service.status != .notRegistered {
            // Graceful preparation lets the agent cancel owned work, remove its
            // queue, and release the listener before launchd terminates it.
            try? await client.prepareForStop()
            try await service.unregister()
        }

        // This idempotent fallback also handles a crashed or unreachable agent.
        try await queueRemover.removeOwnedPrinter(named: "slowprint")
    }

    public func snapshot() async throws -> SlowprintAgentSnapshot {
        try await client.snapshot()
    }

    public func refreshQueueGeometry() async throws {
        try await client.refreshQueueGeometry()
    }

    public func cancel(sourceJobID: SourceJobID) async throws {
        try await client.cancel(sourceJobID: sourceJobID)
    }

    private func waitUntilReady() async throws -> SlowprintAgentSnapshot {
        var lastError: Error?
        for _ in 0 ..< readinessAttempts {
            do {
                return try await client.snapshot()
            } catch {
                lastError = error
                try await Task.sleep(for: readinessDelay)
            }
        }
        throw SlowprintAgentControlError.unavailable(
            lastError?.localizedDescription ?? "timed out while starting"
        )
    }
}

@MainActor
public final class SystemAgentServiceRegistration: AgentServiceRegistering {
    private let service: SMAppService

    public init(plistName: String = slowprintAgentPlistName) {
        service = SMAppService.agent(plistName: plistName)
    }

    public var status: AgentRegistrationStatus {
        switch service.status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }

    public func register() async throws {
        try service.register()
    }

    public func unregister() async throws {
        try await service.unregister()
    }

    public static func openApprovalSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

@MainActor
public final class UserDefaultsAgentIntentStore: AgentIntentStoring {
    private let defaults: UserDefaults
    private let key: String
    private let defaultValue: Bool

    public init(
        defaults: UserDefaults = .standard,
        key: String = "slowprint.agentEnabled",
        defaultValue: Bool = true
    ) {
        self.defaults = defaults
        self.key = key
        self.defaultValue = defaultValue
    }

    public var isEnabled: Bool {
        get {
            guard defaults.object(forKey: key) != nil else {
                return defaultValue
            }
            return defaults.bool(forKey: key)
        }
        set {
            defaults.set(newValue, forKey: key)
        }
    }
}

public struct CUPSAgentQueueRemover: AgentQueueRemoving {
    private let backend: CUPSLocalPrinterRegistrationBackend

    public init(backend: CUPSLocalPrinterRegistrationBackend = .init()) {
        self.backend = backend
    }

    public func removeOwnedPrinter(named name: String) async throws {
        try await backend.removeOwnedPrinter(named: name)
    }
}

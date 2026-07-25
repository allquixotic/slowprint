import CCUPSBridge
import Foundation

public struct LocalPrinterRegistration: Equatable, Sendable {
    public let name: String
    public let deviceURI: String
    public let driverDescriptorURL: URL

    public init(name: String, deviceURI: String, driverDescriptorURL: URL) {
        self.name = name
        self.deviceURI = deviceURI
        self.driverDescriptorURL = driverDescriptorURL
    }
}

public protocol LocalPrinterRegistrationBackend: Sendable {
    func ensureLocalPrinter(_ registration: LocalPrinterRegistration) async throws
}

/// Avoids duplicate work within a process while leaving restart idempotency to CUPS.
public actor AutomaticQueueRegistrar<Backend: LocalPrinterRegistrationBackend> {
    private let backend: Backend
    private var lastSuccessfulRegistration: LocalPrinterRegistration?

    public init(backend: Backend) {
        self.backend = backend
    }

    public func ensure(_ registration: LocalPrinterRegistration) async throws {
        guard registration != lastSuccessfulRegistration else { return }
        try await backend.ensureLocalPrinter(registration)
        lastSuccessfulRegistration = registration
    }

    /// Re-check CUPS after a stop in case the queue was changed externally.
    public func invalidate() {
        lastSuccessfulRegistration = nil
    }
}

public struct CUPSLocalPrinterRegistrationBackend: LocalPrinterRegistrationBackend {
    public init() {}

    public func ensureLocalPrinter(_ registration: LocalPrinterRegistration) async throws {
        try await Task.detached(priority: .utility) {
            var errorPointer: UnsafeMutablePointer<CChar>?
            defer {
                sp_free_error(errorPointer)
            }

            let succeeded = registration.name.withCString { name in
                registration.deviceURI.withCString { deviceURI in
                    registration.driverDescriptorURL.path.withCString { ppdPath in
                        sp_ensure_local_printer(
                            name,
                            deviceURI,
                            ppdPath,
                            &errorPointer
                        )
                    }
                }
            }
            guard succeeded != 0 else {
                throw CUPSBridgeSupport.bridgeError(errorPointer)
            }
        }.value
    }

    public func removeOwnedPrinter(named name: String) async throws {
        try await Task.detached(priority: .utility) {
            var errorPointer: UnsafeMutablePointer<CChar>?
            defer {
                sp_free_error(errorPointer)
            }

            let succeeded = name.withCString { printerName in
                sp_remove_owned_local_printer(printerName, &errorPointer)
            }
            guard succeeded != 0 else {
                throw CUPSBridgeSupport.bridgeError(errorPointer)
            }
        }.value
    }
}

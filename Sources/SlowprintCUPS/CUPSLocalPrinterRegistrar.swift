import CCUPSBridge
import Foundation

public struct LocalPrinterRegistration: Equatable, Sendable {
    public let name: String
    public let deviceURI: String

    public init(name: String, deviceURI: String) {
        self.name = name
        self.deviceURI = deviceURI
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

    /// The temporary CUPS queue can disappear while the IPP service is stopped.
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
                    sp_ensure_local_printer(name, deviceURI, &errorPointer)
                }
            }
            guard succeeded != 0 else {
                throw CUPSBridgeSupport.bridgeError(errorPointer)
            }
        }.value
    }
}

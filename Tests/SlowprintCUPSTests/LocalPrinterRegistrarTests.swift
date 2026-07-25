import Foundation
import Testing
@testable import SlowprintCUPS

@Test
func automaticQueueRegistrationIsIdempotentAndTracksChanges() async throws {
    let backend = RecordingRegistrationBackend()
    let registrar = AutomaticQueueRegistrar(backend: backend)
    let initial = LocalPrinterRegistration(
        name: "slowprint",
        deviceURI: "ipp://localhost:8631/ipp/print",
        driverDescriptorURL: URL(fileURLWithPath: "/tmp/slowprint.ppd")
    )
    let changed = LocalPrinterRegistration(
        name: "slowprint",
        deviceURI: "ipp://localhost:8632/ipp/print",
        driverDescriptorURL: URL(fileURLWithPath: "/tmp/slowprint.ppd")
    )

    try await registrar.ensure(initial)
    try await registrar.ensure(initial)
    try await registrar.ensure(changed)
    await registrar.invalidate()
    try await registrar.ensure(changed)

    #expect(await backend.recorded() == [initial, changed, changed])
}

@Test
func failedQueueRegistrationCanBeRetried() async throws {
    let backend = FailsOnceRegistrationBackend()
    let registrar = AutomaticQueueRegistrar(backend: backend)
    let registration = LocalPrinterRegistration(
        name: "slowprint",
        deviceURI: "ipp://localhost:8631/ipp/print",
        driverDescriptorURL: URL(fileURLWithPath: "/tmp/slowprint.ppd")
    )

    await #expect(throws: MockRegistrationError.expected) {
        try await registrar.ensure(registration)
    }
    try await registrar.ensure(registration)

    #expect(await backend.attemptCount() == 2)
}

private actor RecordingRegistrationBackend: LocalPrinterRegistrationBackend {
    private var registrations: [LocalPrinterRegistration] = []

    func ensureLocalPrinter(_ registration: LocalPrinterRegistration) async throws {
        registrations.append(registration)
    }

    func recorded() -> [LocalPrinterRegistration] {
        registrations
    }
}

private enum MockRegistrationError: Error {
    case expected
}

private actor FailsOnceRegistrationBackend: LocalPrinterRegistrationBackend {
    private var attempts = 0

    func ensureLocalPrinter(_ registration: LocalPrinterRegistration) async throws {
        _ = registration
        attempts += 1
        if attempts == 1 {
            throw MockRegistrationError.expected
        }
    }

    func attemptCount() -> Int {
        attempts
    }
}

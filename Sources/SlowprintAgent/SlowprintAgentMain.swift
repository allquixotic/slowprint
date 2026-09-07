import Darwin
import Dispatch
import Foundation
import OSLog
import SlowprintAgentControl
import SlowprintAgentKit
import SlowprintCore

/// Keeps process-owned services alive while the async entry point is suspended.
///
/// An async `@main` can unwind independently of a dispatch main loop. Retaining
/// these objects beside a continuation that remains suspended gives launchd a
/// stable, long-lived process without blocking a cooperative executor thread.
private final class AgentProcessLifetime: @unchecked Sendable {
    private let xpcServer: SlowprintAgentXPCServer
    private let signalSources: [DispatchSourceSignal]
    private var continuation: CheckedContinuation<Void, Never>?

    init(
        xpcServer: SlowprintAgentXPCServer,
        signalSources: [DispatchSourceSignal]
    ) {
        self.xpcServer = xpcServer
        self.signalSources = signalSources
    }

    func waitForever() async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }
}

@main
enum SlowprintAgentMain {
    private static let logger = Logger(
        subsystem: "com.allquixotic.slowprint",
        category: "agent"
    )

    static func main() async {
        do {
            let applicationSupportURL = URL.applicationSupportDirectory
                .appending(component: "slowprint", directoryHint: .isDirectory)
            let configurationURL = applicationSupportURL
                .appending(
                    component: "configuration.json",
                    directoryHint: .notDirectory
                )
            let runtime = SlowprintAgentRuntime.live(
                configurationStore: JSONConfigurationStore(url: configurationURL),
                serviceUUID: serviceUUID(),
                generatedQueueDescriptorURL: applicationSupportURL.appending(
                    component: "slowprint-destination.ppd",
                    directoryHint: .notDirectory
                )
            )
            let xpcServer = SlowprintAgentXPCServer(runtime: runtime)
            let signalSources = installSignalHandlers(runtime: runtime)

            xpcServer.resume()
            try await runtime.start()
            logger.info("slowprint background agent is ready")

            let lifetime = AgentProcessLifetime(
                xpcServer: xpcServer,
                signalSources: signalSources
            )
            await lifetime.waitForever()
        } catch {
            logger.fault(
                "slowprint background agent failed: \(error.localizedDescription, privacy: .public)"
            )
            exit(EXIT_FAILURE)
        }
    }

    private static func serviceUUID() -> UUID {
        let defaults = UserDefaults.standard
        // Before the helper had its own bundle identity, this UUID lived in
        // the GUI's defaults domain. Keep the advertised printer identity
        // stable across that packaging migration.
        defaults.addSuite(named: "com.allquixotic.slowprint")
        if let stored = defaults.string(forKey: "slowprint.serviceUUID"),
           let value = UUID(uuidString: stored)
        {
            return value
        }
        let value = UUID()
        defaults.set(
            value.uuidString.lowercased(),
            forKey: "slowprint.serviceUUID"
        )
        return value
    }

    private static func installSignalHandlers(
        runtime: SlowprintAgentRuntime
    ) -> [DispatchSourceSignal] {
        [SIGTERM, SIGINT].map { signalNumber in
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(
                signal: signalNumber,
                queue: .global(qos: .utility)
            )
            source.setEventHandler {
                Task {
                    try? await runtime.stop()
                    exit(EXIT_SUCCESS)
                }
            }
            source.resume()
            return source
        }
    }
}

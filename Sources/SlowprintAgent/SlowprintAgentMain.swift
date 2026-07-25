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
            let resourcesURL = try appResourcesURL()
            let queueDescriptorURL = resourcesURL.appending(
                component: "slowprint.ppd",
                directoryHint: .notDirectory
            )
            guard FileManager.default.isReadableFile(
                atPath: queueDescriptorURL.path
            ) else {
                throw AgentBootstrapError.missingQueueDescriptor
            }

            let configurationURL = URL.applicationSupportDirectory
                .appending(component: "slowprint", directoryHint: .isDirectory)
                .appending(
                    component: "configuration.json",
                    directoryHint: .notDirectory
                )
            let runtime = SlowprintAgentRuntime.live(
                configurationStore: JSONConfigurationStore(url: configurationURL),
                serviceUUID: serviceUUID(),
                queueDescriptorURL: queueDescriptorURL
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

    private static func appResourcesURL() throws -> URL {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        guard size > 0 else {
            throw AgentBootstrapError.missingExecutablePath
        }
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else {
            throw AgentBootstrapError.missingExecutablePath
        }
        let executablePath = String(
            decoding: buffer
                .prefix { $0 != 0 }
                .map { UInt8(bitPattern: $0) },
            as: UTF8.self
        )
        let executableURL = URL(
            fileURLWithPath: executablePath
        ).resolvingSymlinksInPath()
        return executableURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(component: "Resources", directoryHint: .isDirectory)
    }

    private static func serviceUUID() -> UUID {
        let defaults = UserDefaults.standard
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

private enum AgentBootstrapError: Error, LocalizedError {
    case missingExecutablePath
    case missingQueueDescriptor

    var errorDescription: String? {
        switch self {
        case .missingExecutablePath:
            "The background agent executable path is unavailable."
        case .missingQueueDescriptor:
            "The background agent cannot find slowprint.ppd."
        }
    }
}

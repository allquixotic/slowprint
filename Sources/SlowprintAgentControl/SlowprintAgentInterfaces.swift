import Foundation
import SlowprintCore

public let slowprintAgentMachServiceName = "com.allquixotic.slowprint.agent"
public let slowprintAgentPlistName = "com.allquixotic.slowprint.agent.plist"

public struct SlowprintAgentSnapshot: Codable, Sendable {
    public let protocolVersion: Int
    public let port: Int
    public let jobs: [SourceJobSnapshot]

    public init(
        protocolVersion: Int = 2,
        port: Int,
        jobs: [SourceJobSnapshot]
    ) {
        self.protocolVersion = protocolVersion
        self.port = port
        self.jobs = jobs
    }
}

public protocol SlowprintAgentRuntimeControlling: Sendable {
    func snapshot() async throws -> SlowprintAgentSnapshot
    func refreshQueueGeometry() async throws
    func cancel(sourceJobID: SourceJobID) async throws
    func prepareForStop() async throws
}

public protocol AgentXPCCommunicating: Sendable {
    func snapshot() async throws -> SlowprintAgentSnapshot
    func refreshQueueGeometry() async throws
    func cancel(sourceJobID: SourceJobID) async throws
    func prepareForStop() async throws
}

public protocol AgentQueueRemoving: Sendable {
    func removeOwnedPrinter(named name: String) async throws
}

public enum AgentRegistrationStatus: Equatable, Sendable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
}

@MainActor
public protocol AgentServiceRegistering: AnyObject {
    var status: AgentRegistrationStatus { get }
    func register() async throws
    func unregister() async throws
}

@MainActor
public protocol AgentIntentStoring: AnyObject {
    var isEnabled: Bool { get set }
}

public enum SlowprintAgentControlError: Error, LocalizedError, Sendable {
    case requiresApproval
    case serviceNotFound
    case unavailable(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .requiresApproval:
            "Allow slowprint under System Settings > General > Login Items, then try again."
        case .serviceNotFound:
            "The slowprint background agent is missing from the app bundle."
        case let .unavailable(message):
            "The slowprint background agent is unavailable: \(message)"
        case .invalidResponse:
            "The slowprint background agent returned an invalid response."
        }
    }
}

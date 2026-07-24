import Foundation

public enum CUPSError: Error, LocalizedError, Sendable {
    case operation(String)
    case invalidBridgeData(String)
    case invalidJobID(String)

    public var errorDescription: String? {
        switch self {
        case let .operation(message): message
        case let .invalidBridgeData(message): "Invalid CUPS bridge data: \(message)"
        case let .invalidJobID(value): "Invalid CUPS job ID: \(value)"
        }
    }
}

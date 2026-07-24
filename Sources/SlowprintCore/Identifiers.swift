import Foundation

public protocol StringIdentifier:
    Codable, CustomStringConvertible, Hashable, Identifiable, RawRepresentable, Sendable
where RawValue == String, ID == String {}

extension StringIdentifier {
    public var description: String { rawValue }
    public var id: String { rawValue }
}

public struct PrinterID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public struct SourceJobID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static func random() -> Self {
        Self(rawValue: UUID().uuidString.lowercased())
    }
}

public struct DestinationJobID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public struct PrinterSettingID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

public struct PrinterAdapterID: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

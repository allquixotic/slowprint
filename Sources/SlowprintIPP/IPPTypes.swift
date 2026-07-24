import Foundation

public struct IPPVersion: Equatable, Sendable {
    public let major: UInt8
    public let minor: UInt8

    public init(major: UInt8 = 2, minor: UInt8 = 0) {
        self.major = major
        self.minor = minor
    }

    public static let v2 = Self()
}

public enum IPPOperation: UInt16, CaseIterable, Sendable {
    case printJob = 0x0002
    case validateJob = 0x0004
    case cancelJob = 0x0008
    case getJobAttributes = 0x0009
    case getJobs = 0x000A
    case getPrinterAttributes = 0x000B
    case identifyPrinter = 0x003C
}

public enum IPPStatus: UInt16, Sendable {
    case successfulOK = 0x0000
    case successfulOKIgnoredOrSubstituted = 0x0001
    case clientErrorBadRequest = 0x0400
    case clientErrorForbidden = 0x0401
    case clientErrorNotFound = 0x0406
    case clientErrorNotPossible = 0x0404
    case clientErrorDocumentFormatNotSupported = 0x040A
    case clientErrorAttributesOrValuesNotSupported = 0x040B
    case serverErrorInternalError = 0x0500
    case serverErrorOperationNotSupported = 0x0501
    case serverErrorServiceUnavailable = 0x0502
}

public enum IPPGroupTag: UInt8, Sendable {
    case operationAttributes = 0x01
    case jobAttributes = 0x02
    case printerAttributes = 0x04
    case unsupportedAttributes = 0x05
}

public enum IPPValueTag: UInt8, Sendable {
    case unsupported = 0x10
    case unknown = 0x12
    case noValue = 0x13
    case integer = 0x21
    case boolean = 0x22
    case enumeration = 0x23
    case octetString = 0x30
    case dateTime = 0x31
    case resolution = 0x32
    case rangeOfInteger = 0x33
    case beginCollection = 0x34
    case textWithLanguage = 0x35
    case nameWithLanguage = 0x36
    case endCollection = 0x37
    case textWithoutLanguage = 0x41
    case nameWithoutLanguage = 0x42
    case keyword = 0x44
    case uri = 0x45
    case uriScheme = 0x46
    case charset = 0x47
    case naturalLanguage = 0x48
    case mimeMediaType = 0x49
    case memberAttributeName = 0x4A

    public var isString: Bool {
        switch self {
        case .textWithoutLanguage, .nameWithoutLanguage, .keyword, .uri,
             .uriScheme, .charset, .naturalLanguage, .mimeMediaType,
             .memberAttributeName:
            true
        default:
            false
        }
    }
}

public enum IPPValue: Equatable, Sendable {
    case integer(Int32)
    case boolean(Bool)
    case string(String)
    case bytes(Data)
    case range(ClosedRange<Int32>)
    case empty
}

public struct IPPAttribute: Equatable, Sendable {
    public let name: String
    public let tag: IPPValueTag
    public let values: [IPPValue]

    public init(name: String, tag: IPPValueTag, values: [IPPValue]) {
        precondition(!name.isEmpty)
        precondition(!values.isEmpty)
        self.name = name
        self.tag = tag
        self.values = values
    }

    public init(name: String, tag: IPPValueTag, string: String) {
        self.init(name: name, tag: tag, values: [.string(string)])
    }

    public init(name: String, tag: IPPValueTag, strings: [String]) {
        self.init(name: name, tag: tag, values: strings.map(IPPValue.string))
    }

    public init(name: String, tag: IPPValueTag, integer: Int32) {
        self.init(name: name, tag: tag, values: [.integer(integer)])
    }

    public init(name: String, tag: IPPValueTag, integers: [Int32]) {
        self.init(name: name, tag: tag, values: integers.map(IPPValue.integer))
    }

    public init(name: String, boolean: Bool) {
        self.init(name: name, tag: .boolean, values: [.boolean(boolean)])
    }

    public var firstString: String? {
        guard case let .string(value) = values.first else { return nil }
        return value
    }

    public var firstInteger: Int32? {
        guard case let .integer(value) = values.first else { return nil }
        return value
    }
}

public struct IPPAttributeGroup: Equatable, Sendable {
    public let tag: IPPGroupTag
    public let attributes: [IPPAttribute]

    public init(tag: IPPGroupTag, attributes: [IPPAttribute]) {
        self.tag = tag
        self.attributes = attributes
    }

    public subscript(name: String) -> IPPAttribute? {
        attributes.first { $0.name == name }
    }
}

public struct IPPMessage: Equatable, Sendable {
    public let version: IPPVersion
    public let code: UInt16
    public let requestID: UInt32
    public let groups: [IPPAttributeGroup]
    public let document: Data

    public init(
        version: IPPVersion = .v2,
        code: UInt16,
        requestID: UInt32,
        groups: [IPPAttributeGroup],
        document: Data = Data()
    ) {
        self.version = version
        self.code = code
        self.requestID = requestID
        self.groups = groups
        self.document = document
    }

    public func attribute(named name: String) -> IPPAttribute? {
        groups.lazy.compactMap { $0[name] }.first
    }
}

public enum IPPCodecError: Error, Equatable, LocalizedError, Sendable {
    case truncated(offset: Int)
    case unknownGroupTag(UInt8)
    case unknownValueTag(UInt8)
    case invalidUTF8
    case invalidValue(tag: IPPValueTag, length: Int)
    case missingAttributeName
    case valueTypeMismatch(tag: IPPValueTag)
    case oversizedField(Int)

    public var errorDescription: String? {
        switch self {
        case let .truncated(offset): "Truncated IPP message at byte \(offset)."
        case let .unknownGroupTag(tag): "Unknown IPP group tag 0x\(String(tag, radix: 16))."
        case let .unknownValueTag(tag): "Unknown IPP value tag 0x\(String(tag, radix: 16))."
        case .invalidUTF8: "IPP field is not valid UTF-8."
        case let .invalidValue(tag, length):
            "IPP \(tag) value has invalid length \(length)."
        case .missingAttributeName: "IPP repeated value has no preceding attribute name."
        case let .valueTypeMismatch(tag): "Value does not match IPP tag \(tag)."
        case let .oversizedField(size): "IPP field exceeds UInt16 length: \(size)."
        }
    }
}

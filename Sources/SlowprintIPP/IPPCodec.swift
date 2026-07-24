import Foundation

public enum IPPCodec {
    public static func decode(_ data: Data) throws -> IPPMessage {
        var cursor = Cursor(data: data)
        let version = IPPVersion(major: try cursor.byte(), minor: try cursor.byte())
        let code = try cursor.uint16()
        let requestID = try cursor.uint32()
        var groups: [IPPAttributeGroup] = []
        var currentTag: IPPGroupTag?
        var currentAttributes: [IPPAttribute] = []
        var lastName: String?

        while true {
            let marker = try cursor.byte()
            if marker == 0x03 {
                if let currentTag {
                    groups.append(
                        IPPAttributeGroup(tag: currentTag, attributes: currentAttributes)
                    )
                }
                break
            }

            if let groupTag = IPPGroupTag(rawValue: marker) {
                if let currentTag {
                    groups.append(
                        IPPAttributeGroup(tag: currentTag, attributes: currentAttributes)
                    )
                }
                currentTag = groupTag
                currentAttributes = []
                lastName = nil
                continue
            }

            guard currentTag != nil else {
                throw IPPCodecError.unknownGroupTag(marker)
            }
            guard let valueTag = IPPValueTag(rawValue: marker) else {
                throw IPPCodecError.unknownValueTag(marker)
            }

            let nameLength = Int(try cursor.uint16())
            let name: String
            if nameLength == 0 {
                guard let lastName else { throw IPPCodecError.missingAttributeName }
                name = lastName
            } else {
                name = try cursor.string(length: nameLength)
                lastName = name
            }

            let valueLength = Int(try cursor.uint16())
            let valueData = try cursor.data(length: valueLength)
            let value = try decodeValue(tag: valueTag, data: valueData)

            if nameLength == 0,
               let index = currentAttributes.indices.last,
               currentAttributes[index].name == name,
               currentAttributes[index].tag == valueTag
            {
                let existing = currentAttributes[index]
                currentAttributes[index] = IPPAttribute(
                    name: existing.name,
                    tag: existing.tag,
                    values: existing.values + [value]
                )
            } else {
                currentAttributes.append(
                    IPPAttribute(name: name, tag: valueTag, values: [value])
                )
            }
        }

        return IPPMessage(
            version: version,
            code: code,
            requestID: requestID,
            groups: groups,
            document: cursor.remainingData()
        )
    }

    public static func encode(_ message: IPPMessage) throws -> Data {
        var output = Data()
        output.reserveCapacity(256 + message.document.count)
        output.append(message.version.major)
        output.append(message.version.minor)
        append(message.code, to: &output)
        append(message.requestID, to: &output)

        for group in message.groups {
            output.append(group.tag.rawValue)
            for attribute in group.attributes {
                let nameData = Data(attribute.name.utf8)
                guard nameData.count <= Int(UInt16.max) else {
                    throw IPPCodecError.oversizedField(nameData.count)
                }
                for (index, value) in attribute.values.enumerated() {
                    output.append(attribute.tag.rawValue)
                    if index == 0 {
                        append(UInt16(nameData.count), to: &output)
                        output.append(nameData)
                    } else {
                        append(UInt16(0), to: &output)
                    }
                    let valueData = try encodeValue(value, tag: attribute.tag)
                    guard valueData.count <= Int(UInt16.max) else {
                        throw IPPCodecError.oversizedField(valueData.count)
                    }
                    append(UInt16(valueData.count), to: &output)
                    output.append(valueData)
                }
            }
        }

        output.append(0x03)
        output.append(message.document)
        return output
    }

    private static func decodeValue(tag: IPPValueTag, data: Data) throws -> IPPValue {
        if tag.isString {
            guard let value = String(data: data, encoding: .utf8) else {
                throw IPPCodecError.invalidUTF8
            }
            return .string(value)
        }

        switch tag {
        case .integer, .enumeration:
            guard data.count == 4 else {
                throw IPPCodecError.invalidValue(tag: tag, length: data.count)
            }
            return .integer(Int32(bitPattern: readUInt32(data)))
        case .boolean:
            guard data.count == 1 else {
                throw IPPCodecError.invalidValue(tag: tag, length: data.count)
            }
            return .boolean(data[data.startIndex] != 0)
        case .rangeOfInteger:
            guard data.count == 8 else {
                throw IPPCodecError.invalidValue(tag: tag, length: data.count)
            }
            let lower = Int32(bitPattern: readUInt32(data.prefix(4)))
            let upper = Int32(bitPattern: readUInt32(data.suffix(4)))
            return .range(lower ... upper)
        case .unsupported, .unknown, .noValue, .beginCollection, .endCollection:
            return data.isEmpty ? .empty : .bytes(data)
        default:
            return .bytes(data)
        }
    }

    private static func encodeValue(_ value: IPPValue, tag: IPPValueTag) throws -> Data {
        switch (tag, value) {
        case let (.integer, .integer(value)), let (.enumeration, .integer(value)):
            var output = Data()
            append(UInt32(bitPattern: value), to: &output)
            return output
        case let (.boolean, .boolean(value)):
            return Data([value ? 1 : 0])
        case let (tag, .string(value)) where tag.isString:
            return Data(value.utf8)
        case let (.rangeOfInteger, .range(range)):
            var output = Data()
            append(UInt32(bitPattern: range.lowerBound), to: &output)
            append(UInt32(bitPattern: range.upperBound), to: &output)
            return output
        case (_, .bytes(let data)):
            return data
        case (_, .empty):
            return Data()
        default:
            throw IPPCodecError.valueTypeMismatch(tag: tag)
        }
    }

    private static func append(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(truncatingIfNeeded: value >> 8))
        data.append(UInt8(truncatingIfNeeded: value))
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(truncatingIfNeeded: value >> 24))
        data.append(UInt8(truncatingIfNeeded: value >> 16))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
        data.append(UInt8(truncatingIfNeeded: value))
    }

    private static func readUInt32(_ data: Data) -> UInt32 {
        data.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
}

private struct Cursor {
    let data: Data
    var offset = 0

    mutating func byte() throws -> UInt8 {
        guard offset < data.count else { throw IPPCodecError.truncated(offset: offset) }
        defer { offset += 1 }
        return data[data.index(data.startIndex, offsetBy: offset)]
    }

    mutating func uint16() throws -> UInt16 {
        let high = UInt16(try byte())
        let low = UInt16(try byte())
        return (high << 8) | low
    }

    mutating func uint32() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0 ..< 4 {
            value = (value << 8) | UInt32(try byte())
        }
        return value
    }

    mutating func data(length: Int) throws -> Data {
        guard length >= 0, offset + length <= data.count else {
            throw IPPCodecError.truncated(offset: offset)
        }
        let start = data.index(data.startIndex, offsetBy: offset)
        let end = data.index(start, offsetBy: length)
        offset += length
        return Data(data[start ..< end])
    }

    mutating func string(length: Int) throws -> String {
        let field = try data(length: length)
        guard let value = String(data: field, encoding: .utf8) else {
            throw IPPCodecError.invalidUTF8
        }
        return value
    }

    func remainingData() -> Data {
        let start = data.index(data.startIndex, offsetBy: offset)
        return Data(data[start...])
    }
}

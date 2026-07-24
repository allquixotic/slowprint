import Foundation
import Testing
@testable import SlowprintIPP

@Suite("IPP binary codec")
struct IPPCodecTests {
    @Test
    func roundTripPreservesRequestIDGroupsAndDocument() throws {
        let expected = IPPMessage(
            version: IPPVersion(major: 2, minor: 1),
            code: IPPOperation.printJob.rawValue,
            requestID: 0x0102_0304,
            groups: [
                IPPAttributeGroup(
                    tag: .operationAttributes,
                    attributes: [
                        .init(name: "attributes-charset", tag: .charset, string: "utf-8"),
                        .init(
                            name: "requested-attributes",
                            tag: .keyword,
                            strings: ["all", "media-col-database"]
                        ),
                        .init(name: "copies", tag: .integer, integer: 2),
                        .init(name: "my-jobs", boolean: true),
                    ]
                ),
            ],
            document: Data("%PDF-1.7\n%%EOF".utf8)
        )

        let encoded = try IPPCodec.encode(expected)
        let actual = try IPPCodec.decode(encoded)
        #expect(actual == expected)
        #expect(actual.requestID == 0x0102_0304)
    }

    @Test
    func repeatedWireValuesDecodeAsOneAttribute() throws {
        let message = IPPMessage(
            code: 0,
            requestID: 9,
            groups: [
                .init(
                    tag: .printerAttributes,
                    attributes: [
                        .init(
                            name: "sides-supported",
                            tag: .keyword,
                            strings: ["one-sided", "two-sided-long-edge"]
                        ),
                    ]
                ),
            ]
        )
        let decoded = try IPPCodec.decode(IPPCodec.encode(message))
        #expect(decoded.attribute(named: "sides-supported")?.values == [
            .string("one-sided"),
            .string("two-sided-long-edge"),
        ])
    }

    @Test
    func rangeEnumAndBooleanRoundTrip() throws {
        let message = IPPMessage(
            code: 0,
            requestID: 2,
            groups: [
                .init(
                    tag: .printerAttributes,
                    attributes: [
                        .init(name: "printer-state", tag: .enumeration, integer: 3),
                        .init(name: "color-supported", boolean: true),
                        .init(
                            name: "copies-supported",
                            tag: .rangeOfInteger,
                            values: [.range(1 ... 999)]
                        ),
                    ]
                ),
            ]
        )
        #expect(try IPPCodec.decode(IPPCodec.encode(message)) == message)
    }

    @Test(arguments: [
        Data(),
        Data([2]),
        Data([2, 0, 0, 2, 0, 0, 0]),
    ])
    func truncatedInputIsRejected(_ data: Data) {
        #expect(throws: IPPCodecError.self) {
            try IPPCodec.decode(data)
        }
    }

    @Test
    func unknownValueTagIsRejected() {
        let data = Data([
            2, 0, 0, 11, 0, 0, 0, 1,
            IPPGroupTag.operationAttributes.rawValue,
            0x7F,
        ])
        #expect(throws: IPPCodecError.unknownValueTag(0x7F)) {
            try IPPCodec.decode(data)
        }
    }

    @Test
    func repeatedValueWithoutPrecedingNameIsRejected() {
        let data = Data([
            2, 0, 0, 11, 0, 0, 0, 1,
            IPPGroupTag.operationAttributes.rawValue,
            IPPValueTag.keyword.rawValue,
            0, 0,
            0, 1, 65,
            3,
        ])
        #expect(throws: IPPCodecError.missingAttributeName) {
            try IPPCodec.decode(data)
        }
    }
}

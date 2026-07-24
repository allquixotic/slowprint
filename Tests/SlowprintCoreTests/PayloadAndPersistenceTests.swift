import Foundation
import Testing
@testable import SlowprintCore

@Suite("Payload ownership and persistence")
struct PayloadAndPersistenceTests {
    @Test
    func smallPayloadStaysInMemory() async throws {
        let payload = try SourcePayload.create(
            data: Data(repeating: 7, count: 64),
            memoryLimitBytes: 128
        )
        let snapshot = try await payload.snapshot()
        guard case let .memory(data) = snapshot else {
            Issue.record("Expected memory payload")
            return
        }
        #expect(data.count == 64)
        try await payload.cleanup()
        await #expect(throws: SlowprintCoreError.payloadAlreadyCleaned) {
            try await payload.snapshot()
        }
    }

    @Test
    func largePayloadSpillsWithOwnerOnlyPermissionsAndCleansUp() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(component: "slowprint-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let payload = try SourcePayload.create(
            data: Data(repeating: 9, count: 4_096),
            memoryLimitBytes: 128,
            temporaryDirectory: directory
        )
        let snapshot = try await payload.snapshot()
        guard case let .file(url) = snapshot else {
            Issue.record("Expected file payload")
            return
        }
        #expect(FileManager.default.fileExists(atPath: url.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let permissions = attributes[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)

        try await payload.cleanup()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test
    func configurationRoundTrips() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(component: "slowprint-config-\(UUID().uuidString)", directoryHint: .isDirectory)
        let url = directory.appending(component: "config.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONConfigurationStore(url: url)
        let expected = SlowprintConfiguration(
            destinationID: PrinterID(rawValue: "printer-1"),
            delay: try PacingDelay(seconds: 75.5),
            pauseBasis: .impression,
            duplex: .longEdge,
            selectedValues: [PrinterSettingID(rawValue: "quality"): "5"]
        )

        try await store.save(expected)
        #expect(await store.load() == expected)
    }

    @Test
    func corruptConfigurationFallsBackToDefaults() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(component: "slowprint-corrupt-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(component: "config.json")
        try Data("not-json".utf8).write(to: url)
        let loaded = await JSONConfigurationStore(url: url).load()
        #expect(loaded == SlowprintConfiguration())
    }

    @Test
    func reconciliationDropsMissingDestinationAndObsoleteValues() throws {
        let printer = PrinterDescriptor(
            id: PrinterID(rawValue: "new"),
            name: "new",
            displayName: "New"
        )
        let quality = PrinterSettingDescriptor(
            id: PrinterSettingID(rawValue: "quality"),
            wireName: "print-quality",
            label: "Quality",
            category: .quality,
            choices: [.init(value: "4", label: "Normal")],
            defaultValue: "4"
        )
        let original = SlowprintConfiguration(
            destinationID: PrinterID(rawValue: "gone"),
            selectedValues: [
                PrinterSettingID(rawValue: "quality"): "5",
                PrinterSettingID(rawValue: "old"): "x",
            ]
        )
        let reconciled = original.reconciled(printers: [printer], settings: [quality])
        #expect(reconciled.destinationID == printer.id)
        #expect(reconciled.selectedValues.isEmpty)
    }
}

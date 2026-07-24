import AppKit
import Foundation
import PDFKit
import SlowprintCore
import Testing
@testable import SlowprintPDF

@Suite("PDFKit tiny-document slicing")
struct PDFKitSlicerTests {
    @Test
    func pageCountWorksForMemoryPayload() async throws {
        let source = try fixturePDF(widths: [200, 300, 400])
        #expect(try await PDFKitSlicer().pageCount(in: .memory(source)) == 3)
    }

    @Test
    func sliceContainsOnlyRequestedPagesInRequestedOrder() async throws {
        let source = try fixturePDF(widths: [200, 300, 400])
        let childData = try await PDFKitSlicer().slice(
            payload: .memory(source),
            pages: [PageIndex(zeroBased: 2), PageIndex(zeroBased: 0)]
        )
        guard let child = PDFDocument(data: childData) else {
            Issue.record("Child PDF could not be opened")
            return
        }
        #expect(child.pageCount == 2)
        #expect(child.page(at: 0)?.bounds(for: .mediaBox).width == 400)
        #expect(child.page(at: 1)?.bounds(for: .mediaBox).width == 200)
        #expect(childData.count < source.count * 2)
    }

    @Test
    func filePayloadDoesNotRequireOriginalPDFResubmission() async throws {
        let source = try fixturePDF(widths: [210, 310, 410, 510])
        let url = FileManager.default.temporaryDirectory
            .appending(component: "slowprint-pdf-\(UUID().uuidString).pdf")
        try source.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let childData = try await PDFKitSlicer().slice(
            payload: .file(url),
            pages: [PageIndex(zeroBased: 1), PageIndex(zeroBased: 2)]
        )
        let child = PDFDocument(data: childData)
        #expect(child?.pageCount == 2)
        #expect(child?.page(at: 0)?.bounds(for: .mediaBox).width == 310)
        #expect(child?.page(at: 1)?.bounds(for: .mediaBox).width == 410)
    }

    @Test
    func emptySelectionAndMissingPageFail() async throws {
        let source = try fixturePDF(widths: [200])
        await #expect(throws: PDFSlicerError.emptyPageSelection) {
            try await PDFKitSlicer().slice(payload: .memory(source), pages: [])
        }
        await #expect(throws: PDFSlicerError.missingPage(4)) {
            try await PDFKitSlicer().slice(
                payload: .memory(source),
                pages: [PageIndex(zeroBased: 4)]
            )
        }
    }

    private func fixturePDF(widths: [CGFloat]) throws -> Data {
        let document = PDFDocument()
        for (index, width) in widths.enumerated() {
            let image = NSImage(size: NSSize(width: width, height: 600))
            image.lockFocus()
            NSColor(
                calibratedRed: CGFloat(index + 1) / CGFloat(widths.count + 1),
                green: 0.25,
                blue: 0.5,
                alpha: 1
            ).setFill()
            NSRect(origin: .zero, size: image.size).fill()
            image.unlockFocus()
            guard let page = PDFPage(image: image) else {
                throw PDFSlicerError.couldNotCopyPage(index)
            }
            document.insert(page, at: index)
        }
        guard let data = document.dataRepresentation() else {
            throw PDFSlicerError.couldNotEncodeChild
        }
        return data
    }
}

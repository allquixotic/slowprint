import Foundation
import PDFKit
import SlowprintCore

public enum PDFSlicerError: Error, Equatable, LocalizedError, Sendable {
    case unreadableDocument
    case missingPage(Int)
    case couldNotCopyPage(Int)
    case couldNotEncodeChild
    case emptyPageSelection

    public var errorDescription: String? {
        switch self {
        case .unreadableDocument: "Source PDF could not be opened."
        case let .missingPage(index): "Source PDF has no page at index \(index)."
        case let .couldNotCopyPage(index): "Source PDF page \(index) could not be copied."
        case .couldNotEncodeChild: "Tiny child PDF could not be encoded."
        case .emptyPageSelection: "Tiny child PDF needs at least one source page."
        }
    }
}

public struct PDFKitSlicer: PDFSlicing {
    public init() {}

    public func pageCount(in payload: PayloadSnapshot) async throws -> Int {
        try await Task.detached(priority: .utility) {
            guard let document = Self.open(payload) else {
                throw PDFSlicerError.unreadableDocument
            }
            return document.pageCount
        }.value
    }

    public func slice(
        payload: PayloadSnapshot,
        pages: [PageIndex]
    ) async throws -> Data {
        try await Task.detached(priority: .utility) {
            guard !pages.isEmpty else {
                throw PDFSlicerError.emptyPageSelection
            }
            guard let source = Self.open(payload) else {
                throw PDFSlicerError.unreadableDocument
            }
            let child = PDFDocument()
            for (childIndex, pageIndex) in pages.enumerated() {
                guard let sourcePage = source.page(at: pageIndex.zeroBased) else {
                    throw PDFSlicerError.missingPage(pageIndex.zeroBased)
                }
                // PDFPage copy detaches mutable page state from source document while
                // preserving page boxes, annotations, color spaces, and vector content.
                guard let copiedPage = sourcePage.copy() as? PDFPage else {
                    throw PDFSlicerError.couldNotCopyPage(pageIndex.zeroBased)
                }
                child.insert(copiedPage, at: childIndex)
            }
            guard let data = child.dataRepresentation() else {
                throw PDFSlicerError.couldNotEncodeChild
            }
            return data
        }.value
    }

    private static func open(_ payload: PayloadSnapshot) -> PDFDocument? {
        switch payload {
        case let .memory(data): PDFDocument(data: data)
        case let .file(url): PDFDocument(url: url)
        }
    }
}

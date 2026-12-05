//
//  BookPageAnnotation.swift
//  BookStride
//
//  Non-destructive per-page bookmark notes, highlight boxes, and Apple Pencil ink
//  stored in SwiftData keyed by (bookId, pageNumber), keeping original iCloud Drive PDFs untouched.
//

import Foundation
import SwiftData

@Model
public final class BookPageAnnotation {
    public var id: UUID = UUID()
    public var bookId: UUID = UUID()
    public var pageNumber: Int = 1
    public var bookmarkNote: String?
    public var highlightsData: Data?
    public var drawingData: Data?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(
        id: UUID = UUID(),
        bookId: UUID,
        pageNumber: Int,
        bookmarkNote: String? = nil,
        highlightsData: Data? = nil,
        drawingData: Data? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.pageNumber = max(1, pageNumber)
        self.bookmarkNote = BookPageAnnotationCoding.normalizedNote(bookmarkNote)
        self.highlightsData = highlightsData
        self.drawingData = drawingData
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var trimmedNote: String? {
        BookPageAnnotationCoding.normalizedNote(bookmarkNote)
    }

    public var highlights: [PDFPageHighlightRect] {
        get { BookPageAnnotationCoding.decodeHighlights(from: highlightsData) }
        set {
            highlightsData = BookPageAnnotationCoding.encodeHighlights(newValue)
            updatedAt = Date()
        }
    }

    public var hasVisibleMarkup: Bool {
        !highlights.isEmpty || (drawingData?.isEmpty == false)
    }

    public var isEffectivelyEmpty: Bool {
        BookPageAnnotationCoding.isEffectivelyEmpty(
            note: bookmarkNote,
            highlightsData: highlightsData,
            drawingData: drawingData
        )
    }
}

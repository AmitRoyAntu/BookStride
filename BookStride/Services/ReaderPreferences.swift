import Foundation

enum ReaderPaperTheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case ivory
    case sepia
    case twilight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ivory: return "Day Ivory"
        case .sepia: return "Warm Sepia"
        case .twilight: return "Night Twilight"
        }
    }

    var iconName: String {
        switch self {
        case .ivory: return "sun.max.fill"
        case .sepia: return "cup.and.saucer.fill"
        case .twilight: return "moon.stars.fill"
        }
    }

    var backgroundHex: String {
        switch self {
        case .ivory: return "#FBF9F5"
        case .sepia: return "#F4EAD2"
        case .twilight: return "#171A1F"
        }
    }

    var textHex: String {
        switch self {
        case .ivory: return "#1F2429"
        case .sepia: return "#34281B"
        case .twilight: return "#E5E8EE"
        }
    }

    var isDark: Bool {
        self == .twilight
    }
}

enum PDFPageLayoutMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case singleSwipe
    case continuousScroll

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .singleSwipe: return "Swipe Pages"
        case .continuousScroll: return "Vertical Scroll"
        }
    }

    var iconName: String {
        switch self {
        case .singleSwipe: return "rectangle.split.2x1"
        case .continuousScroll: return "scroll"
        }
    }
}

enum PDFRendererPreference: String, CaseIterable, Codable, Sendable, Identifiable {
    case automatic
    case applePDFKit
    case pdfium

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .automatic: return "Auto"
        case .applePDFKit: return "Apple PDFKit"
        case .pdfium: return "PDFium (JP2)"
        }
    }

    var shortDisplayName: String {
        switch self {
        case .automatic: return "Auto"
        case .applePDFKit: return "PDFKit"
        case .pdfium: return "PDFium"
        }
    }
}

enum ReaderPreferenceKeys {
    static let paperTheme = "BookStride_Reader_PaperTheme"
    static let pdfLayoutMode = "BookStride_Reader_PDFLayoutMode"
    static let pdfRendererPreference = "BookStride_Reader_PDFRendererPreference"
    static let epubFontSize = "BookStride_Reader_EPUBFontSize"
    static let epubLineHeight = "BookStride_Reader_EPUBLineHeight"
    static let keepScreenAwake = "BookStride_Reader_KeepScreenAwake"
}

struct PDFOutlineNode: Identifiable, Hashable, Sendable {
    let id: UUID
    let title: String
    let pageNumber: Int
    let depth: Int

    init(id: UUID = UUID(), title: String, pageNumber: Int, depth: Int) {
        self.id = id
        self.title = title
        self.pageNumber = pageNumber
        self.depth = depth
    }
}

enum ReaderTrackingHelper {
    static let defaultInactivityThresholdSeconds: TimeInterval = 300

    /// Converts a 1-based persisted book page number into a clamped 0-based `PDFDocument` index.
    static func pdfPageIndex(fromOneBasedPage page: Int?, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        let requested = page ?? 1
        return max(0, min(pageCount - 1, requested - 1))
    }

    /// Converts a 0-based `PDFDocument` index into a clamped 1-based persisted page number.
    static func oneBasedPage(fromPDFIndex index: Int, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 1 }
        return max(1, min(pageCount, index + 1))
    }

    /// Resolves `book.totalPages` automatically when a document reveals its real page count.
    static func resolvedTotalPages(existingTotal: Int?, discoveredPDFPageCount: Int) -> Int? {
        guard discoveredPDFPageCount > 0 else { return existingTotal }
        if let existingTotal, existingTotal > 0 {
            return existingTotal
        }
        return discoveredPDFPageCount
    }

    /// Maps an EPUB chapter index (0-based) to an estimated 1-based book page number.
    static func epubPageEstimate(
        chapterIndex: Int,
        chapterCount: Int,
        totalBookPages: Int?
    ) -> Int {
        guard chapterCount > 0 else { return 1 }
        let clampedChapter = max(0, min(chapterCount - 1, chapterIndex))
        guard let totalBookPages, totalBookPages > 0 else {
            return clampedChapter + 1
        }
        if chapterCount == 1 {
            return max(1, min(totalBookPages, 1))
        }
        let ratio = Double(clampedChapter) / Double(chapterCount - 1)
        let mapped = Int((ratio * Double(totalBookPages - 1)).rounded()) + 1
        return max(1, min(totalBookPages, mapped))
    }

    /// Inverse of `epubPageEstimate` so reopening an EPUB lands near `book.currentPage`.
    static func epubChapterIndex(
        forOneBasedPage page: Int?,
        chapterCount: Int,
        totalBookPages: Int?
    ) -> Int {
        guard chapterCount > 0 else { return 0 }
        let targetPage = max(1, page ?? 1)
        guard let totalBookPages, totalBookPages > 1 else {
            return max(0, min(chapterCount - 1, targetPage - 1))
        }
        let clampedPage = max(1, min(totalBookPages, targetPage))
        if chapterCount == 1 { return 0 }
        let ratio = Double(clampedPage - 1) / Double(totalBookPages - 1)
        let index = Int((ratio * Double(chapterCount - 1)).rounded())
        return max(0, min(chapterCount - 1, index))
    }

    /// Returns true once elapsed time without page turns or taps reaches `thresholdSeconds`.
    static func shouldPauseForInactivity(
        lastInteraction: Date,
        now: Date = Date(),
        thresholdSeconds: TimeInterval = defaultInactivityThresholdSeconds
    ) -> Bool {
        now.timeIntervalSince(lastInteraction) >= thresholdSeconds
    }

    /// Scans raw PDF bytes in memory for `/JPXDecode` (JPEG 2000) stream markers.
    static func pdfDataContainsJPEG2000(_ data: Data) -> Bool {
        data.range(of: Data("/JPXDecode".utf8)) != nil
    }

    /// Streams a PDF file in small 256 KB chunks to check whether it uses `/JPXDecode` (JP2) streams.
    static func pdfContainsJPEG2000Streams(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return false
        }
        defer { try? handle.close() }

        let marker = Data("/JPXDecode".utf8)
        let overlapCount = marker.count - 1
        let chunkSize = 256 * 1024
        var trailing = Data()

        while true {
            guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                break
            }
            var window = Data()
            window.reserveCapacity(trailing.count + chunk.count)
            window.append(trailing)
            window.append(chunk)
            if window.range(of: marker) != nil {
                return true
            }
            if window.count >= overlapCount {
                trailing = window.suffix(overlapCount)
            } else {
                trailing = window
            }
        }
        return false
    }
}

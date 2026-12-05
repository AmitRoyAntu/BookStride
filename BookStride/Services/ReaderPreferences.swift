import Foundation
import CoreGraphics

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
    static let enhanceScanContrast = "BookStride_Reader_EnhanceScanContrast"
    static let trimScanMargins = "BookStride_Reader_TrimScanMargins"
    static let landscapeSpreadEnabled = "BookStride_Reader_LandscapeSpreadEnabled"
    static let autoHideToolbars = "BookStride_Reader_AutoHideToolbars"
    static let showZenCornerPill = "BookStride_Reader_ShowZenCornerPill"
    static let hideStatusBarWhileReading = "BookStride_Reader_HideStatusBarWhileReading"
    static let pencilOnlyDrawing = "BookStride_Reader_PencilOnlyDrawing"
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

    /// Builds book-style 2-page spread groupings (`[1]`, `[2, 3]`, `[4, 5]`, ...) matching Apple Books & `PDFView.displaysAsBook`.
    static func pdfTwoPageSpreads(pageCount: Int) -> [[Int]] {
        guard pageCount > 0 else { return [] }
        var spreads: [[Int]] = [[1]]
        var nextPage = 2
        while nextPage <= pageCount {
            if nextPage + 1 <= pageCount {
                spreads.append([nextPage, nextPage + 1])
            } else {
                spreads.append([nextPage])
            }
            nextPage += 2
        }
        return spreads
    }

    /// Maps any 1-based page number to the anchor ID (leading page) of its two-page book spread.
    static func pdfSpreadRepresentativePage(forPage page: Int, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 1 }
        let clamped = max(1, min(pageCount, page))
        if clamped == 1 { return 1 }
        // Pages [2, 3] -> 2, [4, 5] -> 4, ...
        return clamped % 2 == 0 ? clamped : clamped - 1
    }

    /// Computes the canonical 1-based anchor ID (`slotID`) for restoring or switching between reader layout modes.
    static func pdfAnchorSlotID(
        forPage page: Int,
        pageCount: Int,
        layoutMode: PDFPageLayoutMode,
        useTwoPageSpread: Bool
    ) -> Int {
        guard pageCount > 0 else { return 1 }
        let clamped = max(1, min(pageCount, page))
        if layoutMode == .singleSwipe && useTwoPageSpread {
            return pdfSpreadRepresentativePage(forPage: clamped, pageCount: pageCount)
        }
        return clamped
    }

    /// Activates landscape two-page spread only in paged mode on wide landscape screens (iPad landscape / desktop window).
    static func shouldUseTwoPageSpread(
        viewportSize: CGSize,
        layoutMode: PDFPageLayoutMode,
        isEnabled: Bool
    ) -> Bool {
        guard layoutMode == .singleSwipe, isEnabled else { return false }
        return viewportSize.width > viewportSize.height && viewportSize.width >= 760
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

// MARK: - Non-Destructive Page Markup & Auto-Hide Policy

public enum ReaderMarkupTool: String, CaseIterable, Codable, Sendable, Identifiable {
    case highlighter
    case pen
    case highlightBand
    case eraser

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .highlighter: return "Highlighter"
        case .pen: return "Pen"
        case .highlightBand: return "Highlight Box"
        case .eraser: return "Eraser"
        }
    }

    public var iconName: String {
        switch self {
        case .highlighter: return "highlighter"
        case .pen: return "pencil.tip"
        case .highlightBand: return "rectangle.dashed"
        case .eraser: return "eraser"
        }
    }
}

public enum ReaderMarkupColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case sunbeam = "FDE047"
    case meadow = "86EFAC"
    case coral = "FDA4AF"
    case sky = "7DD3FC"
    case inkBlue = "1E40AF"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sunbeam: return "Amber Yellow"
        case .meadow: return "Sage Green"
        case .coral: return "Coral Rose"
        case .sky: return "Sky Blue"
        case .inkBlue: return "Ink Blue"
        }
    }

    public var rgbComponents: (r: Double, g: Double, b: Double) {
        switch self {
        case .sunbeam: return (0.992, 0.878, 0.278)
        case .meadow: return (0.525, 0.937, 0.675)
        case .coral: return (0.992, 0.643, 0.686)
        case .sky: return (0.490, 0.827, 0.988)
        case .inkBlue: return (0.118, 0.251, 0.686)
        }
    }

    public static func fromHex(_ hex: String) -> ReaderMarkupColor {
        let cleaned = hex.replacingOccurrences(of: "#", with: "").uppercased()
        return ReaderMarkupColor(rawValue: cleaned) ?? .sunbeam
    }
}

/// Resolution-independent highlight rectangle stored in normalized page space (`0.0 ... 1.0`, top-left origin).
public struct PDFPageHighlightRect: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var colorHex: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        colorHex: String = ReaderMarkupColor.sunbeam.rawValue,
        createdAt: Date = Date()
    ) {
        let clampedX = max(0, min(1, x))
        let clampedY = max(0, min(1, y))
        self.id = id
        self.x = clampedX
        self.y = clampedY
        self.width = max(0, min(1 - clampedX, width))
        self.height = max(0, min(1 - clampedY, height))
        self.colorHex = colorHex
        self.createdAt = createdAt
    }

    public var normalizedCGRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum BookPageAnnotationCoding {
    public static func encodeHighlights(_ rects: [PDFPageHighlightRect]) -> Data? {
        guard !rects.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(rects)
    }

    public static func decodeHighlights(from data: Data?) -> [PDFPageHighlightRect] {
        guard let data, !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([PDFPageHighlightRect].self, from: data)) ?? []
    }

    public static func normalizedNote(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func isEffectivelyEmpty(
        note: String?,
        highlightsData: Data?,
        drawingData: Data?
    ) -> Bool {
        let hasNote = normalizedNote(note) != nil
        let hasHighlights = !decodeHighlights(from: highlightsData).isEmpty
        let hasDrawing = (drawingData?.isEmpty == false)
        return !hasNote && !hasHighlights && !hasDrawing
    }
}

public enum ReaderAutoHidePolicy {
    public static let initialHideDelaySeconds: TimeInterval = 3.0

    public static func shouldAutoHide(
        autoHideEnabled: Bool,
        isChromeVisible: Bool,
        hasActiveOverlay: Bool,
        isScrubbing: Bool
    ) -> Bool {
        autoHideEnabled && isChromeVisible && !hasActiveOverlay && !isScrubbing
    }
}

public enum ReaderJumpUndoPolicy {
    public static let minimumJumpDistance = 4
    public static let toastDurationSeconds: TimeInterval = 8.0

    /// Offers a quick "Back to Page X" undo pill when a scrubber or outline jump skips at least `minimumJumpDistance` pages.
    public static func shouldOfferUndo(
        from originPage: Int,
        to destinationPage: Int,
        minimumJumpDistance: Int = ReaderJumpUndoPolicy.minimumJumpDistance
    ) -> Bool {
        guard originPage >= 1, destinationPage >= 1 else { return false }
        return abs(destinationPage - originPage) >= max(1, minimumJumpDistance)
    }
}

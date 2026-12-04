//
//  QuoteScannerTests.swift
//  BookStrideTests
//
//  Unit tests verifying optical character recognition (OCR) text cleaning,
//  hyphen line-break joining, and header/footer page number parsing.
//

import Foundation

public struct QuoteScannerTests {
    public static func runAll() {
        print("\n▶ Running QuoteScannerTests (OCR Text Processing)...")
        testPageNumberParsing()
        testLineCleaningAndHyphenJoining()
        testHeaderAndFooterPageExtraction()
        testParagraphBreakPreservationFromBoundingBoxes()
        print("✅ QuoteScannerTests passed successfully.")
    }
    
    private static func testPageNumberParsing() {
        assert(QuoteTextProcessor.parsePageNumber(from: "142") == 142)
        assert(QuoteTextProcessor.parsePageNumber(from: "Page 95") == 95)
        assert(QuoteTextProcessor.parsePageNumber(from: "p. 310") == 310)
        assert(QuoteTextProcessor.parsePageNumber(from: "- 17 -") == 17)
        assert(QuoteTextProcessor.parsePageNumber(from: "• 88 •") == 88)
        assert(QuoteTextProcessor.parsePageNumber(from: "Not a number") == nil)
    }
    
    private static func testLineCleaningAndHyphenJoining() {
        let rawLines = [
            "This is an un-",
            "forgettable experience in literature."
        ]
        let (cleaned, page) = QuoteTextProcessor.cleanExtractedLines(rawLines)
        assert(cleaned == "This is an unforgettable experience in literature.", "Hyphenated line was not joined correctly: '\(cleaned)'")
        assert(page == nil, "Page should be nil")
    }
    
    private static func testHeaderAndFooterPageExtraction() {
        // Page footer
        let lines = [
            "Call me Ishmael.",
            "Some years ago--never mind how long precisely.",
            "Page 1"
        ]
        let (cleaned, page) = QuoteTextProcessor.cleanExtractedLines(lines)
        assert(page == 1, "Expected page 1, got \(String(describing: page))")
        assert(cleaned.contains("Call me Ishmael."), "Cleaned text missing body")
        
        // Header page number
        let linesWithHeader = [
            "- 42 -",
            "It was a bright cold day in April, and the clocks were striking thirteen."
        ]
        let (cleanedH, pageH) = QuoteTextProcessor.cleanExtractedLines(linesWithHeader)
        assert(pageH == 42, "Expected page 42, got \(String(describing: pageH))")
        assert(cleanedH.contains("It was a bright cold day in April"), "Cleaned text missing body")
    }
    
    private static func testParagraphBreakPreservationFromBoundingBoxes() {
        // Vision boxes: y=1.0 is top, y=0.0 is bottom. Line height ~0.04.
        let observations: [(text: String, boundingBox: CGRect)] = [
            ("First line of para-", CGRect(x: 0.1, y: 0.80, width: 0.8, height: 0.04)),
            ("graph one continues here.", CGRect(x: 0.1, y: 0.74, width: 0.8, height: 0.04)),
            ("Second paragraph starts after gap.", CGRect(x: 0.1, y: 0.62, width: 0.8, height: 0.04)),
            ("p. 112", CGRect(x: 0.45, y: 0.10, width: 0.1, height: 0.03))
        ]
        let (cleaned, page) = QuoteTextProcessor.cleanExtractedObservations(observations)
        assert(page == 112, "Expected page 112, got \(String(describing: page))")
        assert(cleaned == "First line of paragraph one continues here.\n\nSecond paragraph starts after gap.", "Paragraph break or hyphen joining mismatch: '\(cleaned)'")
    }
}

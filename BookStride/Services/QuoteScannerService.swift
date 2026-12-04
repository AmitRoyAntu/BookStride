//
//  QuoteScannerService.swift
//  BookStride
//
//  OCR service using Apple's Vision framework to scan physical book pages and extract
//  quotes directly on-device without cloud dependencies.
//

import Foundation
import CoreGraphics
@preconcurrency import Vision
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The result returned after processing a book page image.
public struct ScannedQuoteResult: Sendable {
    public let fullText: String
    public let detectedPageNumber: Int?
    public let lineCount: Int
    
    public init(
        fullText: String,
        detectedPageNumber: Int? = nil,
        lineCount: Int = 0
    ) {
        self.fullText = fullText
        self.detectedPageNumber = detectedPageNumber
        self.lineCount = lineCount
    }
}

/// Pure text processing helpers for clean OCR text extraction and page parsing.
public struct QuoteTextProcessor: Sendable {
    
    /// Parses an integer page number from strings like "142", "Page 142", "p. 142", "- 142 -".
    public static func parsePageNumber(from string: String) -> Int? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        
        // Remove common page prefixes and decorative marks
        let cleaned = trimmed
            .replacingOccurrences(of: "Page", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "p.", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "•", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            
        // Check standard digits
        if let val = Int(cleaned), val > 0 && val < 10000 {
            return val
        }
        
        return nil
    }
    
    /// Cleans recognized lines: strips standalone page numbers and joins hyphenated line breaks.
    public static func cleanExtractedLines(_ rawLines: [String]) -> (cleanedText: String, detectedPageNumber: Int?) {
        guard !rawLines.isEmpty else {
            return ("", nil)
        }
        
        var lines = rawLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var detectedPageNumber: Int? = nil
        
        // Check first line for standalone page number or header
        if let first = lines.first, let page = parsePageNumber(from: first) {
            detectedPageNumber = page
            lines.removeFirst()
        }
        
        // Check last line for standalone page number or footer if not found yet
        if detectedPageNumber == nil, let last = lines.last, let page = parsePageNumber(from: last) {
            detectedPageNumber = page
            lines.removeLast()
        }
        
        guard !lines.isEmpty else {
            return ("", detectedPageNumber)
        }
        
        // Stitch lines together while joining hyphenated line breaks (e.g. "re- \n markable" -> "remarkable")
        var result = ""
        for i in 0..<lines.count {
            let currentLine = lines[i]
            
            if result.isEmpty {
                result = currentLine
            } else if result.hasSuffix("-") && !result.hasSuffix("--") {
                // Remove hyphen and stitch directly without space
                result.removeLast()
                result += currentLine
            } else {
                result += " " + currentLine
            }
        }
        
        let cleaned = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned, detectedPageNumber)
    }
    
    /// Cleans OCR observations using bounding-box vertical gaps to preserve paragraph breaks
    /// while stitching wrapped lines and hyphenated line breaks.
    public static func cleanExtractedObservations(
        _ observations: [(text: String, boundingBox: CGRect)]
    ) -> (cleanedText: String, detectedPageNumber: Int?) {
        let trimmedObs = observations
            .map { (text: $0.text.trimmingCharacters(in: .whitespaces), boundingBox: $0.boundingBox) }
            .filter { !$0.text.isEmpty }
        
        guard !trimmedObs.isEmpty else { return ("", nil) }
        
        var items = trimmedObs
        var detectedPageNumber: Int? = nil
        
        if let first = items.first, let page = parsePageNumber(from: first.text) {
            detectedPageNumber = page
            items.removeFirst()
        }
        
        if detectedPageNumber == nil, let last = items.last, let page = parsePageNumber(from: last.text) {
            detectedPageNumber = page
            items.removeLast()
        }
        
        guard !items.isEmpty else { return ("", detectedPageNumber) }
        
        let heights = items.map { max(0.005, $0.boundingBox.height) }.sorted()
        let medianHeight = heights[heights.count / 2]
        
        var result = ""
        for i in 0..<items.count {
            let current = items[i]
            if result.isEmpty {
                result = current.text
                continue
            }
            
            let prevBox = items[i - 1].boundingBox
            // Vision coordinates: y=0 at bottom, y=1 at top
            let verticalGap = max(0, prevBox.minY - current.boundingBox.maxY)
            let isParagraphBreak = verticalGap > (medianHeight * 0.9)
            
            if result.hasSuffix("-") && !result.hasSuffix("--") {
                result.removeLast()
                result += current.text
            } else if isParagraphBreak {
                result += "\n\n" + current.text
            } else {
                result += " " + current.text
            }
        }
        
        return (result.trimmingCharacters(in: .whitespacesAndNewlines), detectedPageNumber)
    }
}

/// Service that coordinates Vision OCR requests on background threads.
public final class QuoteScannerService: Sendable {
    public static let shared = QuoteScannerService()
    
    public init() {}
    
    /// Performs text recognition on the given CGImage.
    public func recognizeText(
        from cgImage: CGImage,
        orientation: CGImagePropertyOrientation = .up,
        recognitionLanguages: [String]? = nil
    ) async throws -> ScannedQuoteResult {
        return try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }
                
                guard let observations = request.results as? [VNRecognizedTextObservation] else {
                    continuation.resume(returning: ScannedQuoteResult(fullText: ""))
                    return
                }
                
                // Sort observations by vertical top-to-bottom position (Vision coordinates: y=0 is bottom, y=1 is top)
                let sortedObservations = observations.sorted { obs1, obs2 in
                    obs1.boundingBox.midY > obs2.boundingBox.midY
                }
                
                let obsPairs: [(text: String, boundingBox: CGRect)] = sortedObservations.compactMap { observation in
                    guard let candidate = observation.topCandidates(1).first?.string else { return nil }
                    return (candidate, observation.boundingBox)
                }
                
                let (cleanedText, detectedPage) = QuoteTextProcessor.cleanExtractedObservations(obsPairs)
                let result = ScannedQuoteResult(
                    fullText: cleanedText,
                    detectedPageNumber: detectedPage,
                    lineCount: obsPairs.count
                )
                continuation.resume(returning: result)
            }
            
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            
            if let languages = recognitionLanguages, !languages.isEmpty {
                request.recognitionLanguages = languages
            } else if #available(iOS 16.0, macOS 13.0, *) {
                request.automaticallyDetectsLanguage = true
            } else {
                request.recognitionLanguages = ["en-US"]
            }
            
            // Execute on background queue
            DispatchQueue.global(qos: .userInitiated).async {
                let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    #if canImport(UIKit)
    /// Performs text recognition on the given UIImage.
    public func recognizeText(
        from image: UIImage,
        recognitionLanguages: [String]? = nil
    ) async throws -> ScannedQuoteResult {
        guard let cgImage = image.cgImage else {
            throw NSError(domain: "BookStride.QuoteScanner", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not retrieve CGImage from provided photo."])
        }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return try await recognizeText(from: cgImage, orientation: orientation, recognitionLanguages: recognitionLanguages)
    }
    #elseif canImport(AppKit)
    /// Performs text recognition on the given NSImage.
    public func recognizeText(
        from image: NSImage,
        recognitionLanguages: [String]? = nil
    ) async throws -> ScannedQuoteResult {
        var proposedRect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            throw NSError(domain: "BookStride.QuoteScanner", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not retrieve CGImage from provided image."])
        }
        return try await recognizeText(from: cgImage, orientation: .up, recognitionLanguages: recognitionLanguages)
    }
    #endif
}

#if canImport(UIKit)
// MARK: - UIImage Orientation Helper
private extension CGImagePropertyOrientation {
    init(_ uiOrientation: UIImage.Orientation) {
        switch uiOrientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
#endif

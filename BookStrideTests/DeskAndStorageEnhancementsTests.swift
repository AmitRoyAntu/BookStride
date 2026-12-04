//
//  DeskAndStorageEnhancementsTests.swift
//  BookStrideTests
//
//  Unit tests for CoverImageOptimizer, BookTag helpers,
//  ReadingForecast compact ETA & fallback pace, and BookDTO extensions.
//

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum DeskAndStorageEnhancementsTests {
    public static func runAllTests() {
        print("▶ Running DeskAndStorageEnhancementsTests...")
        testBookTagEncodeAndDecode()
        testReadingForecastFallbackPaceAndCompactBadge()
        testCoverImageOptimizerCompressionAndFootprint()
        testSchemaExportPreservesQueueTagsAndRestDays()
        print("✅ DeskAndStorageEnhancementsTests passed successfully.\n")
    }
    
    private static func testBookTagEncodeAndDecode() {
        let encoded = BookTag.encodeList([.bengali, .fiction, .bengali, .nightRead])
        assert(encoded == "Bengali,Fiction,Night Read", "Duplicate tags should be deduplicated cleanly")
        
        let decoded = BookTag.decodeList(from: encoded)
        assert(decoded == [.bengali, .fiction, .nightRead], "Decoded tags should preserve order and uniqueness")
        assert(BookTag.decodeList(from: nil).isEmpty, "Nil raw tags should decode to empty list")
    }
    
    private static func testReadingForecastFallbackPaceAndCompactBadge() {
        let now = Date()
        let librarySession = ReadingSessionDTO(
            bookId: UUID(),
            startedAt: now.addingTimeInterval(-3600),
            endedAt: now.addingTimeInterval(-1800),
            status: SessionStatus.completed.rawValue,
            accumulatedActiveSeconds: 1800, // 30m
            startPage: 10,
            endPage: 30 // 20 pages in 30m = 40 pages/hr
        )
        
        // Book has no sessions of its own yet, 100 pages remaining
        let forecast = ReadingForecastService.forecastBookCompletion(
            currentPage: 50,
            totalPages: 150,
            isFinished: false,
            sessions: [],
            fallbackSessions: [librarySession],
            dailyReadingMinutes: 30,
            now: now
        )
        
        assert(forecast.status == .accurate, "Should fall back to library pace accurately")
        assert(forecast.isUsingFallbackPace == true, "Should flag fallback pace usage")
        assert(forecast.estimatedRemainingMinutes == 150, "100 pages at 40 p/hr = 150 minutes, got \(String(describing: forecast.estimatedRemainingMinutes))")
        assert(forecast.compactTimeLeftBadge == "~2h 30m left", "Compact ETA badge should format cleanly, got \(String(describing: forecast.compactTimeLeftBadge))")
    }
    
    private static func testCoverImageOptimizerCompressionAndFootprint() {
        // Synthesize an uncompressed 1200x1600 PNG image
        let width = 1200
        let height = 1600
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            fatalError("Failed to create CGContext for test image")
        }
        ctx.setFillColor(red: 0.18, green: 0.35, blue: 0.26, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 0.85, green: 0.65, blue: 0.35, alpha: 1.0)
        ctx.fill(CGRect(x: 200, y: 300, width: 800, height: 1000))
        
        guard let cgImage = ctx.makeImage() else {
            fatalError("Failed to capture test CGImage")
        }
        let pngData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil) else {
            fatalError("Failed to create PNG image destination")
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        assert(CGImageDestinationFinalize(dest), "Should finalize PNG data")
        
        let rawData = pngData as Data
        let compressed = CoverImageOptimizer.compressCoverData(rawData)
        assert(compressed.count < rawData.count, "Compressed cover (\(compressed.count)B) must be smaller than raw PNG (\(rawData.count)B)")
        assert(compressed.count < 100_000, "Compressed cover thumbnail should stay compact (<100KB), got \(compressed.count)B")
        
        let footprint = CoverImageOptimizer.calculateStorageFootprint(
            coverSizes: [compressed.count, 150_000],
            backupsDirectory: nil
        )
        assert(footprint.totalCovers == 2, "Total covers should be 2")
        assert(footprint.oversizedCovers == 1, "150KB cover should count as oversized")
        assert(!CoverImageOptimizer.formatByteCount(footprint.coverBytes).isEmpty, "Byte formatter should return non-empty label")
        
        // Verify JSON backup normalization compresses oversized cover and preserves it across backup roundtrip
        let backupCover = DataExportService.normalizedBackupCoverData(rawData)
        assert(backupCover != nil && backupCover!.count <= 90_000, "Backup cover should normalize under 90KB")
        
        let bookWithCover = BookDTO(title: "Cover Roundtrip Book", coverImageData: backupCover)
        let pkg = BookStrideBackupPackage(schemaVersion: 1, appVersion: "1.0.0", books: [bookWithCover], sessions: [], goals: nil, journalEntries: [])
        if let encoded = try? DataExportService.exportBackupToData(pkg),
           let decoded = try? DataExportService.parseAndValidateJSON(encoded) {
            assert(decoded.books.first?.coverImageData == backupCover, "Compressed cover artwork must survive cross-device JSON backup roundtrip intact")
        } else {
            fatalError("Failed to roundtrip backup package with embedded cover artwork")
        }
    }
    
    private static func testSchemaExportPreservesQueueTagsAndRestDays() {
        let book = BookDTO(
            title: "Pather Panchali",
            author: "Bibhutibhushan Bandyopadhyay",
            status: ReadingStatus.wantToRead.rawValue,
            queueOrder: 0,
            tagsRawValue: BookTag.encodeList([.bengali, .classic])
        )
        let goal = ReadingGoalDTO(
            dailyMinutes: 30,
            dailyPages: 20,
            yearlyBookTarget: 24,
            restWeekdaysRaw: "6",
            autoStreakFreezeEnabled: true
        )
        let pkg = BookStrideBackupPackage(
            schemaVersion: 1,
            appVersion: "1.0.0",
            books: [book],
            sessions: [],
            goals: goal,
            journalEntries: []
        )
        
        do {
            let encoded = try DataExportService.exportBackupToData(pkg)
            let decoded = try DataExportService.parseAndValidateJSON(encoded)
            assert(decoded.books.first?.queueOrder == 0, "queueOrder should roundtrip cleanly")
            assert(decoded.books.first?.tagsRawValue == "Bengali,Classic", "tagsRawValue should roundtrip cleanly")
            assert(decoded.goals?.restWeekdaysRaw == "6", "restWeekdaysRaw should roundtrip cleanly")
            assert(decoded.goals?.autoStreakFreezeEnabled == true, "autoStreakFreezeEnabled should roundtrip cleanly")
        } catch {
            fatalError("Backup roundtrip failed: \(error)")
        }
    }
}

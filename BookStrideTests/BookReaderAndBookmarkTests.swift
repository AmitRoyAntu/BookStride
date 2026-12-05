import Foundation
import CoreGraphics

public enum BookReaderAndBookmarkTests {
    public static func runAllTests() {
        print("▶ Running BookReaderAndBookmarkTests...")
        testBookDTOBookmarkedPagesRoundtripAndCompatibility()
        testReaderTrackingHelperPDFAndEPUBMapping()
        testInactivityAutoPauseGuard()
        testEPUBChapterAndHTMLExtraction()
        testBookFileBookmarkServiceZeroCopyDiscoveryAndOpen()
        testJPEG2000StreamDetection()
        testSpreadGroupingAndViewportRules()
        testScanContrastTrimAndThemeProcessing()
        testPageAnnotationCodingAndBackupRoundtrip()
        testAutoHidePolicyRules()
        testAnchorSlotPreservationAcrossModes()
        testJumpUndoThresholdPolicy()
        testBookStudyMarkdownExport()
        testBookMindSpoilerFenceAndRecapAndCast()
        print("✅ BookReaderAndBookmarkTests passed successfully.\n")
    }

    private static func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BookStrideReaderTest_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func testBookDTOBookmarkedPagesRoundtripAndCompatibility() {
        let original = BookDTO(
            title: "Pather Panchali",
            author: "Bibhutibhushan Bandyopadhyay",
            totalPages: 320,
            currentPage: 48,
            importedFileName: "pather_panchali.pdf",
            sourceFormat: "PDF",
            bookmarkedPagesRaw: "12,48,105"
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try! encoder.encode(original)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try! decoder.decode(BookDTO.self, from: data)
        assert(decoded.bookmarkedPagesRaw == "12,48,105", "Expected bookmarkedPagesRaw to roundtrip")

        // Verify older backups without `bookmarkedPagesRaw` decode cleanly as nil
        let legacyJSON = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Legacy Book",
          "author": "Legacy Author",
          "status": "Currently Reading",
          "createdAt": "2026-10-01T10:00:00Z",
          "updatedAt": "2026-10-01T10:00:00Z"
        }
        """.data(using: .utf8)!
        let legacyDecoded = try! decoder.decode(BookDTO.self, from: legacyJSON)
        assert(legacyDecoded.bookmarkedPagesRaw == nil, "Legacy BookDTO should decode bookmarkedPagesRaw as nil")
    }

    private static func testReaderTrackingHelperPDFAndEPUBMapping() {
        // 1-based page <-> 0-based PDF index clamping
        assert(ReaderTrackingHelper.pdfPageIndex(fromOneBasedPage: nil, pageCount: 200) == 0)
        assert(ReaderTrackingHelper.pdfPageIndex(fromOneBasedPage: 0, pageCount: 200) == 0)
        assert(ReaderTrackingHelper.pdfPageIndex(fromOneBasedPage: 1, pageCount: 200) == 0)
        assert(ReaderTrackingHelper.pdfPageIndex(fromOneBasedPage: 45, pageCount: 200) == 44)
        assert(ReaderTrackingHelper.pdfPageIndex(fromOneBasedPage: 999, pageCount: 200) == 199)
        assert(ReaderTrackingHelper.pdfPageIndex(fromOneBasedPage: 10, pageCount: 0) == 0)

        assert(ReaderTrackingHelper.oneBasedPage(fromPDFIndex: 0, pageCount: 200) == 1)
        assert(ReaderTrackingHelper.oneBasedPage(fromPDFIndex: 199, pageCount: 200) == 200)
        assert(ReaderTrackingHelper.oneBasedPage(fromPDFIndex: 500, pageCount: 200) == 200)
        assert(ReaderTrackingHelper.oneBasedPage(fromPDFIndex: -4, pageCount: 200) == 1)

        // Discovered PDF page count fills missing totalPages without overwriting manual values
        assert(ReaderTrackingHelper.resolvedTotalPages(existingTotal: nil, discoveredPDFPageCount: 312) == 312)
        assert(ReaderTrackingHelper.resolvedTotalPages(existingTotal: 0, discoveredPDFPageCount: 312) == 312)
        assert(ReaderTrackingHelper.resolvedTotalPages(existingTotal: 300, discoveredPDFPageCount: 312) == 300)

        // EPUB chapter estimation & resume index
        let estStart = ReaderTrackingHelper.epubPageEstimate(chapterIndex: 0, chapterCount: 11, totalBookPages: 201)
        let estMid = ReaderTrackingHelper.epubPageEstimate(chapterIndex: 5, chapterCount: 11, totalBookPages: 201)
        let estEnd = ReaderTrackingHelper.epubPageEstimate(chapterIndex: 10, chapterCount: 11, totalBookPages: 201)
        assert(estStart == 1 && estMid == 101 && estEnd == 201, "EPUB estimates should map cleanly")

        assert(ReaderTrackingHelper.epubChapterIndex(forOneBasedPage: 1, chapterCount: 11, totalBookPages: 201) == 0)
        assert(ReaderTrackingHelper.epubChapterIndex(forOneBasedPage: 101, chapterCount: 11, totalBookPages: 201) == 5)
        assert(ReaderTrackingHelper.epubChapterIndex(forOneBasedPage: 201, chapterCount: 11, totalBookPages: 201) == 10)
    }

    private static func testInactivityAutoPauseGuard() {
        let base = Date(timeIntervalSince1970: 1_790_000_000)
        assert(!ReaderTrackingHelper.shouldPauseForInactivity(lastInteraction: base, now: base.addingTimeInterval(120)))
        assert(!ReaderTrackingHelper.shouldPauseForInactivity(lastInteraction: base, now: base.addingTimeInterval(299)))
        assert(ReaderTrackingHelper.shouldPauseForInactivity(lastInteraction: base, now: base.addingTimeInterval(300)))
        assert(ReaderTrackingHelper.shouldPauseForInactivity(lastInteraction: base, now: base.addingTimeInterval(600)))
    }

    private static func testEPUBChapterAndHTMLExtraction() {
        let containerXML = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """

        let opfXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>পথের পাঁচালী</dc:title>
            <dc:creator>বিভূতিভূষণ বন্দ্যোপাধ্যায়</dc:creator>
          </metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx">
            <itemref idref="ch1"/>
            <itemref idref="ch2"/>
          </spine>
        </package>
        """

        let ncxXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <navMap>
            <navPoint id="n1" playOrder="1">
              <navLabel><text>বইয়ের সূচনা</text></navLabel>
              <content src="text/ch1.xhtml#top"/>
            </navPoint>
            <navPoint id="n2" playOrder="2">
              <navLabel><text>Chapter Two</text></navLabel>
              <content src="text/ch2.xhtml"/>
            </navPoint>
          </navMap>
        </ncx>
        """

        let ch1HTML = "<html><body><h1>অধ্যায় ১</h1><p>নিশ্চিন্দিপুর গ্রামের কথা।</p></body></html>"
        let ch2HTML = "<html><body><h1>Chapter 2</h1><p>Second chapter text.</p></body></html>"

        let archive = buildStoredZipArchive(entries: [
            ("META-INF/container.xml", Data(containerXML.utf8)),
            ("OEBPS/content.opf", Data(opfXML.utf8)),
            ("OEBPS/toc.ncx", Data(ncxXML.utf8)),
            ("OEBPS/text/ch1.xhtml", Data(ch1HTML.utf8)),
            ("OEBPS/text/ch2.xhtml", Data(ch2HTML.utf8))
        ])

        let chapters = BookImportService.parseEPUBChapters(from: archive)
        assert(chapters.count == 2, "Expected 2 chapters from EPUB spine, got \(chapters.count)")
        assert(chapters[0].title == "অধ্যায় ১", "Expected Bengali XHTML heading, got \(chapters[0].title)")
        assert(chapters[1].title == "Chapter 2", "Expected XHTML heading for chapter 2, got \(chapters[1].title)")
        assert(chapters[0].entryPath == "OEBPS/text/ch1.xhtml")

        let extracted1 = BookImportService.extractEPUBChapterHTML(entryPath: chapters[0].entryPath, from: archive)
        assert(extracted1?.contains("নিশ্চিন্দিপুর") == true, "Chapter 1 UTF-8 Bengali HTML should extract intact")

        let extracted2 = BookImportService.extractEPUBChapterHTML(entryPath: chapters[1].entryPath, from: archive)
        assert(extracted2?.contains("Second chapter text.") == true, "Chapter 2 HTML should extract intact")
    }

    private static func testBookFileBookmarkServiceZeroCopyDiscoveryAndOpen() {
        let folderURL = makeTempDir()
        defer { try? FileManager.default.removeItem(at: folderURL) }

        let pdfURL = folderURL.appendingPathComponent("Feluda_Samagra.pdf")
        let subFolderURL = folderURL.appendingPathComponent("Classics", isDirectory: true)
        try! FileManager.default.createDirectory(at: subFolderURL, withIntermediateDirectories: true)
        let nestedEPUBURL = subFolderURL.appendingPathComponent("Gitanjali.epub")
        let icloudStubURL = folderURL.appendingPathComponent(".Byomkesh_Omnibus.pdf.icloud")

        let samplePDFPayload = Data("%PDF-1.4\n1 0 obj\n<<>>\nendobj\n".utf8)
        let sampleEPUBPayload = Data("PK\u{03}\u{04}dummy".utf8)
        try! samplePDFPayload.write(to: pdfURL)
        try! sampleEPUBPayload.write(to: nestedEPUBURL)
        try! Data("placeholder".utf8).write(to: icloudStubURL)

        let suite = UserDefaults(suiteName: "test_book_bookmark_\(UUID().uuidString)")!
        let service = BookFileBookmarkService(userDefaults: suite, testFolderURL: folderURL)

        assert(service.isBooksFolderLinked, "Test folder should count as linked")
        let discovered = service.listFilesInBooksFolder()
        let names = Set(discovered.map { $0.fileName })
        assert(names.contains("Feluda_Samagra.pdf"), "Should find top-level PDF")
        assert(names.contains("Gitanjali.epub"), "Should find nested EPUB in subfolder")
        assert(names.contains("Byomkesh_Omnibus.pdf"), "Should strip .icloud wrapper around stub filename")

        // Open by exact name and case-insensitive filename match
        let bookId = UUID()
        assert(service.canAttemptOpen(bookId: bookId, importedFileName: "feluda_samagra.pdf"))

        let handle = try! service.openBookFileSync(
            bookId: bookId,
            importedFileName: "feluda_samagra.pdf",
            fallbackFormat: .pdf
        )
        assert(handle.format == .pdf)
        assert(handle.fileURL.lastPathComponent == "Feluda_Samagra.pdf")

        let coordinatedData = try! BookFileBookmarkService.coordinatedReadFileData(from: handle.fileURL)
        assert(coordinatedData == samplePDFPayload, "Should read exact PDF bytes in place")

        // Per-book bookmark state & unlinked error check
        let unlinkedBookId = UUID()
        service.saveBookmarkData(Data([0x01, 0x02]), for: unlinkedBookId)
        assert(service.hasDirectBookmark(for: unlinkedBookId))
        service.removeFileBookmark(for: unlinkedBookId)
        assert(!service.hasDirectBookmark(for: unlinkedBookId))

        var didThrowNotFound = false
        do {
            _ = try service.openBookFileSync(
                bookId: unlinkedBookId,
                importedFileName: "NonExistent_Book.pdf",
                fallbackFormat: .pdf
            )
        } catch BookFileAccessError.fileNotFoundInFolder {
            didThrowNotFound = true
        } catch {
            assert(false, "Unexpected error type: \(error)")
        }
        assert(didThrowNotFound, "Missing file in linked folder should throw fileNotFoundInFolder")
    }

    private static func testJPEG2000StreamDetection() {
        let jpxHeader = Data("%PDF-1.5\n1 0 obj\n<< /Subtype /Image /Filter /JPXDecode >>\nendobj\n".utf8)
        let standardHeader = Data("%PDF-1.5\n1 0 obj\n<< /Subtype /Image /Filter /DCTDecode >>\nendobj\n".utf8)

        assert(ReaderTrackingHelper.pdfDataContainsJPEG2000(jpxHeader))
        assert(!ReaderTrackingHelper.pdfDataContainsJPEG2000(standardHeader))

        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Test streaming chunk boundary > 256 KB so overlap logic is exercised
        let jpxFile = tempDir.appendingPathComponent("scanned_jp2.pdf")
        var padded = Data(repeating: 0x20, count: (256 * 1024) - 4)
        padded.append(Data("/JPXDecode".utf8))
        try! padded.write(to: jpxFile)
        assert(ReaderTrackingHelper.pdfContainsJPEG2000Streams(at: jpxFile), "Chunk overlap should detect /JPXDecode spanning 256KB boundary")

        let dctFile = tempDir.appendingPathComponent("standard.pdf")
        try! standardHeader.write(to: dctFile)
        assert(!ReaderTrackingHelper.pdfContainsJPEG2000Streams(at: dctFile))

        assert(PDFRendererPreference(rawValue: "automatic") == .automatic)
        assert(PDFRendererPreference(rawValue: "pdfium") == .pdfium)
    }

    private static func testSpreadGroupingAndViewportRules() {
        assert(ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: 0).isEmpty)
        assert(ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: 1) == [[1]])
        assert(ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: 4) == [[1], [2, 3], [4]])
        assert(ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: 5) == [[1], [2, 3], [4, 5]])

        assert(ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: 1, pageCount: 5) == 1)
        assert(ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: 2, pageCount: 5) == 2)
        assert(ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: 3, pageCount: 5) == 2)
        assert(ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: 5, pageCount: 5) == 4)

        // iPad Landscape -> spread enabled in singleSwipe; iPad Portrait & Continuous -> single column
        assert(ReaderTrackingHelper.shouldUseTwoPageSpread(
            viewportSize: CGSize(width: 1180, height: 820),
            layoutMode: .singleSwipe,
            isEnabled: true
        ))
        assert(!ReaderTrackingHelper.shouldUseTwoPageSpread(
            viewportSize: CGSize(width: 820, height: 1180),
            layoutMode: .singleSwipe,
            isEnabled: true
        ))
        assert(!ReaderTrackingHelper.shouldUseTwoPageSpread(
            viewportSize: CGSize(width: 1180, height: 820),
            layoutMode: .continuousScroll,
            isEnabled: true
        ))
        assert(!ReaderTrackingHelper.shouldUseTwoPageSpread(
            viewportSize: CGSize(width: 1180, height: 820),
            layoutMode: .singleSwipe,
            isEnabled: false
        ))
    }

    private static func testScanContrastTrimAndThemeProcessing() {
        let w = 240
        let h = 360
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            assert(false, "Failed to allocate synthetic scan bitmap")
            return
        }

        // Fill white paper, then paint dark ink ONLY in top-shifted interior block
        // CGContext user space has y=0 at bottom -> y: 160..<320 sits near TOP of CGImage
        ctx.setFillColor(red: 0.94, green: 0.93, blue: 0.90, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1.0)
        ctx.fill(CGRect(x: 50, y: 160, width: 140, height: 160))

        guard let sourceImage = ctx.makeImage() else {
            assert(false, "Failed to snapshot synthetic scan image")
            return
        }

        let cropNorm = PDFScanImageProcessor.detectContentCropRect(in: sourceImage)
        assert(cropNorm.minX > 0.12 && cropNorm.maxX < 0.88, "Left/right wide margins should trim cleanly, got \(cropNorm)")
        assert(cropNorm.minY < 0.20 && cropNorm.maxY < 0.65, "Top-shifted ink box should preserve top and crop empty bottom, got \(cropNorm)")

        let trimmed = PDFScanImageProcessor.trimWhiteMargins(sourceImage)
        assert(trimmed.width < sourceImage.width && trimmed.height < sourceImage.height, "Trimmed scan should reduce dimensions")

        let enhanced = PDFScanImageProcessor.enhanceScanContrast(sourceImage)
        assert(enhanced.width == sourceImage.width && enhanced.height == sourceImage.height)

        let twilight = PDFScanImageProcessor.themedCGImage(enhanced, theme: .twilight)
        assert(twilight.width == sourceImage.width && twilight.height == sourceImage.height)

        let sepia = PDFScanImageProcessor.themedCGImage(enhanced, theme: .sepia)
        assert(sepia.width == sourceImage.width && sepia.height == sourceImage.height)
    }

    private static func testPageAnnotationCodingAndBackupRoundtrip() {
        let highlight = PDFPageHighlightRect(
            x: 0.12,
            y: 0.28,
            width: 0.72,
            height: 0.08,
            colorHex: ReaderMarkupColor.sunbeam.rawValue
        )
        let encodedHighlights = BookPageAnnotationCoding.encodeHighlights([highlight])
        assert(encodedHighlights != nil)

        let decodedHighlights = BookPageAnnotationCoding.decodeHighlights(from: encodedHighlights)
        assert(decodedHighlights.count == 1)
        assert(abs(decodedHighlights[0].x - 0.12) < 0.0001)
        assert(decodedHighlights[0].colorHex == ReaderMarkupColor.sunbeam.rawValue)

        assert(BookPageAnnotationCoding.normalizedNote("   \n ") == nil)
        assert(BookPageAnnotationCoding.normalizedNote("  Key passage  ") == "Key passage")
        assert(BookPageAnnotationCoding.isEffectivelyEmpty(note: "  ", highlightsData: nil, drawingData: Data()))
        assert(!BookPageAnnotationCoding.isEffectivelyEmpty(note: "Check footnote", highlightsData: nil, drawingData: nil))

        // Out-of-bounds highlight normalization clamping
        let clamped = PDFPageHighlightRect(x: -0.2, y: 0.9, width: 0.5, height: 0.4)
        assert(clamped.x == 0.0)
        assert(abs(clamped.y - 0.9) < 0.0001)
        assert(abs(clamped.height - 0.1) < 0.0001)

        // Backup package roundtrip + legacy backup missing `pageAnnotations` key compatibility
        let bookId = UUID()
        let annDTO = BookPageAnnotationDTO(
            bookId: bookId,
            pageNumber: 42,
            bookmarkNote: "First meeting scene",
            highlightsData: encodedHighlights,
            drawingData: Data([0xAA, 0xBB, 0xCC])
        )
        let pkg = BookStrideBackupPackage(
            books: [BookDTO(id: bookId, title: "Gora")],
            pageAnnotations: [annDTO]
        )
        let jsonData = try! DataExportService.exportBackupToData(pkg)
        let decodedPkg = try! DataExportService.parseAndValidateJSON(jsonData)
        assert(decodedPkg.pageAnnotations.count == 1)
        assert(decodedPkg.pageAnnotations[0].pageNumber == 42)
        assert(decodedPkg.pageAnnotations[0].bookmarkNote == "First meeting scene")

        let legacyBackupJSON = """
        {
          "schemaVersion": 1,
          "appVersion": "1.0.0",
          "exportedAt": "2026-11-01T10:00:00Z",
          "books": [{ "title": "Legacy Book" }],
          "sessions": [],
          "journalEntries": []
        }
        """.data(using: .utf8)!
        let legacyPkg = try! DataExportService.parseAndValidateJSON(legacyBackupJSON)
        assert(legacyPkg.pageAnnotations.isEmpty, "Legacy backups without pageAnnotations should decode cleanly")
    }

    private static func testAutoHidePolicyRules() {
        assert(ReaderAutoHidePolicy.initialHideDelaySeconds == 3.0)
        assert(ReaderAutoHidePolicy.shouldAutoHide(
            autoHideEnabled: true,
            isChromeVisible: true,
            hasActiveOverlay: false,
            isScrubbing: false
        ))
        assert(!ReaderAutoHidePolicy.shouldAutoHide(
            autoHideEnabled: false,
            isChromeVisible: true,
            hasActiveOverlay: false,
            isScrubbing: false
        ))
        assert(!ReaderAutoHidePolicy.shouldAutoHide(
            autoHideEnabled: true,
            isChromeVisible: true,
            hasActiveOverlay: true,
            isScrubbing: false
        ))
        assert(!ReaderAutoHidePolicy.shouldAutoHide(
            autoHideEnabled: true,
            isChromeVisible: true,
            hasActiveOverlay: false,
            isScrubbing: true
        ))
    }

    private static func testAnchorSlotPreservationAcrossModes() {
        // Switching from Vertical Scroll on page 17 to Swipe + Spread resolves to spread [16, 17] -> slot 16
        let spreadSlot = ReaderTrackingHelper.pdfAnchorSlotID(
            forPage: 17,
            pageCount: 114,
            layoutMode: .singleSwipe,
            useTwoPageSpread: true
        )
        assert(spreadSlot == 16, "Page 17 in two-page spread should anchor to spread lead page 16, got \(spreadSlot)")

        // Switching back from Swipe (single or spread) to Vertical Scroll preserves exact page 17
        let scrollSlot = ReaderTrackingHelper.pdfAnchorSlotID(
            forPage: 17,
            pageCount: 114,
            layoutMode: .continuousScroll,
            useTwoPageSpread: true
        )
        assert(scrollSlot == 17, "Vertical scroll mode should anchor to exact page 17, got \(scrollSlot)")

        // Clamping safety on out-of-bounds page numbers
        assert(ReaderTrackingHelper.pdfAnchorSlotID(forPage: 0, pageCount: 20, layoutMode: .singleSwipe, useTwoPageSpread: false) == 1)
        assert(ReaderTrackingHelper.pdfAnchorSlotID(forPage: 50, pageCount: 20, layoutMode: .continuousScroll, useTwoPageSpread: false) == 20)
    }

    private static func testJumpUndoThresholdPolicy() {
        assert(!ReaderJumpUndoPolicy.shouldOfferUndo(from: 17, to: 18), "Single page step should not show jump undo")
        assert(!ReaderJumpUndoPolicy.shouldOfferUndo(from: 16, to: 18), "Spread step (2 pages) should not show jump undo")
        assert(!ReaderJumpUndoPolicy.shouldOfferUndo(from: 10, to: 13), "3-page jump is below default threshold 4")
        assert(ReaderJumpUndoPolicy.shouldOfferUndo(from: 42, to: 1), "Accidental jump to page 1 should offer undo")
        assert(ReaderJumpUndoPolicy.shouldOfferUndo(from: 10, to: 14), "Exactly 4-page jump should offer undo")
        assert(!ReaderJumpUndoPolicy.shouldOfferUndo(from: 0, to: 20), "Invalid 0 page should not offer undo")
    }

    private static func testBookStudyMarkdownExport() {
        let entry = JournalEntryDTO(
            bookId: UUID(),
            content: "ভয় পেলে মানুষ গল্প শোনে।",
            entryType: JournalEntryType.quote.rawValue,
            pageNumber: 17,
            isFavorite: true
        )
        let md = DataExportService.exportBookStudyMarkdown(
            bookTitle: "Chole Jay Bosonter Din",
            bookAuthor: "Humayun Ahmed",
            entries: [entry],
            pageNotes: [17: "Opening earthquake scene"],
            highlightedPages: [17, 24],
            bookmarkedPages: [17]
        )
        assert(md.contains("# Chole Jay Bosonter Din — Humayun Ahmed"))
        assert(md.contains("### Page 17 *(Bookmarked · Highlighted / Markup · Margin Note)*"))
        assert(md.contains("Opening earthquake scene"))
        assert(md.contains("### Page 24 *(Highlighted / Markup)*"))
        assert(md.contains("> ভয় পেলে মানুষ গল্প শোনে।"))
    }

    private static func testBookMindSpoilerFenceAndRecapAndCast() {
        let now = Date()
        let sixDaysAgo = Calendar.current.date(byAdding: .day, value: -6, to: now)!
        assert(BookMindPolicy.returningGapDays(lastReadDate: sixDaysAgo, currentPage: 74, now: now) == 6)
        assert(BookMindPolicy.returningGapDays(lastReadDate: now, currentPage: 74, now: now) == nil)
        assert(BookMindPolicy.returningGapDays(lastReadDate: sixDaysAgo, currentPage: 2, now: now) == nil)

        let pages: [Int: String] = [
            17: "দরজায় ধড়াম করে শব্দ হলো। মাজেদা খালা ঝড়ের মতো ঘরে ঢুকলেন। কাঁদো কাঁদো গলায় বললেন, ভূমিকম্প হচ্ছে তোরা জানিস না?",
            34: "বিকেলে বারান্দায় বসে মাজেদা খালা আর ভাইজান চা খাচ্ছিলেন। Arthur Pendelton arrived from London with a sealed letter.",
            74: "সন্ধ্যা নামতেই মাজেদা খালা বললেন, এবার চুপচাপ বসো, পুরোনো গল্পটা শোনো। Arthur Pendelton checked his pocket watch.",
            95: "SPOILER_SECRET_VILLAIN revealed the hidden treasure and destroyed the bridge."
        ]

        // Strict ceiling = Page 74 -> Page 95 MUST NEVER leak!
        let recap = BookMindAnalyzer.buildRecap(
            allPages: pages,
            ceilingPage: 74,
            lastReadDate: sixDaysAgo,
            now: now,
            bookmarkedPages: [17, 74, 99],
            pageNotes: [74: "Earthquake tea scene", 98: "Future spoiler note"],
            highlightedPages: [17, 92],
            journalQuotes: [(page: 17, text: "ভূমিকম্প হচ্ছে"), (page: 95, text: "Spoiler quote")]
        )
        assert(recap.ceilingPage == 74)
        assert(recap.windowStartPage == 55)
        assert(recap.lastReadLabel.contains("Page 74"))
        assert(recap.lastReadLabel.contains("6 days ago"))
        assert(!recap.bullets.isEmpty, "Recap should extract salient sentence(s) from page 74")
        assert(!recap.bullets.contains { $0.page > 74 || $0.text.contains("SPOILER_SECRET_VILLAIN") }, "Future pages must never appear in recap")
        assert(recap.userTraces.allSatisfy { $0.pageNumber <= 74 }, "Future bookmarks/notes must never appear before ceiling")

        let entities = BookMindAnalyzer.extractEntities(from: pages, ceilingPage: 74)
        let majeda = entities.first { $0.displayName.contains("মাজেদা খালা") }
        assert(majeda != nil, "Bengali kinship name মাজেদা খালা should be extracted")
        assert(majeda?.firstAppearancePage == 17)
        assert(majeda?.appearancePages == [17, 34, 74])

        // Lookup for term ONLY on Page 95 must return nil when ceiling is 74!
        let futureLookup = BookMindAnalyzer.lookupTerm("SPOILER_SECRET_VILLAIN", in: pages, ceilingPage: 74)
        assert(futureLookup == nil, "Future page term must remain hidden behind spoiler fence")

        // Advance ceiling to Page 95 -> now Page 95 unlocks cleanly
        let unlockedLookup = BookMindAnalyzer.lookupTerm("SPOILER_SECRET_VILLAIN", in: pages, ceilingPage: 95)
        assert(unlockedLookup?.firstAppearancePage == 95)

        // Cache store persistence roundtrip
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = BookMindCacheStore(baseDirectory: tempDir)
        let bookId = UUID()
        var cache = BookMindBookCache(bookId: bookId)
        cache.highestIndexedPage = 74
        cache.pages[17] = pages[17]
        store.saveCache(cache)
        let loaded = store.loadCache(for: bookId)
        assert(loaded.highestIndexedPage == 74)
        assert(loaded.pages[17] == pages[17])
    }

    private static func buildStoredZipArchive(entries: [(name: String, content: Data)]) -> Data {
        var archive = Data()
        var cdRecords: [(nameData: Data, size: UInt32, localOffset: UInt32)] = []

        func appendLE16(_ data: inout Data, _ val: UInt16) {
            data.append(UInt8(val & 0xFF))
            data.append(UInt8((val >> 8) & 0xFF))
        }
        func appendLE32(_ data: inout Data, _ val: UInt32) {
            data.append(UInt8(val & 0xFF))
            data.append(UInt8((val >> 8) & 0xFF))
            data.append(UInt8((val >> 16) & 0xFF))
            data.append(UInt8((val >> 24) & 0xFF))
        }

        for entry in entries {
            let localOffset = UInt32(archive.count)
            let nameData = Data(entry.name.utf8)
            let size = UInt32(entry.content.count)

            appendLE32(&archive, 0x04034b50)
            appendLE16(&archive, 20)
            appendLE16(&archive, 0)
            appendLE16(&archive, 0)
            appendLE16(&archive, 0)
            appendLE16(&archive, 0)
            appendLE32(&archive, 0)
            appendLE32(&archive, size)
            appendLE32(&archive, size)
            appendLE16(&archive, UInt16(nameData.count))
            appendLE16(&archive, 0)
            archive.append(nameData)
            archive.append(entry.content)

            cdRecords.append((nameData, size, localOffset))
        }

        let cdOffset = UInt32(archive.count)
        var cdData = Data()
        for rec in cdRecords {
            appendLE32(&cdData, 0x02014b50)
            appendLE16(&cdData, 20)
            appendLE16(&cdData, 20)
            appendLE16(&cdData, 0)
            appendLE16(&cdData, 0)
            appendLE16(&cdData, 0)
            appendLE16(&cdData, 0)
            appendLE32(&cdData, 0)
            appendLE32(&cdData, rec.size)
            appendLE32(&cdData, rec.size)
            appendLE16(&cdData, UInt16(rec.nameData.count))
            appendLE16(&cdData, 0)
            appendLE16(&cdData, 0)
            appendLE16(&cdData, 0)
            appendLE16(&cdData, 0)
            appendLE32(&cdData, 0)
            appendLE32(&cdData, rec.localOffset)
            cdData.append(rec.nameData)
        }
        archive.append(cdData)

        appendLE32(&archive, 0x06054b50)
        appendLE16(&archive, 0)
        appendLE16(&archive, 0)
        appendLE16(&archive, UInt16(cdRecords.count))
        appendLE16(&archive, UInt16(cdRecords.count))
        appendLE32(&archive, UInt32(cdData.count))
        appendLE32(&archive, cdOffset)
        appendLE16(&archive, 0)

        return archive
    }
}

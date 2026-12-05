import Foundation

public enum BookReaderAndBookmarkTests {
    public static func runAllTests() {
        print("▶ Running BookReaderAndBookmarkTests...")
        testBookDTOBookmarkedPagesRoundtripAndCompatibility()
        testReaderTrackingHelperPDFAndEPUBMapping()
        testInactivityAutoPauseGuard()
        testEPUBChapterAndHTMLExtraction()
        testBookFileBookmarkServiceZeroCopyDiscoveryAndOpen()
        testJPEG2000StreamDetection()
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

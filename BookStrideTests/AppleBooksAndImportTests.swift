//
//  AppleBooksAndImportTests.swift
//  BookStrideTests
//
//  Unit tests for Apple Books URL validation, store search links,
//  EPUB/PDF import metadata extraction, and duplicate detection.
//

import Foundation

public enum AppleBooksAndImportTests {
    public static func runAllTests() {
        print("▶ Running AppleBooksAndImportTests...")
        testAppleBooksURLValidation()
        testAppleBooksSearchURL()
        testDuplicateDetection()
        testModelSourceFormatAccessors()
        testExtractMetadataMethodSignature()
        testIncomingShareItemEncodingAndAppleBooksSupport()
        testEPUBCentralDirectoryAndCoverExtraction()
        print("✅ AppleBooksAndImportTests passed successfully.\n")
    }
    
    private static func testAppleBooksURLValidation() {
        // Valid Apple Books schemes
        assert(AppleBooksService.isValidAppleBooksURL("ibooks://"), "ibooks:// should be valid")
        assert(AppleBooksService.isValidAppleBooksURL("ibooks://assetid/12345"), "ibooks asset link should be valid")
        assert(AppleBooksService.isValidAppleBooksURL("itms-books://itunes.apple.com/book/id123"), "itms-books:// should be valid")
        assert(AppleBooksService.isValidAppleBooksURL("https://books.apple.com/us/book/clean-code/id123456"), "Web books.apple.com should be valid")
        assert(AppleBooksService.isValidAppleBooksURL("  https://books.apple.com/gb/book/atomic-habits/id789  "), "URL with whitespace should be trimmed and valid")
        
        // Invalid URLs
        assert(!AppleBooksService.isValidAppleBooksURL(""), "Empty string must not be valid")
        assert(!AppleBooksService.isValidAppleBooksURL("   "), "Whitespace must not be valid")
        assert(!AppleBooksService.isValidAppleBooksURL("not a url"), "Plain text must not be valid")
        assert(!AppleBooksService.isValidAppleBooksURL("https://google.com"), "Non-Apple Books host must not be valid")
        assert(!AppleBooksService.isValidAppleBooksURL("https://amazon.com/dp/B08XYZ"), "Amazon link must not be valid")
        assert(!AppleBooksService.isValidAppleBooksURL("file:///path/to/book.pdf"), "Local file URL must not be accepted as Apple Books URL")
    }
    
    private static func testAppleBooksSearchURL() {
        let url1 = AppleBooksService.searchStoreURL(title: "Atomic Habits", author: "James Clear")
        assert(url1 != nil, "Search URL should be generated")
        assert(url1!.absoluteString.contains("books.apple.com/us/search?term="), "Should point to books.apple.com search")
        assert(url1!.absoluteString.contains("Atomic"), "Should contain title")
        assert(url1!.absoluteString.contains("Clear"), "Should contain author")
        
        // Title only
        let url2 = AppleBooksService.searchStoreURL(title: "The Hobbit", author: "")
        assert(url2 != nil, "Title-only search URL should be generated")
        assert(url2!.absoluteString.contains("Hobbit"), "Should contain title")
        
        // Special characters
        let url3 = AppleBooksService.searchStoreURL(title: "Design & Architecture: Clean?", author: "")
        assert(url3 != nil, "Search URL with special characters should be percent encoded")
    }
    
    private static func testDuplicateDetection() {
        let existingBooks = [
            BookDTO(title: "Thinking, Fast and Slow", author: "Daniel Kahneman"),
            BookDTO(title: "Atomic Habits", author: "James Clear"),
            BookDTO(title: "Deep Work", author: "Cal Newport")
        ]
        
        // Exact match
        let dup1 = BookImportService.findDuplicate(title: "Atomic Habits", author: "James Clear", in: existingBooks)
        assert(dup1 != nil, "Exact match should detect duplicate")
        assert(dup1?.title == "Atomic Habits", "Matched title should be Atomic Habits")
        
        // Case-insensitive match
        let dup2 = BookImportService.findDuplicate(title: "thinking, fast and slow", author: "daniel kahneman", in: existingBooks)
        assert(dup2 != nil, "Case-insensitive match should detect duplicate")
        
        // Trimmed whitespace match
        let dup3 = BookImportService.findDuplicate(title: "  Deep Work  ", author: "Cal Newport ", in: existingBooks)
        assert(dup3 != nil, "Whitespace-trimmed match should detect duplicate")
        
        // Substantially different books
        let notDup = BookImportService.findDuplicate(title: "Slow Thinking", author: "Someone Else", in: existingBooks)
        assert(notDup == nil, "Different book should not detect duplicate")
        
        let notDup2 = BookImportService.findDuplicate(title: "Atomic Design", author: "Brad Frost", in: existingBooks)
        assert(notDup2 == nil, "Book with partial title match should not detect duplicate")
    }
    
    private static func testModelSourceFormatAccessors() {
        let metadata = ExtractedBookMetadata(
            title: "Sample EPUB",
            author: "Author Name",
            totalPages: 250,
            format: .epub,
            fileName: "sample.epub",
            isDRMProtected: false,
            appleBooksURL: "https://books.apple.com/us/book/id123"
        )
        assert(metadata.format == .epub, "Format should be EPUB")
        assert(metadata.totalPages == 250, "Total pages should be 250")
        assert(!metadata.isDRMProtected, "Should not be DRM protected")
        assert(metadata.appleBooksURL != nil, "appleBooksURL should be preserved")
        
        let bookDTO = BookDTO(
            title: "Sample PDF",
            author: "Author",
            appleBooksURL: "ibooks://",
            importedFileName: "sample.pdf",
            sourceFormat: "PDF"
        )
        assert(bookDTO.sourceFormat == "PDF", "sourceFormat should be PDF")
        assert(bookDTO.importedFileName == "sample.pdf", "importedFileName should match")
        assert(bookDTO.appleBooksURL == "ibooks://", "appleBooksURL should match")
    }
    
    private static func testExtractMetadataMethodSignature() {
        // Verify extractMetadata throws expected unsupportedFormat on non-existent or unsupported file format
        let dummyURL = URL(fileURLWithPath: "/tmp/nonexistent.docx")
        do {
            _ = try BookImportService.extractMetadata(from: dummyURL)
            assert(false, "Should have thrown unsupported format error")
        } catch let BookImportError.unsupportedFormat(ext) {
            assert(ext == "docx", "Expected docx extension in error: \(ext)")
        } catch {
            // Any other error is acceptable if system restricts path
        }
    }
    
    private static func testIncomingShareItemEncodingAndAppleBooksSupport() {
        let sampleCover = "cover-data".data(using: .utf8)
        let item = IncomingShareItem(
            type: .url,
            title: "Atomic Habits",
            author: "James Clear",
            urlString: "https://books.apple.com/us/book/atomic-habits/id1396349942",
            targetDestination: "library",
            totalPages: 320,
            coverImageData: sampleCover
        )
        
        assert(item.title == "Atomic Habits", "Title should match")
        assert(item.author == "James Clear", "Author should match")
        assert(item.totalPages == 320, "Total pages should be 320")
        assert(item.coverImageData == sampleCover, "Cover data should match")
        assert(AppleBooksService.isValidAppleBooksURL(item.urlString ?? ""), "URL must be valid Apple Books link")
        
        // Test JSON encode/decode
        do {
            let encoded = try JSONEncoder().encode(item)
            let decoded = try JSONDecoder().decode(IncomingShareItem.self, from: encoded)
            assert(decoded.id == item.id, "Decoded id should match")
            assert(decoded.title == item.title, "Decoded title should match")
            assert(decoded.totalPages == 320, "Decoded totalPages should match")
            assert(decoded.urlString == item.urlString, "Decoded urlString should match")
            assert(decoded.coverImageData == sampleCover, "Decoded coverImageData should match")
        } catch {
            assert(false, "IncomingShareItem must encode/decode cleanly: \(error)")
        }
    }
    
    private static func testEPUBCentralDirectoryAndCoverExtraction() {
        let containerXML = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles>
                <rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/>
            </rootfiles>
        </container>
        """
        let opfXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>The Pragmatic Reader</dc:title>
                <dc:creator>Ada Lovelace</dc:creator>
                <dc:description>&lt;p&gt;Notes &amp;amp; <i>wisdom</i>&lt;/p&gt;</dc:description>
                <meta name="cover" content="cover-image-id"/>
            </metadata>
            <manifest>
                <item id="cover-image-id" href="images/cover.png" media-type="image/png"/>
            </manifest>
        </package>
        """
        let fakeCoverBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        
        let zipData = buildStoredZipWithDataDescriptorAndCD(entries: [
            ("META-INF/container.xml", Data(containerXML.utf8)),
            ("OEBPS/package.opf", Data(opfXML.utf8)),
            ("OEBPS/images/cover.png", fakeCoverBytes)
        ])
        
        do {
            let meta = try BookImportService.parseEPUBData(zipData, fileName: "pragmatic.epub")
            assert(meta.title == "The Pragmatic Reader", "EPUB title mismatch: \(meta.title)")
            assert(meta.author == "Ada Lovelace", "EPUB author mismatch: \(meta.author)")
            assert(meta.coverImageData == fakeCoverBytes, "EPUB cover image should be extracted")
            assert(meta.bookDescription == "Notes & wisdom", "Description HTML/entities should be cleaned, got: \(String(describing: meta.bookDescription))")
        } catch {
            assert(false, "parseEPUBData should succeed on data-descriptor ZIP with Central Directory: \(error)")
        }
    }
    
    private static func buildStoredZipWithDataDescriptorAndCD(entries: [(name: String, content: Data)]) -> Data {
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
            
            // Local file header with compressedSize == 0 (simulating bit-3 Data Descriptor)
            appendLE32(&archive, 0x04034b50)
            appendLE16(&archive, 20)
            appendLE16(&archive, 0x0008) // data descriptor flag
            appendLE16(&archive, 0)      // stored
            appendLE16(&archive, 0)
            appendLE16(&archive, 0)
            appendLE32(&archive, 0)
            appendLE32(&archive, 0)      // zero compressedSize in local header
            appendLE32(&archive, 0)      // zero uncompressedSize in local header
            appendLE16(&archive, UInt16(nameData.count))
            appendLE16(&archive, 0)
            archive.append(nameData)
            archive.append(entry.content)
            // Data descriptor after data
            appendLE32(&archive, 0x08074b50)
            appendLE32(&archive, 0)
            appendLE32(&archive, size)
            appendLE32(&archive, size)
            
            cdRecords.append((nameData, size, localOffset))
        }
        
        let cdOffset = UInt32(archive.count)
        var cdData = Data()
        for rec in cdRecords {
            appendLE32(&cdData, 0x02014b50)
            appendLE16(&cdData, 20)
            appendLE16(&cdData, 20)
            appendLE16(&cdData, 0x0008)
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
        
        // End of Central Directory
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

//
//  BookImportService.swift
//  BookStride
//
//  Extracts metadata and thumbnails from compatible EPUB and PDF files.
//  Detects DRM protection, avoids large file storage duplication, and detects library duplicates.
//

import Foundation
import PDFKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import zlib

public enum BookImportError: LocalizedError, Equatable {
    case unsupportedFormat(String)
    case securityScopeAccessDenied
    case corruptedFile(String)
    case drmProtected(String)
    case unreadableFile
    
    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "The file format \".\(ext.uppercased())\" is not supported. Please import an EPUB or PDF."
        case .securityScopeAccessDenied:
            return "Permission to access this document was denied by iPadOS security."
        case .corruptedFile(let reason):
            return "Unable to parse book: \(reason)"
        case .drmProtected(let details):
            return "This file is protected by Digital Rights Management (DRM). BookStride cannot read DRM-protected files: \(details)"
        case .unreadableFile:
            return "The selected file could not be read."
        }
    }
}

public struct ExtractedBookMetadata: Identifiable, Equatable, Sendable {
    public let id: UUID = UUID()
    public var title: String
    public var author: String
    public var totalPages: Int?
    public var bookDescription: String?
    public var coverImageData: Data?
    public var format: BookSourceFormat
    public var fileName: String
    public var isDRMProtected: Bool
    public var appleBooksURL: String?
    public var sourceBookmarkData: Data?
    
    public init(
        title: String,
        author: String = "",
        totalPages: Int? = nil,
        bookDescription: String? = nil,
        coverImageData: Data? = nil,
        format: BookSourceFormat,
        fileName: String,
        isDRMProtected: Bool = false,
        appleBooksURL: String? = nil,
        sourceBookmarkData: Data? = nil
    ) {
        self.title = title
        self.author = author
        self.totalPages = totalPages
        self.bookDescription = bookDescription
        self.coverImageData = coverImageData
        self.format = format
        self.fileName = fileName
        self.isDRMProtected = isDRMProtected
        self.appleBooksURL = appleBooksURL
        self.sourceBookmarkData = sourceBookmarkData
    }
}

public struct EPUBChapterItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let index: Int
    public let title: String
    public let entryPath: String
    
    public init(index: Int, title: String, entryPath: String) {
        self.id = "\(index)_\(entryPath)"
        self.index = index
        self.title = title
        self.entryPath = entryPath
    }
}

public enum BookImportService {
    
    // MARK: - Primary Parser
    
    /// Parses a document URL (EPUB or PDF) with security scope handling.
    public static func parseDocument(at url: URL) throws -> ExtractedBookMetadata {
        let isSecScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isSecScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        let fileExtension = url.pathExtension.lowercased()
        let fileName = url.lastPathComponent
        
        var metadata: ExtractedBookMetadata
        switch fileExtension {
        case "pdf":
            metadata = try parsePDF(at: url, fileName: fileName)
        case "epub":
            metadata = try parseEPUB(at: url, fileName: fileName)
        default:
            throw BookImportError.unsupportedFormat(fileExtension.isEmpty ? "unknown" : fileExtension)
        }
        
        // Capture persistent security-scoped bookmark while access is open so zero duplicate copies are stored
        #if os(macOS)
        let bookmarkOptions: URL.BookmarkCreationOptions = .withSecurityScope
        #else
        let bookmarkOptions: URL.BookmarkCreationOptions = []
        #endif
        metadata.sourceBookmarkData = try? url.bookmarkData(
            options: bookmarkOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        return metadata
    }
    
    /// Extracts metadata and thumbnail from an EPUB or PDF file URL.
    public static func extractMetadata(from url: URL) throws -> ExtractedBookMetadata {
        try parseDocument(at: url)
    }
    
    // MARK: - PDF Parser
    
    private static func parsePDF(at url: URL, fileName: String) throws -> ExtractedBookMetadata {
        guard let pdfDocument = PDFDocument(url: url) else {
            throw BookImportError.corruptedFile("The PDF document could not be loaded.")
        }
        
        let attributes = pdfDocument.documentAttributes ?? [:]
        
        // Title extraction with clean fallback
        var title = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if title.isEmpty {
            title = sanitizeFileNameAsTitle(fileName)
        }
        
        let author = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let description = (attributes[PDFDocumentAttribute.subjectAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let pageCount = pdfDocument.pageCount > 0 ? pdfDocument.pageCount : nil
        
        // Extract first page as cover thumbnail
        var coverData: Data? = nil
        if let firstPage = pdfDocument.page(at: 0) {
            let thumbSize = CGSize(width: 320, height: 460)
            let thumb = firstPage.thumbnail(of: thumbSize, for: .cropBox)
            #if canImport(UIKit)
            coverData = thumb.jpegData(compressionQuality: 0.8)
            #elseif canImport(AppKit)
            if let tiff = thumb.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiff) {
                coverData = bitmap.representation(using: .jpeg, properties: [:])
            }
            #endif
        }
        
        return ExtractedBookMetadata(
            title: title,
            author: author,
            totalPages: pageCount,
            bookDescription: description,
            coverImageData: CoverImageOptimizer.compressOptionalCoverData(coverData),
            format: .pdf,
            fileName: fileName,
            isDRMProtected: pdfDocument.isEncrypted
        )
    }
    
    // MARK: - EPUB Parser (ZIP Container + OPF XML)
    
    private static func parseEPUB(at url: URL, fileName: String) throws -> ExtractedBookMetadata {
        guard let fileData = try? Data(contentsOf: url) else {
            throw BookImportError.unreadableFile
        }
        
        return try parseEPUBData(fileData, fileName: fileName)
    }
    
    /// Parses the OPF `<spine>` reading order and extracts ordered chapters for on-demand EPUB rendering.
    public static func parseEPUBChapters(from data: Data) -> [EPUBChapterItem] {
        let entries = parseZipEntries(data: data)
        guard !entries.isEmpty else { return [] }
        
        var opfEntry: ZipEntryHeader? = nil
        if let containerEntry = entries.first(where: { $0.fileName.lowercased() == "meta-inf/container.xml" }),
           let containerData = extractEntryData(entry: containerEntry, from: data),
           let containerXML = String(data: containerData, encoding: .utf8) ?? String(data: containerData, encoding: .isoLatin1),
           let rootPath = parseContainerRootfilePath(xml: containerXML) {
            let normalizedRoot = rootPath.removingPercentEncoding ?? rootPath
            opfEntry = entries.first(where: { $0.fileName == normalizedRoot })
                ?? entries.first(where: { $0.fileName.caseInsensitiveCompare(normalizedRoot) == .orderedSame })
        }
        if opfEntry == nil {
            opfEntry = entries.first(where: { $0.fileName.lowercased().hasSuffix(".opf") })
        }
        guard let opfEntry,
              let opfData = extractEntryData(entry: opfEntry, from: data),
              let opfXML = String(data: opfData, encoding: .utf8) ?? String(data: opfData, encoding: .isoLatin1) else {
            return []
        }
        
        // Map manifest item id -> href
        var manifestHrefById: [String: String] = [:]
        if let itemRegex = try? NSRegularExpression(pattern: "<item\\b[^>]*>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let range = NSRange(opfXML.startIndex..<opfXML.endIndex, in: opfXML)
            for match in itemRegex.matches(in: opfXML, options: [], range: range) {
                if let tagRange = Range(match.range, in: opfXML) {
                    let tag = String(opfXML[tagRange])
                    if let id = extractAttribute("id", from: tag),
                       let href = extractAttribute("href", from: tag) {
                        manifestHrefById[id] = href
                    }
                }
            }
        }
        
        // Parse ordered <itemref idref="..."/> entries inside <spine>
        var orderedPaths: [String] = []
        if let refRegex = try? NSRegularExpression(pattern: "<itemref\\b[^>]*>", options: [.caseInsensitive]) {
            let range = NSRange(opfXML.startIndex..<opfXML.endIndex, in: opfXML)
            for match in refRegex.matches(in: opfXML, options: [], range: range) {
                if let tagRange = Range(match.range, in: opfXML) {
                    let tag = String(opfXML[tagRange])
                    if let idref = extractAttribute("idref", from: tag),
                       let href = manifestHrefById[idref] {
                        let resolved = resolveRelativePath(href, relativeTo: opfEntry.fileName)
                        let decoded = resolved.removingPercentEncoding ?? resolved
                        orderedPaths.append(decoded)
                    }
                }
            }
        }
        
        if orderedPaths.isEmpty {
            orderedPaths = entries
                .map(\.fileName)
                .filter {
                    let lower = $0.lowercased()
                    return lower.hasSuffix(".xhtml") || lower.hasSuffix(".html") || lower.hasSuffix(".htm")
                }
                .sorted()
        }
        
        var chapters: [EPUBChapterItem] = []
        for (idx, path) in orderedPaths.enumerated() {
            var chapterTitle = "Chapter \(idx + 1)"
            if let entry = entries.first(where: { $0.fileName == path })
                ?? entries.first(where: { $0.fileName.caseInsensitiveCompare(path) == .orderedSame }),
               let rawData = extractEntryData(entry: entry, from: data),
               let html = String(data: rawData, encoding: .utf8) ?? String(data: rawData, encoding: .isoLatin1) {
                if let heading = parseFirstHeading(fromHTML: html), !heading.isEmpty {
                    chapterTitle = heading
                }
            }
            chapters.append(EPUBChapterItem(index: idx, title: chapterTitle, entryPath: path))
        }
        return chapters
    }
    
    /// Extracts raw UTF-8 HTML string for a single EPUB spine entry path on demand.
    public static func extractEPUBChapterHTML(entryPath: String, from archiveData: Data) -> String? {
        let entries = parseZipEntries(data: archiveData)
        guard let entry = entries.first(where: { $0.fileName == entryPath })
            ?? entries.first(where: { $0.fileName.caseInsensitiveCompare(entryPath) == .orderedSame }),
              let data = extractEntryData(entry: entry, from: archiveData) else {
            return nil
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }
    
    private static func parseFirstHeading(fromHTML html: String) -> String? {
        for tag in ["h1", "h2", "title"] {
            let pattern = "<\(tag)(?:\\s[^>]*)?>(.*?)</\(tag)>"
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                let range = NSRange(html.startIndex..<html.endIndex, in: html)
                if let match = regex.firstMatch(in: html, options: [], range: range),
                   let capRange = Range(match.range(at: 1), in: html) {
                    let cleaned = cleanXMLText(String(html[capRange]))
                    if !cleaned.isEmpty && cleaned.count <= 80 {
                        return cleaned
                    }
                }
            }
        }
        return nil
    }
    
    /// Parses raw EPUB binary data. Public for pure unit testability.
    public static func parseEPUBData(_ data: Data, fileName: String) throws -> ExtractedBookMetadata {
        let entries = parseZipEntries(data: data)
        guard !entries.isEmpty else {
            throw BookImportError.corruptedFile("Not a valid EPUB ZIP archive.")
        }
        
        // 1. Check for DRM indicators
        let hasEncryption = entries.contains(where: {
            $0.fileName.contains("encryption.xml") || $0.fileName.contains("rights.xml")
        })
        
        // 2. Locate OPF package document via META-INF/container.xml, falling back to first .opf entry
        var opfEntry: ZipEntryHeader? = nil
        if let containerEntry = entries.first(where: { $0.fileName.lowercased() == "meta-inf/container.xml" }),
           let containerData = extractEntryData(entry: containerEntry, from: data),
           let containerXML = String(data: containerData, encoding: .utf8) ?? String(data: containerData, encoding: .isoLatin1),
           let rootPath = parseContainerRootfilePath(xml: containerXML) {
            let normalizedRoot = rootPath.removingPercentEncoding ?? rootPath
            opfEntry = entries.first(where: { $0.fileName == normalizedRoot })
                ?? entries.first(where: { $0.fileName.caseInsensitiveCompare(normalizedRoot) == .orderedSame })
        }
        if opfEntry == nil {
            opfEntry = entries.first(where: { $0.fileName.lowercased().hasSuffix(".opf") })
        }
        
        var opfXML: String? = nil
        if let opfEntry, let decompressed = extractEntryData(entry: opfEntry, from: data) {
            opfXML = String(data: decompressed, encoding: .utf8) ?? String(data: decompressed, encoding: .isoLatin1)
        }
        
        // 3. Extract metadata and optional cover image from OPF
        var title = ""
        var author = ""
        var description: String? = nil
        var coverImageData: Data? = nil
        
        if let xml = opfXML {
            let tags = parseXMLTags(xml: xml)
            title = tags.title ?? ""
            author = tags.author ?? ""
            description = tags.description
            
            if let opfPath = opfEntry?.fileName,
               let coverHref = parseCoverImageHref(opfXML: xml) {
                let resolvedCoverPath = resolveRelativePath(coverHref, relativeTo: opfPath)
                let decodedCoverPath = resolvedCoverPath.removingPercentEncoding ?? resolvedCoverPath
                if let coverEntry = entries.first(where: { $0.fileName == decodedCoverPath })
                    ?? entries.first(where: { $0.fileName.caseInsensitiveCompare(decodedCoverPath) == .orderedSame }) {
                    coverImageData = extractEntryData(entry: coverEntry, from: data)
                }
            }
        }
        
        if title.isEmpty {
            title = sanitizeFileNameAsTitle(fileName)
        }
        
        return ExtractedBookMetadata(
            title: title,
            author: author,
            totalPages: nil, // EPUBs are reflowable; readers track progress or adjust pages
            bookDescription: description,
            coverImageData: CoverImageOptimizer.compressOptionalCoverData(coverImageData),
            format: .epub,
            fileName: fileName,
            isDRMProtected: hasEncryption
        )
    }
    
    // MARK: - Duplicate Detection
    
    /// Checks whether an item with a matching title and author already exists in a given collection.
    public static func findDuplicate<T>(
        title: String,
        author: String = "",
        in items: [T],
        titleOf: (T) -> String,
        authorOf: (T) -> String
    ) -> T? {
        let normNewTitle = normalizeString(title)
        let normNewAuthor = normalizeString(author)
        guard !normNewTitle.isEmpty else { return nil }
        
        for item in items {
            let normBookTitle = normalizeString(titleOf(item))
            let normBookAuthor = normalizeString(authorOf(item))
            
            // Exact title match
            if normBookTitle == normNewTitle {
                // If authors are provided and match, or either is blank
                if normNewAuthor.isEmpty || normBookAuthor.isEmpty || normNewAuthor == normBookAuthor {
                    return item
                }
            }
        }
        
        return nil
    }
    
    /// Convenience duplicate detection for BookDTO collections.
    public static func findDuplicate(
        title: String,
        author: String = "",
        in existingBooks: [BookDTO]
    ) -> BookDTO? {
        findDuplicate(title: title, author: author, in: existingBooks, titleOf: { $0.title }, authorOf: { $0.author })
    }
    
    // MARK: - Helpers & ZIP / XML Parsing
    
    public static func normalizeString(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
    
    public static func sanitizeFileNameAsTitle(_ fileName: String) -> String {
        let nameWithoutExt = (fileName as NSString).deletingPathExtension
        return nameWithoutExt
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    public static func parseXMLTags(xml: String) -> (title: String?, author: String?, description: String?) {
        func extract(tag: String) -> String? {
            let pattern = "<\(tag)(?:\\s[^>]*)?>(.*?)</\(tag)>"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
                return nil
            }
            let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
            if let match = regex.firstMatch(in: xml, options: [], range: range),
               let tagRange = Range(match.range(at: 1), in: xml) {
                let raw = String(xml[tagRange])
                let cleaned = cleanXMLText(raw)
                return cleaned.isEmpty ? nil : cleaned
            }
            return nil
        }
        
        let title = extract(tag: "dc:title") ?? extract(tag: "title")
        let author = extract(tag: "dc:creator") ?? extract(tag: "author")
        let desc = extract(tag: "dc:description") ?? extract(tag: "description")
        
        return (title, author, desc)
    }
    
    private static func cleanXMLText(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "<![CDATA[", with: "")
            .replacingOccurrences(of: "]]>", with: "")
        
        func decodeCommonEntities(_ input: String) -> String {
            let entities: [(String, String)] = [
                ("&lt;", "<"),
                ("&gt;", ">"),
                ("&quot;", "\""),
                ("&apos;", "'"),
                ("&#39;", "'"),
                ("&#x27;", "'"),
                ("&nbsp;", " "),
                ("&mdash;", "—"),
                ("&ndash;", "–"),
                ("&rsquo;", "’"),
                ("&lsquo;", "‘"),
                ("&rdquo;", "”"),
                ("&ldquo;", "“"),
                ("&hellip;", "…"),
                ("&amp;", "&")
            ]
            var out = input
            for (entity, replacement) in entities {
                out = out.replacingOccurrences(of: entity, with: replacement)
            }
            return out
        }
        
        // 1. XML-unescape first (handles HTML escaped inside <dc:description>, e.g. &lt;p&gt;)
        text = decodeCommonEntities(text)
        
        // 2. Strip HTML tags and normalize paragraph/line breaks
        text = text
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        
        // 3. Decode any remaining HTML entities (e.g. &amp;amp; inside escaped HTML)
        text = decodeCommonEntities(text)
        
        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private static func parseContainerRootfilePath(xml: String) -> String? {
        let pattern = "<rootfile[^>]*\\bfull-path=[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        if let match = regex.firstMatch(in: xml, options: [], range: range),
           let pathRange = Range(match.range(at: 1), in: xml) {
            return String(xml[pathRange])
        }
        return nil
    }
    
    private static func parseCoverImageHref(opfXML: String) -> String? {
        // Check EPUB 3: <item ... properties="...cover-image..." ... href="..."/>
        if let itemRegex = try? NSRegularExpression(pattern: "<item\\b[^>]*>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let fullRange = NSRange(opfXML.startIndex..<opfXML.endIndex, in: opfXML)
            let matches = itemRegex.matches(in: opfXML, options: [], range: fullRange)
            
            for match in matches {
                guard let tagRange = Range(match.range, in: opfXML) else { continue }
                let tag = String(opfXML[tagRange])
                if let props = extractAttribute("properties", from: tag),
                   props.split(separator: " ").contains(where: { $0.caseInsensitiveCompare("cover-image") == .orderedSame }),
                   let href = extractAttribute("href", from: tag) {
                    return href
                }
            }
            
            // Check EPUB 2: <meta name="cover" content="COVER_ID"/> -> <item id="COVER_ID" href="..."/>
            if let metaRegex = try? NSRegularExpression(pattern: "<meta\\b[^>]*>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                let metaMatches = metaRegex.matches(in: opfXML, options: [], range: fullRange)
                var coverItemId: String? = nil
                for match in metaMatches {
                    guard let tagRange = Range(match.range, in: opfXML) else { continue }
                    let tag = String(opfXML[tagRange])
                    if extractAttribute("name", from: tag)?.caseInsensitiveCompare("cover") == .orderedSame,
                       let content = extractAttribute("content", from: tag), !content.isEmpty {
                        coverItemId = content
                        break
                    }
                }
                
                if let coverId = coverItemId {
                    for match in matches {
                        guard let tagRange = Range(match.range, in: opfXML) else { continue }
                        let tag = String(opfXML[tagRange])
                        if extractAttribute("id", from: tag) == coverId,
                           let href = extractAttribute("href", from: tag) {
                            return href
                        }
                    }
                }
            }
        }
        return nil
    }
    
    private static func extractAttribute(_ name: String, from tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(tag.startIndex..<tag.endIndex, in: tag)
        if let match = regex.firstMatch(in: tag, options: [], range: range),
           let valRange = Range(match.range(at: 1), in: tag) {
            return String(tag[valRange])
        }
        return nil
    }
    
    private static func resolveRelativePath(_ href: String, relativeTo baseFilePath: String) -> String {
        let baseDir = (baseFilePath as NSString).deletingLastPathComponent
        let combined = baseDir.isEmpty ? href : (baseDir as NSString).appendingPathComponent(href)
        var components: [String] = []
        for part in combined.components(separatedBy: "/") {
            if part.isEmpty || part == "." { continue }
            if part == ".." {
                if !components.isEmpty { components.removeLast() }
            } else {
                components.append(part)
            }
        }
        return components.joined(separator: "/")
    }
    
    public struct ZipEntryHeader {
        public let fileName: String
        public let compressionMethod: UInt16
        public let compressedSize: Int
        public let uncompressedSize: Int
        public let dataOffset: Int
    }
    
    public static func parseZipEntries(data: Data) -> [ZipEntryHeader] {
        // Prefer Central Directory parsing so archives using bit-3 Data Descriptors parse accurately
        let cdEntries = parseZipEntriesFromCentralDirectory(data: data)
        if !cdEntries.isEmpty {
            return cdEntries
        }
        
        var entries: [ZipEntryHeader] = []
        var offset = 0
        let totalCount = data.count
        
        data.withUnsafeBytes { rawBuffer in
            guard let bytes = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            
            while offset + 30 <= totalCount {
                // Check local file header signature 0x04034b50 (PK\003\004)
                let sig = readUInt32LE(bytes, offset: offset)
                guard sig == 0x04034b50 else { break }
                
                let method = readUInt16LE(bytes, offset: offset + 8)
                let compSize = Int(readUInt32LE(bytes, offset: offset + 18))
                let uncompSize = Int(readUInt32LE(bytes, offset: offset + 22))
                let nameLen = Int(readUInt16LE(bytes, offset: offset + 26))
                let extraLen = Int(readUInt16LE(bytes, offset: offset + 28))
                
                let nameOffset = offset + 30
                guard nameOffset + nameLen <= totalCount else { break }
                
                let nameData = Data(bytes: bytes.advanced(by: nameOffset), count: nameLen)
                let fileName = String(data: nameData, encoding: .utf8) ?? ""
                
                let dataStart = nameOffset + nameLen + extraLen
                guard dataStart <= totalCount else { break }
                
                entries.append(
                    ZipEntryHeader(
                        fileName: fileName,
                        compressionMethod: method,
                        compressedSize: compSize,
                        uncompressedSize: uncompSize,
                        dataOffset: dataStart
                    )
                )
                
                offset = dataStart + compSize
            }
        }
        
        return entries
    }
    
    private static func parseZipEntriesFromCentralDirectory(data: Data) -> [ZipEntryHeader] {
        let totalCount = data.count
        guard totalCount >= 22 else { return [] }
        
        var entries: [ZipEntryHeader] = []
        data.withUnsafeBytes { rawBuffer in
            guard let bytes = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            
            // Search backwards for End of Central Directory (0x06054b50)
            let minOffset = max(0, totalCount - 65557)
            var eocdOffset: Int? = nil
            var pos = totalCount - 22
            while pos >= minOffset {
                if readUInt32LE(bytes, offset: pos) == 0x06054b50 {
                    eocdOffset = pos
                    break
                }
                pos -= 1
            }
            
            guard let eocd = eocdOffset else { return }
            let cdSize = Int(readUInt32LE(bytes, offset: eocd + 12))
            let cdOffset = Int(readUInt32LE(bytes, offset: eocd + 16))
            guard cdOffset >= 0, cdSize > 0, cdOffset + cdSize <= totalCount else { return }
            
            var offset = cdOffset
            let cdEnd = cdOffset + cdSize
            while offset + 46 <= cdEnd {
                let sig = readUInt32LE(bytes, offset: offset)
                guard sig == 0x02014b50 else { break }
                
                let method = readUInt16LE(bytes, offset: offset + 10)
                let compSize = Int(readUInt32LE(bytes, offset: offset + 20))
                let uncompSize = Int(readUInt32LE(bytes, offset: offset + 24))
                let nameLen = Int(readUInt16LE(bytes, offset: offset + 28))
                let extraLen = Int(readUInt16LE(bytes, offset: offset + 30))
                let commentLen = Int(readUInt16LE(bytes, offset: offset + 32))
                let localHeaderOffset = Int(readUInt32LE(bytes, offset: offset + 42))
                
                let nameStart = offset + 46
                guard nameStart + nameLen <= cdEnd else { break }
                let nameData = Data(bytes: bytes.advanced(by: nameStart), count: nameLen)
                let fileName = String(data: nameData, encoding: .utf8) ?? ""
                
                if localHeaderOffset >= 0,
                   localHeaderOffset + 30 <= totalCount,
                   readUInt32LE(bytes, offset: localHeaderOffset) == 0x04034b50 {
                    let localNameLen = Int(readUInt16LE(bytes, offset: localHeaderOffset + 26))
                    let localExtraLen = Int(readUInt16LE(bytes, offset: localHeaderOffset + 28))
                    let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
                    if dataStart + compSize <= totalCount {
                        entries.append(
                            ZipEntryHeader(
                                fileName: fileName,
                                compressionMethod: method,
                                compressedSize: compSize,
                                uncompressedSize: uncompSize,
                                dataOffset: dataStart
                            )
                        )
                    }
                }
                
                offset = nameStart + nameLen + extraLen + commentLen
            }
        }
        return entries
    }
    
    private static func readUInt16LE(_ bytes: UnsafePointer<UInt8>, offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }
    
    private static func readUInt32LE(_ bytes: UnsafePointer<UInt8>, offset: Int) -> UInt32 {
        UInt32(bytes[offset]) |
        (UInt32(bytes[offset + 1]) << 8) |
        (UInt32(bytes[offset + 2]) << 16) |
        (UInt32(bytes[offset + 3]) << 24)
    }
    
    public static func extractEntryData(entry: ZipEntryHeader, from archive: Data) -> Data? {
        guard entry.dataOffset + entry.compressedSize <= archive.count else { return nil }
        let slice = archive.subdata(in: entry.dataOffset ..< (entry.dataOffset + entry.compressedSize))
        
        if entry.compressionMethod == 0 {
            // Stored (uncompressed)
            return slice
        } else if entry.compressionMethod == 8 {
            // Raw deflate
            return decompressRawDeflate(data: slice, uncompressedSize: entry.uncompressedSize)
        }
        
        return nil
    }
    
    private static func decompressRawDeflate(data: Data, uncompressedSize: Int) -> Data? {
        guard uncompressedSize > 0 else { return Data() }
        var stream = z_stream()
        
        // -MAX_WBITS instructs zlib to inflate raw deflate streams without zlib headers
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return nil
        }
        defer { inflateEnd(&stream) }
        
        var output = Data(count: uncompressedSize)
        let status = output.withUnsafeMutableBytes { outBuf -> Int32 in
            data.withUnsafeBytes { inBuf -> Int32 in
                stream.next_in = UnsafeMutablePointer(mutating: inBuf.baseAddress?.assumingMemoryBound(to: Bytef.self))
                stream.avail_in = uInt(data.count)
                stream.next_out = outBuf.baseAddress?.assumingMemoryBound(to: Bytef.self)
                stream.avail_out = uInt(uncompressedSize)
                return inflate(&stream, Z_FINISH)
            }
        }
        
        guard status == Z_STREAM_END || status == Z_OK else {
            return nil
        }
        output.count = Int(stream.total_out)
        return output
    }
}

//
//  BookFileBookmarkService.swift
//  BookStride
//
//  Zero-storage book file access via security-scoped bookmarks and an optional
//  user-linked Shared Books Folder (e.g., iCloud Drive/Documents/MyBooks).
//  Reads PDFs and EPUBs directly in place without duplicating files inside app storage.
//

import Foundation
import Combine

public enum BookFileAccessError: LocalizedError, Equatable {
    case fileNotLinked
    case fileNotFoundInFolder(String)
    case bookmarkUnresolvable
    case unreadableFile(String)
    
    public var errorDescription: String? {
        switch self {
        case .fileNotLinked:
            return "No PDF or EPUB file is linked to this book on this device yet."
        case .fileNotFoundInFolder(let name):
            return "Could not find \"\(name)\" in the linked folder or iCloud Drive."
        case .bookmarkUnresolvable:
            return "File permission expired or was moved. Please re-link the book file once."
        case .unreadableFile(let name):
            return "Unable to download or open \"\(name)\" from Files / iCloud Drive."
        }
    }
}

public struct DiscoveredBookFile: Identifiable, Equatable, Sendable {
    public var id: String { fileURL.path }
    public let fileURL: URL
    public let fileName: String
    public let format: BookSourceFormat
    public let fileSizeBytes: Int64
    
    public init(fileURL: URL, fileName: String, format: BookSourceFormat, fileSizeBytes: Int64 = 0) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.format = format
        self.fileSizeBytes = fileSizeBytes
    }
}

/// Keeps security-scoped access open while the reader streams a PDF/EPUB, releasing on close/deinit.
public final class ScopedBookFileHandle: @unchecked Sendable {
    public let fileURL: URL
    public let format: BookSourceFormat
    private let scopedURLToRelease: URL?
    
    public init(fileURL: URL, format: BookSourceFormat, scopedURLToRelease: URL?) {
        self.fileURL = fileURL
        self.format = format
        self.scopedURLToRelease = scopedURLToRelease
    }
    
    deinit {
        scopedURLToRelease?.stopAccessingSecurityScopedResource()
    }
}

public final class BookFileBookmarkService: ObservableObject, @unchecked Sendable {
    public static let shared = BookFileBookmarkService()
    
    private static let fileBookmarksKey = "BookStride_BookFileBookmarks_v1"
    private static let folderBookmarkKey = "BookStride_BooksFolderBookmark_v1"
    private static let folderNameKey = "BookStride_BooksFolderName_v1"
    
    @Published public private(set) var isBooksFolderLinked: Bool = false
    @Published public private(set) var linkedBooksFolderName: String?
    
    private let userDefaults: UserDefaults
    private let testFolderURL: URL?
    
    public init(userDefaults: UserDefaults = .standard, testFolderURL: URL? = nil) {
        self.userDefaults = userDefaults
        self.testFolderURL = testFolderURL
        loadFolderState()
    }
    
    // MARK: - Per-Book File Bookmarks
    
    public func saveBookmarkData(_ data: Data, for bookId: UUID) {
        var map = loadBookmarkMap()
        map[bookId.uuidString] = data
        userDefaults.set(map, forKey: Self.fileBookmarksKey)
    }
    
    public func saveFileURL(_ url: URL, for bookId: UUID) throws {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let bookmark = try url.bookmarkData(
            options: Self.bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        saveBookmarkData(bookmark, for: bookId)
    }
    
    public func removeFileBookmark(for bookId: UUID) {
        var map = loadBookmarkMap()
        map.removeValue(forKey: bookId.uuidString)
        userDefaults.set(map, forKey: Self.fileBookmarksKey)
    }
    
    public func hasDirectBookmark(for bookId: UUID) -> Bool {
        loadBookmarkMap()[bookId.uuidString] != nil
    }
    
    public func canAttemptOpen(bookId: UUID, importedFileName: String?) -> Bool {
        if hasDirectBookmark(for: bookId) { return true }
        if (isBooksFolderLinked || testFolderURL != nil),
           let name = importedFileName,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }
    
    // MARK: - Shared Books Folder (e.g. iCloud Drive/Documents/MyBooks)
    
    public func linkBooksFolder(url: URL) throws {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let bookmarkData = try url.bookmarkData(
            options: Self.bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let display = Self.buildDisplayPath(for: url)
        userDefaults.set(bookmarkData, forKey: Self.folderBookmarkKey)
        userDefaults.set(display, forKey: Self.folderNameKey)
        
        DispatchQueue.main.async {
            self.isBooksFolderLinked = true
            self.linkedBooksFolderName = display
        }
    }
    
    public func unlinkBooksFolder() {
        userDefaults.removeObject(forKey: Self.folderBookmarkKey)
        userDefaults.removeObject(forKey: Self.folderNameKey)
        
        DispatchQueue.main.async {
            self.isBooksFolderLinked = false
            self.linkedBooksFolderName = nil
        }
    }
    
    /// Lists PDF & EPUB files inside the linked Shared Books Folder (top-level + 1 level deep) without copying them.
    public func listFilesInBooksFolderAsync() async -> [DiscoveredBookFile] {
        await Task.detached(priority: .userInitiated) {
            self.listFilesInBooksFolder()
        }.value
    }
    
    public func listFilesInBooksFolder() -> [DiscoveredBookFile] {
        guard let scope = openBooksFolderScope() else { return [] }
        defer { scope.release?() }
        return collectBookFiles(in: scope.url, maxDepth: 2)
    }
    
    // MARK: - Open Book File In-Place
    
    /// Resolves and opens security-scoped access for a book (trying direct bookmark first, then Shared Books Folder by filename).
    public func openBookFileAsync(
        bookId: UUID,
        importedFileName: String?,
        fallbackFormat: BookSourceFormat
    ) async throws -> ScopedBookFileHandle {
        try await Task.detached(priority: .userInitiated) {
            try self.openBookFileSync(
                bookId: bookId,
                importedFileName: importedFileName,
                fallbackFormat: fallbackFormat
            )
        }.value
    }
    
    public func openBookFileSync(
        bookId: UUID,
        importedFileName: String?,
        fallbackFormat: BookSourceFormat
    ) throws -> ScopedBookFileHandle {
        // 1. Try direct per-book security-scoped bookmark
        if let bookmarkData = loadBookmarkMap()[bookId.uuidString] {
            var isStale = false
            if let resolvedURL = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: Self.bookmarkResolutionOptions,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                let didStart = resolvedURL.startAccessingSecurityScopedResource()
                if isStale, let refreshed = try? resolvedURL.bookmarkData(
                    options: Self.bookmarkCreationOptions,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                ) {
                    saveBookmarkData(refreshed, for: bookId)
                }
                
                if materializeUbiquitousItemIfNeeded(resolvedURL),
                   FileManager.default.isReadableFile(atPath: resolvedURL.path) {
                    let format = Self.formatFromExtension(resolvedURL.pathExtension) ?? fallbackFormat
                    return ScopedBookFileHandle(
                        fileURL: resolvedURL,
                        format: format,
                        scopedURLToRelease: didStart ? resolvedURL : nil
                    )
                } else if didStart {
                    resolvedURL.stopAccessingSecurityScopedResource()
                }
            }
        }
        
        // 2. Fall back to matching filename inside the user-linked Shared Books Folder (e.g., iCloud Drive/Documents/MyBooks)
        let trimmedName = importedFileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedName.isEmpty, let folderScope = openBooksFolderScope() {
            if let matched = findBookFile(named: trimmedName, in: folderScope.url) {
                if materializeUbiquitousItemIfNeeded(matched),
                   FileManager.default.isReadableFile(atPath: matched.path) {
                    let format = Self.formatFromExtension(matched.pathExtension) ?? fallbackFormat
                    return ScopedBookFileHandle(
                        fileURL: matched,
                        format: format,
                        scopedURLToRelease: folderScope.scopedURL
                    )
                }
                folderScope.release?()
                throw BookFileAccessError.unreadableFile(trimmedName)
            } else {
                folderScope.release?()
                throw BookFileAccessError.fileNotFoundInFolder(trimmedName)
            }
        }
        
        if hasDirectBookmark(for: bookId) {
            throw BookFileAccessError.bookmarkUnresolvable
        }
        throw BookFileAccessError.fileNotLinked
    }

    /// Extracts metadata (including thumbnail & bookmark) from a file discovered inside the linked Shared Books Folder.
    public func extractMetadataForDiscoveredFileAsync(_ file: DiscoveredBookFile) async throws -> ExtractedBookMetadata {
        try await Task.detached(priority: .userInitiated) {
            guard let folderScope = self.openBooksFolderScope() else {
                throw BookFileAccessError.fileNotFoundInFolder(file.fileName)
            }
            defer { folderScope.release?() }

            guard self.materializeUbiquitousItemIfNeeded(file.fileURL) else {
                throw BookFileAccessError.unreadableFile(file.fileName)
            }
            return try BookImportService.extractMetadata(from: file.fileURL)
        }.value
    }
    
    /// Reads data safely through `NSFileCoordinator` (used for on-demand EPUB parsing).
    public static func coordinatedReadFileData(from url: URL) throws -> Data {
        var readData: Data?
        var readError: Error?
        var coordinatorError: NSError?
        
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { coordinatedURL in
            do {
                readData = try Data(contentsOf: coordinatedURL)
            } catch {
                readError = error
            }
        }
        
        if let readData {
            return readData
        }
        if coordinatorError != nil {
            return try Data(contentsOf: url)
        }
        if let readError {
            throw readError
        }
        throw BookFileAccessError.unreadableFile(url.lastPathComponent)
    }
    
    // MARK: - Private Helpers
    
    private func loadFolderState() {
        let hasFolder = userDefaults.data(forKey: Self.folderBookmarkKey) != nil
        self.isBooksFolderLinked = hasFolder || (testFolderURL != nil)
        self.linkedBooksFolderName = userDefaults.string(forKey: Self.folderNameKey) ?? testFolderURL?.lastPathComponent
    }
    
    private func loadBookmarkMap() -> [String: Data] {
        (userDefaults.dictionary(forKey: Self.fileBookmarksKey) as? [String: Data]) ?? [:]
    }
    
    private func openBooksFolderScope() -> (url: URL, scopedURL: URL?, release: (() -> Void)?)? {
        if let testFolderURL {
            return (testFolderURL, nil, nil)
        }
        guard let data = userDefaults.data(forKey: Self.folderBookmarkKey) else {
            return nil
        }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: Self.bookmarkResolutionOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        let started = url.startAccessingSecurityScopedResource()
        if isStale, let refreshed = try? url.bookmarkData(
            options: Self.bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            userDefaults.set(refreshed, forKey: Self.folderBookmarkKey)
        }
        return (
            url,
            started ? url : nil,
            started ? { url.stopAccessingSecurityScopedResource() } : nil
        )
    }
    
    private func findBookFile(named targetName: String, in folderURL: URL) -> URL? {
        let candidates = collectBookFiles(in: folderURL, maxDepth: 2)
        if let exact = candidates.first(where: { $0.fileName == targetName }) {
            return exact.fileURL
        }
        if let caseInsensitive = candidates.first(where: { $0.fileName.caseInsensitiveCompare(targetName) == .orderedSame }) {
            return caseInsensitive.fileURL
        }
        return nil
    }
    
    private func collectBookFiles(in folderURL: URL, maxDepth: Int) -> [DiscoveredBookFile] {
        guard maxDepth > 0 else { return [] }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: []
        ) else {
            return []
        }
        
        var results: [DiscoveredBookFile] = []
        for entry in entries {
            let name = entry.lastPathComponent
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if !name.hasPrefix(".") && maxDepth > 1 {
                    results.append(contentsOf: collectBookFiles(in: entry, maxDepth: maxDepth - 1))
                }
                continue
            }
            
            let resolvedURL: URL
            let realName: String
            if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                realName = String(name.dropFirst(1).dropLast(".icloud".count))
                resolvedURL = folderURL.appendingPathComponent(realName)
            } else {
                realName = name
                resolvedURL = entry
            }
            
            guard let format = Self.formatFromExtension(resolvedURL.pathExtension) else { continue }
            let size = Int64((try? entry.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            results.append(
                DiscoveredBookFile(
                    fileURL: resolvedURL,
                    fileName: realName,
                    format: format,
                    fileSizeBytes: size
                )
            )
        }
        return results.sorted { $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending }
    }
    
    private func materializeUbiquitousItemIfNeeded(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.isUbiquitousItem(at: url) else {
            return fm.fileExists(atPath: url.path)
        }
        let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        if status == .current || status == .downloaded {
            coordinateReadiness(for: url)
            return true
        }
        try? fm.startDownloadingUbiquitousItem(at: url)
        let deadline = Date().addingTimeInterval(15.0)
        while Date() < deadline {
            let updated = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            if updated == .current || updated == .downloaded {
                coordinateReadiness(for: url)
                return true
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return fm.fileExists(atPath: url.path)
    }

    private func coordinateReadiness(for url: URL) {
        var coordinatorError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { _ in }
    }
    
    private static func formatFromExtension(_ ext: String) -> BookSourceFormat? {
        switch ext.lowercased() {
        case "pdf": return .pdf
        case "epub": return .epub
        default: return nil
        }
    }
    
    private static var bookmarkCreationOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        return .withSecurityScope
        #else
        return []
        #endif
    }
    
    private static var bookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        #if os(macOS)
        return .withSecurityScope
        #else
        return []
        #endif
    }
    
    private static func buildDisplayPath(for url: URL) -> String {
        let parent = url.deletingLastPathComponent().lastPathComponent
        let folder = url.lastPathComponent
        if parent.isEmpty || parent == "/" || parent.contains("Mobile Documents") || parent.contains("CloudDocs") {
            return folder
        }
        return "\(parent)/\(folder)"
    }
}

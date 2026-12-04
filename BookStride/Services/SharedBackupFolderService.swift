//
//  SharedBackupFolderService.swift
//  BookStride
//
//  Manages persistent user-linked backup folders (e.g., iCloud Drive/Documents/BookStride_Backup)
//  via security-scoped bookmarks and coordinated iCloud Drive reads/writes, requiring zero iCloud entitlements.
//

import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif

public struct RemoteBackupNotice: Equatable, Identifiable, Sendable {
    public var id: String { "\(sourceKey)_\(Int(exportedAt.timeIntervalSince1970))" }
    public let fileURL: URL
    public let fileName: String
    public let sourceKey: String
    public let sourceDeviceName: String
    public let exportedAt: Date
    public let bookCount: Int
    public let sessionCount: Int
    
    public init(
        fileURL: URL,
        fileName: String,
        sourceKey: String,
        sourceDeviceName: String,
        exportedAt: Date,
        bookCount: Int,
        sessionCount: Int
    ) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.sourceKey = sourceKey
        self.sourceDeviceName = sourceDeviceName
        self.exportedAt = exportedAt
        self.bookCount = bookCount
        self.sessionCount = sessionCount
    }
}

public final class SharedBackupFolderService: ObservableObject, @unchecked Sendable {
    public static let shared = SharedBackupFolderService()
    
    private static let bookmarkKey = "BookStride_SharedBackupBookmark_v1"
    private static let folderNameKey = "BookStride_SharedBackupFolderName_v1"
    private static let deviceIdKey = "BookStride_SharedBackupDeviceId_v1"
    private static let lastExportedKey = "BookStride_SharedBackupLastExported_v1"
    private static let lastSyncedKey = "BookStride_SharedBackupLastSynced_v1"
    private static let watermarksKey = "BookStride_SharedBackupWatermarks_v1"
    
    @Published public private(set) var isFolderLinked: Bool = false
    @Published public private(set) var linkedFolderDisplayName: String?
    @Published public private(set) var lastExportedAt: Date?
    @Published public private(set) var lastSyncedAt: Date?
    @Published public private(set) var pendingRemoteBackup: RemoteBackupNotice?
    @Published public private(set) var isCheckingRemote: Bool = false
    @Published public private(set) var lastErrorMessage: String?
    
    public let deviceId: String
    public let deviceName: String
    public let deviceFileSuffix: String
    
    private let userDefaults: UserDefaults
    private let testDirectoryURL: URL?
    
    public init(userDefaults: UserDefaults = .standard, testDirectoryURL: URL? = nil, deviceIdOverride: String? = nil, deviceNameOverride: String? = nil) {
        self.userDefaults = userDefaults
        self.testDirectoryURL = testDirectoryURL
        
        if let overrideId = deviceIdOverride {
            self.deviceId = overrideId
        } else if let existingId = userDefaults.string(forKey: Self.deviceIdKey), !existingId.isEmpty {
            self.deviceId = existingId
        } else {
            let newId = UUID().uuidString
            userDefaults.set(newId, forKey: Self.deviceIdKey)
            self.deviceId = newId
        }
        
        let resolvedName = deviceNameOverride ?? Self.currentDeviceName()
        self.deviceName = resolvedName
        self.deviceFileSuffix = Self.makeDeviceFileSuffix(name: resolvedName, id: self.deviceId)
        
        loadPersistedState()
    }
    
    // MARK: - Folder Linking & Security-Scoped Access
    
    public func linkFolder(url: URL) throws {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = .withSecurityScope
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        
        let bookmarkData = try url.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        
        let displayName = Self.buildDisplayPath(for: url)
        userDefaults.set(bookmarkData, forKey: Self.bookmarkKey)
        userDefaults.set(displayName, forKey: Self.folderNameKey)
        
        DispatchQueue.main.async {
            self.isFolderLinked = true
            self.linkedFolderDisplayName = displayName
            self.lastErrorMessage = nil
        }
    }
    
    public func unlinkFolder() {
        userDefaults.removeObject(forKey: Self.bookmarkKey)
        userDefaults.removeObject(forKey: Self.folderNameKey)
        userDefaults.removeObject(forKey: Self.lastExportedKey)
        userDefaults.removeObject(forKey: Self.lastSyncedKey)
        userDefaults.removeObject(forKey: Self.watermarksKey)
        
        DispatchQueue.main.async {
            self.isFolderLinked = false
            self.linkedFolderDisplayName = nil
            self.lastExportedAt = nil
            self.lastSyncedAt = nil
            self.pendingRemoteBackup = nil
            self.lastErrorMessage = nil
        }
    }
    
    /// Executes an operation with active security-scoped access to the linked folder.
    @discardableResult
    public func withLinkedFolderURL<T>(_ work: (URL) throws -> T) rethrows -> T? {
        if let testDir = testDirectoryURL {
            return try work(testDir)
        }
        
        guard let data = userDefaults.data(forKey: Self.bookmarkKey) else {
            return nil
        }
        
        var isStale = false
        #if os(macOS)
        let resolveOptions: URL.BookmarkResolutionOptions = .withSecurityScope
        #else
        let resolveOptions: URL.BookmarkResolutionOptions = []
        #endif
        
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: resolveOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        
        let started = url.startAccessingSecurityScopedResource()
        defer {
            if started {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        if isStale {
            #if os(macOS)
            let creationOptions: URL.BookmarkCreationOptions = .withSecurityScope
            #else
            let creationOptions: URL.BookmarkCreationOptions = []
            #endif
            if let refreshed = try? url.bookmarkData(
                options: creationOptions,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                userDefaults.set(refreshed, forKey: Self.bookmarkKey)
            }
        }
        
        return try work(url)
    }
    
    // MARK: - Snapshot Write & Remote Sync Discovery
    
    /// Writes a tagged device snapshot directly into the linked shared folder.
    @discardableResult
    public func writeBackupToLinkedFolder(_ package: BookStrideBackupPackage) -> URL? {
        guard isFolderLinked || testDirectoryURL != nil else { return nil }
        
        var tagged = package
        tagged.sourceDeviceId = tagged.sourceDeviceId ?? deviceId
        tagged.sourceDeviceName = tagged.sourceDeviceName ?? deviceName
        
        let writtenURL = withLinkedFolderURL { folderURL in
            DataExportService.performAutomaticLocalBackup(
                package: tagged,
                targetDirectory: folderURL,
                filePrefix: deviceFileSuffix
            )
        } ?? nil
        
        if writtenURL != nil {
            let now = Date()
            userDefaults.set(now.timeIntervalSince1970, forKey: Self.lastExportedKey)
            DispatchQueue.main.async {
                self.lastExportedAt = now
                self.lastErrorMessage = nil
            }
        }
        return writtenURL
    }
    
    /// Scans the linked folder on a background thread for any newer snapshot written by another device.
    public func checkForNewerRemoteBackupAsync() {
        guard isFolderLinked || testDirectoryURL != nil else { return }
        DispatchQueue.main.async {
            self.isCheckingRemote = true
        }
        
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let detected = self.findNewestUnmergedRemoteBackup()
            DispatchQueue.main.async {
                self.isCheckingRemote = false
                self.pendingRemoteBackup = detected
            }
        }
    }
    
    /// Synchronous discovery helper used by background workers and unit tests.
    public func findNewestUnmergedRemoteBackup() -> RemoteBackupNotice? {
        guard isFolderLinked || testDirectoryURL != nil else { return nil }
        
        return withLinkedFolderURL { folderURL in
            let fileURLs = candidateBackupURLs(in: folderURL)
            let watermarks = loadWatermarks()
            let ownLatestFileName = "BookStride_Latest_\(deviceFileSuffix).json"
            
            var bestNotice: RemoteBackupNotice? = nil
            
            for fileURL in fileURLs {
                let name = fileURL.lastPathComponent
                if name == ownLatestFileName {
                    continue
                }
                
                guard let data = coordinatedReadData(from: fileURL),
                      let package = try? DataExportService.parseAndValidateJSON(data) else {
                    continue
                }
                
                // Skip backups created by this exact device installation unless it's a legacy/manual export without deviceId
                if let sourceId = package.sourceDeviceId, sourceId == deviceId {
                    continue
                }
                if name.hasPrefix("BookStride_Backup_") && package.sourceDeviceId == deviceId {
                    continue
                }
                
                let sourceKey = package.sourceDeviceId ?? name
                let lastSyncedTimestamp = watermarks[sourceKey] ?? 0
                
                // Require at least > 1s newer than already synced timestamp for this device/file
                guard package.exportedAt.timeIntervalSince1970 > lastSyncedTimestamp + 1.0 else {
                    continue
                }
                
                let candidate = RemoteBackupNotice(
                    fileURL: fileURL,
                    fileName: name,
                    sourceKey: sourceKey,
                    sourceDeviceName: package.sourceDeviceName ?? "Other Device",
                    exportedAt: package.exportedAt,
                    bookCount: package.books.count,
                    sessionCount: package.sessions.count
                )
                
                if bestNotice == nil || candidate.exportedAt > bestNotice!.exportedAt {
                    bestNotice = candidate
                }
            }
            
            return bestNotice
        } ?? nil
    }
    
    /// Loads and validates a remote backup package via coordinated file access.
    public func loadRemoteBackupPackage(from notice: RemoteBackupNotice) throws -> BookStrideBackupPackage {
        var loadedPackage: BookStrideBackupPackage?
        var loadError: Error?
        
        _ = withLinkedFolderURL { _ in
            guard let data = coordinatedReadData(from: notice.fileURL) else {
                loadError = DataTransferError.importFailed("Could not download or read \(notice.fileName) from iCloud Drive.")
                return
            }
            do {
                loadedPackage = try DataExportService.parseAndValidateJSON(data)
            } catch {
                loadError = error
            }
        }
        
        if let err = loadError {
            throw err
        }
        guard let package = loadedPackage else {
            throw DataTransferError.importFailed("Shared backup folder is unavailable.")
        }
        return package
    }
    
    /// Non-blocking async wrapper for loading a remote backup package off the main thread.
    public func loadRemoteBackupPackageAsync(from notice: RemoteBackupNotice) async throws -> BookStrideBackupPackage {
        try await Task.detached(priority: .userInitiated) {
            try self.loadRemoteBackupPackage(from: notice)
        }.value
    }
    
    /// Loads the newest valid backup snapshot from the linked shared folder (including any device-named or manual JSON backup).
    public func loadNewestBackupInLinkedFolder() throws -> (package: BookStrideBackupPackage, fileName: String)? {
        guard isFolderLinked || testDirectoryURL != nil else { return nil }
        var best: (package: BookStrideBackupPackage, fileName: String)? = nil
        
        _ = withLinkedFolderURL { folderURL in
            let fileURLs = candidateBackupURLs(in: folderURL)
            for fileURL in fileURLs {
                guard let data = coordinatedReadData(from: fileURL),
                      let package = try? DataExportService.parseAndValidateJSON(data) else {
                    continue
                }
                if best == nil || package.exportedAt > best!.package.exportedAt {
                    best = (package, fileURL.lastPathComponent)
                }
            }
        }
        return best
    }
    
    /// Non-blocking async wrapper for loading the newest snapshot in the linked folder off the main thread.
    public func loadNewestBackupInLinkedFolderAsync() async throws -> (package: BookStrideBackupPackage, fileName: String)? {
        try await Task.detached(priority: .userInitiated) {
            try self.loadNewestBackupInLinkedFolder()
        }.value
    }
    
    /// Records that the user synced (or dismissed) a remote snapshot so the banner stays clear until an even newer one arrives.
    public func markRemoteBackupHandled(_ notice: RemoteBackupNotice) {
        var watermarks = loadWatermarks()
        let current = watermarks[notice.sourceKey] ?? 0
        watermarks[notice.sourceKey] = max(current, notice.exportedAt.timeIntervalSince1970)
        userDefaults.set(watermarks, forKey: Self.watermarksKey)
        
        let now = Date()
        userDefaults.set(now.timeIntervalSince1970, forKey: Self.lastSyncedKey)
        
        DispatchQueue.main.async {
            self.lastSyncedAt = now
            if self.pendingRemoteBackup?.id == notice.id {
                self.pendingRemoteBackup = nil
            }
        }
    }
    
    // MARK: - Private Helpers
    
    private func loadPersistedState() {
        let hasBookmark = userDefaults.data(forKey: Self.bookmarkKey) != nil
        self.isFolderLinked = hasBookmark || (testDirectoryURL != nil)
        self.linkedFolderDisplayName = userDefaults.string(forKey: Self.folderNameKey) ?? (testDirectoryURL?.lastPathComponent)
        
        let exportedTs = userDefaults.double(forKey: Self.lastExportedKey)
        if exportedTs > 0 {
            self.lastExportedAt = Date(timeIntervalSince1970: exportedTs)
        }
        let syncedTs = userDefaults.double(forKey: Self.lastSyncedKey)
        if syncedTs > 0 {
            self.lastSyncedAt = Date(timeIntervalSince1970: syncedTs)
        }
    }
    
    private func loadWatermarks() -> [String: Double] {
        (userDefaults.dictionary(forKey: Self.watermarksKey) as? [String: Double]) ?? [:]
    }
    
    private func candidateBackupURLs(in folderURL: URL) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .ubiquitousItemDownloadingStatusKey],
            options: []
        ) else {
            return []
        }
        
        var seenNames = Set<String>()
        var resolved: [(url: URL, isLatest: Bool, modDate: Date)] = []
        
        for entry in entries {
            let name = entry.lastPathComponent
            let targetURL: URL
            let realName: String
            
            // Handle iCloud placeholder stubs (`.FileName.json.icloud`) by resolving the un-stubbed `.json` URL
            if name.hasPrefix(".") && name.hasSuffix(".json.icloud") {
                realName = String(name.dropFirst(1).dropLast(".icloud".count))
                targetURL = folderURL.appendingPathComponent(realName)
            } else if entry.pathExtension == "json" {
                realName = name
                targetURL = entry
            } else {
                continue
            }
            
            let isLatest = realName.hasPrefix("BookStride_Latest_")
            let isBackup = isLatest || realName.hasPrefix("BookStride_Backup_")
            guard isBackup, !seenNames.contains(realName) else { continue }
            seenNames.insert(realName)
            
            let modDate = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            resolved.append((targetURL, isLatest, modDate))
        }
        
        return resolved.sorted { lhs, rhs in
            if lhs.isLatest != rhs.isLatest { return lhs.isLatest }
            return lhs.modDate > rhs.modDate
        }.map(\.url)
    }
    
    private func coordinatedReadData(from url: URL) -> Data? {
        let fm = FileManager.default
        if fm.isUbiquitousItem(at: url) {
            let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus)
            if status != .current {
                try? fm.startDownloadingUbiquitousItem(at: url)
                // Wait briefly off the main thread for iCloud Drive FileProvider to materialize the JSON
                let deadline = Date().addingTimeInterval(6.0)
                while Date() < deadline {
                    let updated = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus)
                    if updated == .current || updated == .downloaded {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
        }
        
        var readData: Data?
        var coordinatorError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { coordinatedURL in
            readData = try? Data(contentsOf: coordinatedURL)
        }
        if coordinatorError != nil && readData == nil {
            readData = try? Data(contentsOf: url)
        }
        return readData
    }
    
    private static func currentDeviceName() -> String {
        #if canImport(UIKit)
        if Thread.isMainThread {
            return MainActor.assumeIsolated { UIDevice.current.name }
        }
        return ProcessInfo.processInfo.hostName
        #else
        return Host.current().localizedName ?? "Mac"
        #endif
    }
    
    internal static func makeDeviceFileSuffix(name: String, id: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let cleaned = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let collapsed = String(cleaned)
            .components(separatedBy: "_")
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: "_")
        let prefix = collapsed.isEmpty ? "Device" : String(collapsed.prefix(16))
        let shortId = String(id.replacingOccurrences(of: "-", with: "").prefix(4)).uppercased()
        return "\(prefix)_\(shortId)"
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

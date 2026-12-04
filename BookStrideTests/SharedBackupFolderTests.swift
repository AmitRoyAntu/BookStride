//
//  SharedBackupFolderTests.swift
//  BookStrideTests
//
//  Unit tests for SharedBackupFolderService per-device snapshots, remote backup
//  discovery, sync watermarks, and timestamp-aware merge helpers.
//

import Foundation

public enum SharedBackupFolderTests {
    public static func runAllTests() {
        print("▶ Running SharedBackupFolderTests...")
        testPerDeviceSnapshotIsolationAndBackwardsCompatibility()
        testRemoteBackupDiscoveryLoadAndWatermarkReset()
        testTimestampConflictRule()
        print("✅ SharedBackupFolderTests passed successfully.\n")
    }
    
    private static func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BookStrideSharedBackupTest_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    private static func testPerDeviceSnapshotIsolationAndBackwardsCompatibility() {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let defaultsA = UserDefaults(suiteName: "test_shared_a_\(UUID().uuidString)")!
        let defaultsB = UserDefaults(suiteName: "test_shared_b_\(UUID().uuidString)")!
        
        let serviceA = SharedBackupFolderService(
            userDefaults: defaultsA,
            testDirectoryURL: tempDir,
            deviceIdOverride: "DEVICE-IPAD-1111",
            deviceNameOverride: "Amit iPad"
        )
        let serviceB = SharedBackupFolderService(
            userDefaults: defaultsB,
            testDirectoryURL: tempDir,
            deviceIdOverride: "DEVICE-MAC-2222",
            deviceNameOverride: "Amit Mac"
        )
        
        let bookA = BookDTO(title: "Gitanjali", author: "Rabindranath Tagore", totalPages: 180, currentPage: 64)
        let bookB = BookDTO(title: "Clean Code", author: "Robert Martin", totalPages: 464, currentPage: 120)
        
        let pkgA = BookStrideBackupPackage(exportedAt: Date(timeIntervalSince1970: 1_700_000_000), books: [bookA], sessions: [])
        let pkgB = BookStrideBackupPackage(exportedAt: Date(timeIntervalSince1970: 1_700_000_100), books: [bookB], sessions: [])
        
        let urlA = serviceA.writeBackupToLinkedFolder(pkgA)
        let urlB = serviceB.writeBackupToLinkedFolder(pkgB)
        
        assert(urlA != nil && urlB != nil, "Both devices should write snapshots successfully")
        assert(urlA?.lastPathComponent != urlB?.lastPathComponent, "Device snapshot filenames must remain distinct so neither overwrites the other")
        assert(FileManager.default.fileExists(atPath: urlA!.path), "Device A snapshot must still exist after Device B writes")
        assert(FileManager.default.fileExists(atPath: urlB!.path), "Device B snapshot must exist")
        
        // Verify legacy JSON without sourceDeviceId / sourceDeviceName still decodes cleanly
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "appVersion": "1.0.0",
          "exportedAt": "2026-12-01T10:00:00Z",
          "books": [],
          "sessions": [],
          "journalEntries": []
        }
        """.data(using: .utf8)!
        do {
            let decodedLegacy = try DataExportService.parseAndValidateJSON(legacyJSON)
            assert(decodedLegacy.sourceDeviceId == nil, "Legacy backup sourceDeviceId should default to nil")
            assert(decodedLegacy.sourceDeviceName == nil, "Legacy backup sourceDeviceName should default to nil")
        } catch {
            fatalError("Legacy backup JSON failed to decode: \(error)")
        }
    }
    
    private static func testRemoteBackupDiscoveryLoadAndWatermarkReset() {
        let tempDir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let defaultsIPad = UserDefaults(suiteName: "test_ipad_\(UUID().uuidString)")!
        let defaultsMac = UserDefaults(suiteName: "test_mac_\(UUID().uuidString)")!
        
        let iPad = SharedBackupFolderService(
            userDefaults: defaultsIPad,
            testDirectoryURL: tempDir,
            deviceIdOverride: "IPAD-UUID-0001",
            deviceNameOverride: "iPad Pro"
        )
        let mac = SharedBackupFolderService(
            userDefaults: defaultsMac,
            testDirectoryURL: tempDir,
            deviceIdOverride: "MAC-UUID-0002",
            deviceNameOverride: "MacBook"
        )
        
        // Initially nothing pending
        assert(mac.findNewestUnmergedRemoteBackup() == nil, "No remote backups should be detected initially")
        
        // iPad writes backup #1
        let fakeCover = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x12, 0x34])
        let book1 = BookDTO(title: "Aranyak", author: "Bibhutibhushan", coverImageData: fakeCover, totalPages: 240, currentPage: 90)
        let session1 = ReadingSessionDTO(bookId: book1.id, accumulatedActiveSeconds: 1500, startPage: 70, endPage: 90)
        let t1 = Date(timeIntervalSince1970: 1_750_000_000)
        
        let pkg1 = BookStrideBackupPackage(exportedAt: t1, books: [book1], sessions: [session1])
        iPad.writeBackupToLinkedFolder(pkg1)
        
        // iPad must NOT treat its own backup as a remote update
        assert(iPad.findNewestUnmergedRemoteBackup() == nil, "Device must ignore its own backup snapshot")
        
        // Mac should discover iPad's snapshot cleanly
        guard let notice1 = mac.findNewestUnmergedRemoteBackup() else {
            fatalError("Mac should discover newer backup from iPad Pro")
        }
        assert(notice1.sourceDeviceName == "iPad Pro", "Source device name should match iPad Pro")
        assert(notice1.bookCount == 1 && notice1.sessionCount == 1, "Notice counts should match")
        
        // Load remote package and mark synced
        do {
            let loaded = try mac.loadRemoteBackupPackage(from: notice1)
            assert(loaded.books.first?.title == "Aranyak", "Loaded book should match")
            assert(loaded.books.first?.coverImageData == fakeCover, "Cover artwork must load intact across devices")
        } catch {
            fatalError("Loading remote backup package failed: \(error)")
        }
        
        mac.markRemoteBackupHandled(notice1)
        assert(mac.findNewestUnmergedRemoteBackup() == nil, "Synced snapshot must not re-trigger banner")
        
        // iPad writes an even newer snapshot later (+60 seconds)
        let t2 = t1.addingTimeInterval(60)
        let pkg2 = BookStrideBackupPackage(exportedAt: t2, books: [book1], sessions: [session1])
        iPad.writeBackupToLinkedFolder(pkg2)
        
        guard let notice2 = mac.findNewestUnmergedRemoteBackup() else {
            fatalError("Mac should detect subsequent newer iPad snapshot")
        }
        assert(notice2.exportedAt == t2, "Subsequent notice should reflect newer export timestamp")
        
        // Verify fallback restore helpers find device-suffixed snapshots even without BookStride_Latest_Backup.json
        if let latestLocalFallback = DataExportService.latestAvailableLocalBackupURL(in: tempDir) {
            assert(latestLocalFallback.lastPathComponent.hasPrefix("BookStride_Latest_"),
                   "latestAvailableLocalBackupURL should resolve device-suffixed latest snapshot cleanly")
        } else {
            fatalError("latestAvailableLocalBackupURL should find device-suffixed backup")
        }
        
        if let linkedNewest = try? mac.loadNewestBackupInLinkedFolder() {
            assert(linkedNewest.package.exportedAt == t2, "loadNewestBackupInLinkedFolder should return newest backup")
        } else {
            fatalError("loadNewestBackupInLinkedFolder should return iPad backup")
        }
    }
    
    private static func testTimestampConflictRule() {
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_700_000_120)
        
        assert(DataExportService.shouldApplyIncomingUpdate(incomingUpdatedAt: newer, localUpdatedAt: older),
               "Newer incoming record should win")
        assert(!DataExportService.shouldApplyIncomingUpdate(incomingUpdatedAt: older, localUpdatedAt: newer),
               "Older incoming record must not overwrite newer local changes")
        assert(!DataExportService.shouldApplyIncomingUpdate(incomingUpdatedAt: older, localUpdatedAt: older),
               "Equal timestamps should skip redundant rewrite")
    }
}

//
//  WidgetSharedModels.swift
//  BookStride
//
//  Shared models, snapshots, and configuration between the BookStride main app
//  and its WidgetKit extension.
//

import Foundation
#if os(macOS)
import Security
#endif

public enum WidgetSessionState: String, Codable {
    case idle = "Idle"
    case active = "Active"
    case paused = "Paused"
    case finished = "Finished"
    
    public var label: String {
        switch self {
        case .idle: return "Ready"
        case .active: return "Reading"
        case .paused: return "Paused"
        case .finished: return "Finished"
        }
    }
}

public struct TodayProgressSnapshot: Codable, Equatable {
    public var date: Date
    public var todaySeconds: Int
    public var dailyGoalSeconds: Int
    public var sessionCountToday: Int
    public var currentStreakDays: Int
    public var lastUpdated: Date
    
    public init(
        date: Date = Date(),
        todaySeconds: Int = 0,
        dailyGoalSeconds: Int = 1800,
        sessionCountToday: Int = 0,
        currentStreakDays: Int = 0,
        lastUpdated: Date = Date()
    ) {
        self.date = date
        self.todaySeconds = todaySeconds
        self.dailyGoalSeconds = dailyGoalSeconds
        self.sessionCountToday = sessionCountToday
        self.currentStreakDays = currentStreakDays
        self.lastUpdated = lastUpdated
    }
    
    public var progressFraction: Double {
        guard dailyGoalSeconds > 0 else { return 0.0 }
        return max(0.0, min(1.0, Double(todaySeconds) / Double(dailyGoalSeconds)))
    }
}

public struct WidgetReadingSnapshot: Codable, Equatable {
    public var state: WidgetSessionState
    public var sessionId: UUID?
    public var bookId: UUID?
    public var bookTitle: String
    public var bookAuthor: String
    public var startedAt: Date?
    public var lastResumedAt: Date?
    public var lastPausedAt: Date?
    public var accumulatedActiveSeconds: Int
    public var todaySeconds: Int
    public var dailyGoalSeconds: Int
    public var isPaused: Bool
    public var lastUpdated: Date
    
    public init(
        state: WidgetSessionState = .idle,
        sessionId: UUID? = nil,
        bookId: UUID? = nil,
        bookTitle: String = "Ready to Read",
        bookAuthor: String = "",
        startedAt: Date? = nil,
        lastResumedAt: Date? = nil,
        lastPausedAt: Date? = nil,
        accumulatedActiveSeconds: Int = 0,
        todaySeconds: Int = 0,
        dailyGoalSeconds: Int = 1800,
        isPaused: Bool = false,
        lastUpdated: Date = Date()
    ) {
        self.state = state
        self.sessionId = sessionId
        self.bookId = bookId
        self.bookTitle = bookTitle
        self.bookAuthor = bookAuthor
        self.startedAt = startedAt
        self.lastResumedAt = lastResumedAt
        self.lastPausedAt = lastPausedAt
        self.accumulatedActiveSeconds = accumulatedActiveSeconds
        self.todaySeconds = todaySeconds
        self.dailyGoalSeconds = dailyGoalSeconds
        self.isPaused = isPaused
        self.lastUpdated = lastUpdated
    }
    
    /// The virtual start date used by WidgetKit Text(date, style: .timer).
    /// When actively running, virtualStart = (lastResumedAt ?? startedAt) - accumulatedActiveSeconds.
    /// This allows WidgetKit to display a live second-by-second countdown/up without background process wakes.
    public var virtualTimerStartDate: Date? {
        guard state == .active, !isPaused else { return nil }
        let anchor = lastResumedAt ?? startedAt ?? Date()
        return anchor.addingTimeInterval(-Double(accumulatedActiveSeconds))
    }
    
    /// Static elapsed duration for paused, idle, or completed states.
    public var frozenElapsedSeconds: Int {
        accumulatedActiveSeconds
    }
    
    public var todayProgressFraction: Double {
        guard dailyGoalSeconds > 0 else { return 0.0 }
        return max(0.0, min(1.0, Double(todaySeconds) / Double(dailyGoalSeconds)))
    }
}

public enum AppGroupConfig {
    public static let appGroupId = "group.com.amitroy.BookStride"
    public static let timerWidgetKind = "BookStrideReadingTimerWidget"
    public static let activeStateKey = "BookStride_ActiveSessionState_v1"
    public static let todayProgressKey = "BookStride_TodayProgress_v1"
    public static let widgetSnapshotKey = "BookStride_WidgetSnapshot_v1"
    public static let pendingCompletionsKey = "BookStride_PendingSessionCompletions_v1"
    public static let pendingPageUpdatesKey = "BookStride_PendingPageUpdates_v1"
    public static let pendingLaunchActionKey = "BookStride_PendingLaunchAction_v1"
    public static let widgetURLString = "bookstride://timer"
    public static let widgetStartURLString = "bookstride://start"
    
    /// Cached once at startup so unentitled builds (e.g., Personal Team device signing)
    /// avoid calling container APIs that log `client is not entitled`.
    public static let isAppGroupAvailable: Bool = hasAppGroupEntitlement(appGroupId)
    
    /// Accesses the shared app group UserDefaults container when entitled, otherwise falls back to standard user defaults.
    public static var sharedDefaults: UserDefaults {
        guard isAppGroupAvailable else { return .standard }
        return UserDefaults(suiteName: appGroupId) ?? .standard
    }
    
    /// Checks whether the current process is actually signed/provisioned with the App Group entitlement.
    private static func hasAppGroupEntitlement(_ groupId: String) -> Bool {
        #if os(macOS)
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess,
              let secCode = code else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(secCode, SecCSFlags(), &staticCode) == errSecSuccess,
              let secStaticCode = staticCode else {
            return false
        }
        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(secStaticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
            return false
        }
        return groups.contains(groupId)
        #else
        // 1. On physical devices, the embedded provisioning profile must grant the App Group.
        if let provisionURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            guard let provisionData = try? Data(contentsOf: provisionURL),
                  plistDataContainsAppGroup(provisionData, groupId: groupId, entitlementsNestedKey: "Entitlements") else {
                return false
            }
        }
        
        // 2. Verify the compiled binary's embedded code-signature entitlements include the App Group.
        guard let executableURL = Bundle.main.executableURL,
              let handle = try? FileHandle(forReadingFrom: executableURL) else {
            return false
        }
        defer { try? handle.close() }
        
        let tailWindow: UInt64 = 131_072
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readOffset = fileSize > tailWindow ? fileSize - tailWindow : 0
        try? handle.seek(toOffset: readOffset)
        guard let tailData = try? handle.readToEnd(), !tailData.isEmpty else {
            return false
        }
        return plistDataContainsAppGroup(tailData, groupId: groupId)
        #endif
    }
    
    /// Scans a binary or CMS blob for embedded XML `<plist>` blocks containing the requested App Group entitlement.
    internal static func plistDataContainsAppGroup(
        _ data: Data,
        groupId: String,
        entitlementsNestedKey: String? = nil
    ) -> Bool {
        let startMarker = Data("<plist".utf8)
        let endMarker = Data("</plist>".utf8)
        var searchStart = data.startIndex
        
        while searchStart < data.endIndex,
              let startRange = data.range(of: startMarker, in: searchStart..<data.endIndex),
              let endRange = data.range(of: endMarker, in: startRange.lowerBound..<data.endIndex) {
            let plistSlice = Data(data[startRange.lowerBound..<endRange.upperBound])
            if let plist = try? PropertyListSerialization.propertyList(from: plistSlice, options: [], format: nil) as? [String: Any] {
                let targetDict: [String: Any]?
                if let nestedKey = entitlementsNestedKey {
                    targetDict = plist[nestedKey] as? [String: Any]
                } else {
                    targetDict = plist
                }
                if let groups = targetDict?["com.apple.security.application-groups"] as? [String],
                   groups.contains(groupId) {
                    return true
                }
            }
            searchStart = endRange.upperBound
        }
        return false
    }
}

// MARK: - External Extension / Intent Reconciliation Queues

public struct PendingSessionCompletion: Codable, Equatable, Identifiable {
    public let id: UUID
    public let bookId: UUID?
    public let bookTitle: String
    public let startedAt: Date
    public let endedAt: Date
    public let accumulatedActiveSeconds: Int
    public let pausedDurationSeconds: Int
    public let startPage: Int?
    public let endPage: Int?
    public let notes: String?
    public let createdAt: Date
    
    public init(
        id: UUID,
        bookId: UUID?,
        bookTitle: String,
        startedAt: Date,
        endedAt: Date,
        accumulatedActiveSeconds: Int,
        pausedDurationSeconds: Int,
        startPage: Int? = nil,
        endPage: Int? = nil,
        notes: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.bookTitle = bookTitle
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.accumulatedActiveSeconds = accumulatedActiveSeconds
        self.pausedDurationSeconds = pausedDurationSeconds
        self.startPage = startPage
        self.endPage = endPage
        self.notes = notes
        self.createdAt = createdAt
    }
}

public struct PendingBookProgressUpdate: Codable, Equatable {
    public let bookId: UUID
    public let newPage: Int
    public let updatedAt: Date
    
    public init(bookId: UUID, newPage: Int, updatedAt: Date = Date()) {
        self.bookId = bookId
        self.newPage = newPage
        self.updatedAt = updatedAt
    }
}

/// Thread-safe persistence bridge for sessions and progress updates initiated from WidgetKit,
/// Live Activities, or Siri / Shortcuts while the main SwiftData container is unavailable.
public enum ExternalSyncQueue {
    
    public static func enqueueCompletedSession(
        _ item: PendingSessionCompletion,
        userDefaults: UserDefaults = AppGroupConfig.sharedDefaults
    ) {
        var existing = fetchPendingSessions(userDefaults: userDefaults)
        if !existing.contains(where: { $0.id == item.id }) {
            existing.append(item)
        }
        saveArray(existing, forKey: AppGroupConfig.pendingCompletionsKey, userDefaults: userDefaults)
    }
    
    public static func fetchPendingSessions(
        userDefaults: UserDefaults = AppGroupConfig.sharedDefaults
    ) -> [PendingSessionCompletion] {
        var combined: [PendingSessionCompletion] = loadArray(forKey: AppGroupConfig.pendingCompletionsKey, userDefaults: userDefaults)
        if userDefaults == AppGroupConfig.sharedDefaults && userDefaults != .standard {
            let fallback: [PendingSessionCompletion] = loadArray(forKey: AppGroupConfig.pendingCompletionsKey, userDefaults: .standard)
            for item in fallback where !combined.contains(where: { $0.id == item.id }) {
                combined.append(item)
            }
        }
        return combined.sorted { $0.startedAt < $1.startedAt }
    }
    
    public static func drainCompletedSessions(
        userDefaults: UserDefaults = AppGroupConfig.sharedDefaults
    ) -> [PendingSessionCompletion] {
        let items = fetchPendingSessions(userDefaults: userDefaults)
        if !items.isEmpty {
            removeValue(forKey: AppGroupConfig.pendingCompletionsKey, userDefaults: userDefaults)
        }
        return items
    }
    
    public static func enqueuePageUpdate(
        _ item: PendingBookProgressUpdate,
        userDefaults: UserDefaults = AppGroupConfig.sharedDefaults
    ) {
        var existing: [PendingBookProgressUpdate] = loadArray(forKey: AppGroupConfig.pendingPageUpdatesKey, userDefaults: userDefaults)
        existing.removeAll { $0.bookId == item.bookId }
        existing.append(item)
        saveArray(existing, forKey: AppGroupConfig.pendingPageUpdatesKey, userDefaults: userDefaults)
    }
    
    public static func drainPageUpdates(
        userDefaults: UserDefaults = AppGroupConfig.sharedDefaults
    ) -> [PendingBookProgressUpdate] {
        var combined: [PendingBookProgressUpdate] = loadArray(forKey: AppGroupConfig.pendingPageUpdatesKey, userDefaults: userDefaults)
        if userDefaults == AppGroupConfig.sharedDefaults && userDefaults != .standard {
            let fallback: [PendingBookProgressUpdate] = loadArray(forKey: AppGroupConfig.pendingPageUpdatesKey, userDefaults: .standard)
            for item in fallback {
                if let idx = combined.firstIndex(where: { $0.bookId == item.bookId }) {
                    if item.updatedAt > combined[idx].updatedAt {
                        combined[idx] = item
                    }
                } else {
                    combined.append(item)
                }
            }
        }
        if !combined.isEmpty {
            removeValue(forKey: AppGroupConfig.pendingPageUpdatesKey, userDefaults: userDefaults)
        }
        return combined
    }
    
    public static func setPendingLaunchAction(
        _ action: String?,
        userDefaults: UserDefaults = AppGroupConfig.sharedDefaults
    ) {
        if let action {
            userDefaults.set(action, forKey: AppGroupConfig.pendingLaunchActionKey)
            if userDefaults == AppGroupConfig.sharedDefaults && userDefaults != .standard {
                UserDefaults.standard.set(action, forKey: AppGroupConfig.pendingLaunchActionKey)
            }
        } else {
            removeValue(forKey: AppGroupConfig.pendingLaunchActionKey, userDefaults: userDefaults)
        }
    }
    
    public static func consumePendingLaunchAction(
        userDefaults: UserDefaults = AppGroupConfig.sharedDefaults
    ) -> String? {
        let action = userDefaults.string(forKey: AppGroupConfig.pendingLaunchActionKey)
            ?? ((userDefaults == AppGroupConfig.sharedDefaults && userDefaults != .standard)
                ? UserDefaults.standard.string(forKey: AppGroupConfig.pendingLaunchActionKey)
                : nil)
        if action != nil {
            removeValue(forKey: AppGroupConfig.pendingLaunchActionKey, userDefaults: userDefaults)
        }
        return action
    }
    
    private static func loadArray<T: Decodable>(forKey key: String, userDefaults: UserDefaults) -> [T] {
        guard let data = userDefaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([T].self, from: data) else {
            return []
        }
        return decoded
    }
    
    private static func saveArray<T: Encodable>(_ items: [T], forKey key: String, userDefaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(items) {
            userDefaults.set(data, forKey: key)
            if userDefaults == AppGroupConfig.sharedDefaults && userDefaults != .standard {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }
    
    private static func removeValue(forKey key: String, userDefaults: UserDefaults) {
        userDefaults.removeObject(forKey: key)
        if userDefaults == AppGroupConfig.sharedDefaults && userDefaults != .standard {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}


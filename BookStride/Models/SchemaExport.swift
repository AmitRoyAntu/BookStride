//
//  SchemaExport.swift
//  BookStride
//
//  Transfer and backup DTO models for JSON export, import, and standalone testing.
//

import Foundation

public struct BookDTO: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var author: String
    public var coverColorHex: String
    public var coverIcon: String
    public var coverImageData: Data?
    public var totalPages: Int?
    public var currentPage: Int?
    public var status: String
    public var startDate: Date?
    public var finishDate: Date?
    public var rating: Int?
    public var bookDescription: String?
    public var appleBooksURL: String?
    public var importedFileName: String?
    public var sourceFormat: String?
    public var queueOrder: Int?
    public var tagsRawValue: String?
    public var bookmarkedPagesRaw: String?
    public var createdAt: Date
    public var updatedAt: Date
    
    public init(
        id: UUID = UUID(),
        title: String,
        author: String = "",
        coverColorHex: String = "forest",
        coverIcon: String = "book.closed",
        coverImageData: Data? = nil,
        totalPages: Int? = nil,
        currentPage: Int? = nil,
        status: String = ReadingStatus.currentlyReading.rawValue,
        startDate: Date? = Date(),
        finishDate: Date? = nil,
        rating: Int? = nil,
        bookDescription: String? = nil,
        appleBooksURL: String? = nil,
        importedFileName: String? = nil,
        sourceFormat: String? = "manual",
        queueOrder: Int? = nil,
        tagsRawValue: String? = nil,
        bookmarkedPagesRaw: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.coverColorHex = coverColorHex
        self.coverIcon = coverIcon
        self.coverImageData = coverImageData
        self.totalPages = totalPages
        self.currentPage = currentPage
        self.status = status
        self.startDate = startDate
        self.finishDate = finishDate
        self.rating = rating
        self.bookDescription = bookDescription
        self.appleBooksURL = appleBooksURL
        self.importedFileName = importedFileName
        self.sourceFormat = sourceFormat
        self.queueOrder = queueOrder
        self.tagsRawValue = tagsRawValue
        self.bookmarkedPagesRaw = bookmarkedPagesRaw
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.title = try container.decode(String.self, forKey: .title)
        self.author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        self.coverColorHex = try container.decodeIfPresent(String.self, forKey: .coverColorHex) ?? "forest"
        self.coverIcon = try container.decodeIfPresent(String.self, forKey: .coverIcon) ?? "book.closed"
        self.coverImageData = try container.decodeIfPresent(Data.self, forKey: .coverImageData)
        self.totalPages = try container.decodeIfPresent(Int.self, forKey: .totalPages)
        self.currentPage = try container.decodeIfPresent(Int.self, forKey: .currentPage)
        self.status = try container.decodeIfPresent(String.self, forKey: .status) ?? ReadingStatus.currentlyReading.rawValue
        self.startDate = try container.decodeIfPresent(Date.self, forKey: .startDate)
        self.finishDate = try container.decodeIfPresent(Date.self, forKey: .finishDate)
        self.rating = try container.decodeIfPresent(Int.self, forKey: .rating)
        self.bookDescription = try container.decodeIfPresent(String.self, forKey: .bookDescription)
        self.appleBooksURL = try container.decodeIfPresent(String.self, forKey: .appleBooksURL)
        self.importedFileName = try container.decodeIfPresent(String.self, forKey: .importedFileName)
        self.sourceFormat = try container.decodeIfPresent(String.self, forKey: .sourceFormat) ?? "manual"
        self.queueOrder = try container.decodeIfPresent(Int.self, forKey: .queueOrder)
        self.tagsRawValue = try container.decodeIfPresent(String.self, forKey: .tagsRawValue)
        self.bookmarkedPagesRaw = try container.decodeIfPresent(String.self, forKey: .bookmarkedPagesRaw)
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

public struct ReadingSessionDTO: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var bookId: UUID?
    public var startedAt: Date
    public var endedAt: Date?
    public var status: String
    public var accumulatedActiveSeconds: Int
    public var pausedDurationSeconds: Int
    public var startPage: Int?
    public var endPage: Int?
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    
    public init(
        id: UUID = UUID(),
        bookId: UUID? = nil,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        status: String = SessionStatus.completed.rawValue,
        accumulatedActiveSeconds: Int = 0,
        pausedDurationSeconds: Int = 0,
        startPage: Int? = nil,
        endPage: Int? = nil,
        notes: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.accumulatedActiveSeconds = accumulatedActiveSeconds
        self.pausedDurationSeconds = pausedDurationSeconds
        self.startPage = startPage
        self.endPage = endPage
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.bookId = try container.decodeIfPresent(UUID.self, forKey: .bookId)
        self.startedAt = try container.decode(Date.self, forKey: .startedAt)
        self.endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        self.status = try container.decodeIfPresent(String.self, forKey: .status) ?? SessionStatus.completed.rawValue
        self.accumulatedActiveSeconds = try container.decodeIfPresent(Int.self, forKey: .accumulatedActiveSeconds) ?? 0
        self.pausedDurationSeconds = try container.decodeIfPresent(Int.self, forKey: .pausedDurationSeconds) ?? 0
        self.startPage = try container.decodeIfPresent(Int.self, forKey: .startPage)
        self.endPage = try container.decodeIfPresent(Int.self, forKey: .endPage)
        self.notes = try container.decodeIfPresent(String.self, forKey: .notes)
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? startedAt
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? endedAt ?? startedAt
    }
    
    public var activeSeconds: Int {
        if accumulatedActiveSeconds > 0 {
            return accumulatedActiveSeconds
        } else if let end = endedAt {
            let total = Int(max(0, end.timeIntervalSince(startedAt)))
            return max(0, total - pausedDurationSeconds)
        }
        return 0
    }
}

public struct ReadingGoalDTO: Codable, Equatable, Sendable {
    public var dailyMinutes: Int
    public var dailyPages: Int?
    public var yearlyBookTarget: Int?
    public var restWeekdaysRaw: String?
    public var autoStreakFreezeEnabled: Bool?
    
    public init(
        dailyMinutes: Int = 30,
        dailyPages: Int? = nil,
        yearlyBookTarget: Int? = nil,
        restWeekdaysRaw: String? = nil,
        autoStreakFreezeEnabled: Bool? = nil
    ) {
        self.dailyMinutes = dailyMinutes
        self.dailyPages = dailyPages
        self.yearlyBookTarget = yearlyBookTarget
        self.restWeekdaysRaw = restWeekdaysRaw
        self.autoStreakFreezeEnabled = autoStreakFreezeEnabled
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.dailyMinutes = try container.decodeIfPresent(Int.self, forKey: .dailyMinutes) ?? 30
        self.dailyPages = try container.decodeIfPresent(Int.self, forKey: .dailyPages)
        self.yearlyBookTarget = try container.decodeIfPresent(Int.self, forKey: .yearlyBookTarget)
        self.restWeekdaysRaw = try container.decodeIfPresent(String.self, forKey: .restWeekdaysRaw)
        self.autoStreakFreezeEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoStreakFreezeEnabled)
    }
}

public struct JournalEntryDTO: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var bookId: UUID?
    public var content: String
    public var entryType: String
    public var pageNumber: Int?
    public var isFavorite: Bool
    public var createdAt: Date
    public var updatedAt: Date
    
    public init(
        id: UUID = UUID(),
        bookId: UUID? = nil,
        content: String,
        entryType: String = JournalEntryType.note.rawValue,
        pageNumber: Int? = nil,
        isFavorite: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.content = content
        self.entryType = entryType
        self.pageNumber = pageNumber
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    
    // Backwards compatibility initializer for legacy argument ordering
    public init(
        id: UUID = UUID(),
        bookId: UUID? = nil,
        createdAt: Date = Date(),
        type: String = JournalEntryType.note.rawValue,
        title: String = "",
        content: String,
        pageNumber: Int? = nil,
        isFavorite: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.content = content.isEmpty ? title : content
        self.entryType = type
        self.pageNumber = pageNumber
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.bookId = try container.decodeIfPresent(UUID.self, forKey: .bookId)
        self.content = try container.decode(String.self, forKey: .content)
        self.entryType = try container.decodeIfPresent(String.self, forKey: .entryType) ?? JournalEntryType.note.rawValue
        self.pageNumber = try container.decodeIfPresent(Int.self, forKey: .pageNumber)
        self.isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

public struct BookPageAnnotationDTO: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var bookId: UUID
    public var pageNumber: Int
    public var bookmarkNote: String?
    public var highlightsData: Data?
    public var drawingData: Data?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        bookId: UUID,
        pageNumber: Int,
        bookmarkNote: String? = nil,
        highlightsData: Data? = nil,
        drawingData: Data? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.pageNumber = max(1, pageNumber)
        self.bookmarkNote = bookmarkNote
        self.highlightsData = highlightsData
        self.drawingData = drawingData
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.bookId = try container.decode(UUID.self, forKey: .bookId)
        self.pageNumber = max(1, try container.decodeIfPresent(Int.self, forKey: .pageNumber) ?? 1)
        self.bookmarkNote = try container.decodeIfPresent(String.self, forKey: .bookmarkNote)
        self.highlightsData = try container.decodeIfPresent(Data.self, forKey: .highlightsData)
        self.drawingData = try container.decodeIfPresent(Data.self, forKey: .drawingData)
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

public struct BookStrideBackupPackage: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var appVersion: String
    public var exportedAt: Date
    public var sourceDeviceId: String?
    public var sourceDeviceName: String?
    public var books: [BookDTO]
    public var sessions: [ReadingSessionDTO]
    public var goals: ReadingGoalDTO?
    public var journalEntries: [JournalEntryDTO]
    public var pageAnnotations: [BookPageAnnotationDTO]
    
    public init(
        schemaVersion: Int = 1,
        appVersion: String = "1.0.0",
        exportedAt: Date = Date(),
        sourceDeviceId: String? = nil,
        sourceDeviceName: String? = nil,
        books: [BookDTO] = [],
        sessions: [ReadingSessionDTO] = [],
        goals: ReadingGoalDTO? = nil,
        journalEntries: [JournalEntryDTO] = [],
        pageAnnotations: [BookPageAnnotationDTO] = []
    ) {
        self.schemaVersion = schemaVersion
        self.appVersion = appVersion
        self.exportedAt = exportedAt
        self.sourceDeviceId = sourceDeviceId
        self.sourceDeviceName = sourceDeviceName
        self.books = books
        self.sessions = sessions
        self.goals = goals
        self.journalEntries = journalEntries
        self.pageAnnotations = pageAnnotations
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? "1.0.0"
        self.exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        self.sourceDeviceId = try container.decodeIfPresent(String.self, forKey: .sourceDeviceId)
        self.sourceDeviceName = try container.decodeIfPresent(String.self, forKey: .sourceDeviceName)
        self.books = try container.decodeIfPresent([BookDTO].self, forKey: .books) ?? []
        self.sessions = try container.decodeIfPresent([ReadingSessionDTO].self, forKey: .sessions) ?? []
        self.goals = try container.decodeIfPresent(ReadingGoalDTO.self, forKey: .goals)
        self.journalEntries = try container.decodeIfPresent([JournalEntryDTO].self, forKey: .journalEntries) ?? []
        self.pageAnnotations = try container.decodeIfPresent([BookPageAnnotationDTO].self, forKey: .pageAnnotations) ?? []
    }
}


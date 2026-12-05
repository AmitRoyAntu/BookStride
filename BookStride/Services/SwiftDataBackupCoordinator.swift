//
//  SwiftDataBackupCoordinator.swift
//  BookStride
//
//  Unified builder and timestamp-aware merge coordinator between SwiftData models,
//  local backups (Documents/Backups), and user-linked shared iCloud folders.
//

import Foundation
import SwiftData

public struct BackupMergeSummary: Equatable {
    public let booksAdded: Int
    public let booksUpdated: Int
    public let sessionsAdded: Int
    public let sessionsUpdated: Int
    public let journalAdded: Int
    
    public var totalChanges: Int {
        booksAdded + booksUpdated + sessionsAdded + sessionsUpdated + journalAdded
    }
    
    public var humanReadableDescription: String {
        if totalChanges == 0 {
            return "Already up to date—no newer changes were needed."
        }
        var parts: [String] = []
        if booksAdded > 0 { parts.append("\(booksAdded) new \(booksAdded == 1 ? "book" : "books")") }
        if booksUpdated > 0 { parts.append("\(booksUpdated) updated \(booksUpdated == 1 ? "book" : "books")") }
        if sessionsAdded > 0 { parts.append("\(sessionsAdded) new \(sessionsAdded == 1 ? "session" : "sessions")") }
        if sessionsUpdated > 0 { parts.append("\(sessionsUpdated) updated \(sessionsUpdated == 1 ? "session" : "sessions")") }
        if journalAdded > 0 { parts.append("\(journalAdded) new \(journalAdded == 1 ? "note" : "notes")") }
        return "Synced: " + parts.joined(separator: ", ") + "."
    }
}

public enum SwiftDataBackupCoordinator {
    
    @MainActor
    public static func buildBackupPackage(
        in context: ModelContext,
        includeCompressedCovers: Bool = true
    ) throws -> BookStrideBackupPackage {
        let books = try context.fetch(FetchDescriptor<Book>())
        let sessions = try context.fetch(FetchDescriptor<ReadingSession>())
        let goals = try context.fetch(FetchDescriptor<ReadingGoal>())
        let journal = try context.fetch(FetchDescriptor<JournalEntry>())
        let annotations = try context.fetch(FetchDescriptor<BookPageAnnotation>())
        
        let bookDTOs = books.map { b in
            BookDTO(
                id: b.id,
                title: b.title,
                author: b.author,
                coverColorHex: b.coverColorHex,
                coverIcon: b.coverIcon,
                coverImageData: includeCompressedCovers ? DataExportService.normalizedBackupCoverData(b.coverImageData) : nil,
                totalPages: b.totalPages,
                currentPage: b.currentPage,
                status: b.statusRawValue,
                startDate: b.startDate,
                finishDate: b.finishDate,
                rating: b.rating,
                bookDescription: b.bookDescription,
                appleBooksURL: b.appleBooksURL,
                importedFileName: b.importedFileName,
                sourceFormat: b.sourceFormatRawValue,
                queueOrder: b.queueOrder,
                tagsRawValue: b.tagsRawValue,
                bookmarkedPagesRaw: b.bookmarkedPagesRaw,
                createdAt: b.createdAt,
                updatedAt: b.updatedAt
            )
        }
        
        let sessionDTOs = sessions.map { s in
            ReadingSessionDTO(
                id: s.id,
                bookId: s.book?.id,
                startedAt: s.startedAt,
                endedAt: s.endedAt,
                status: s.statusRawValue,
                accumulatedActiveSeconds: s.accumulatedActiveSeconds,
                pausedDurationSeconds: s.pausedDurationSeconds,
                startPage: s.startPage,
                endPage: s.endPage,
                notes: s.notes,
                createdAt: s.createdAt,
                updatedAt: s.updatedAt
            )
        }
        
        let goalDTO: ReadingGoalDTO
        if let activeG = goals.first {
            goalDTO = ReadingGoalDTO(
                dailyMinutes: activeG.dailyMinutes,
                dailyPages: activeG.dailyPages,
                yearlyBookTarget: activeG.yearlyBookTarget,
                restWeekdaysRaw: activeG.restWeekdaysRaw,
                autoStreakFreezeEnabled: activeG.autoStreakFreezeEnabled
            )
        } else {
            goalDTO = ReadingGoalDTO(dailyMinutes: 30, dailyPages: nil, yearlyBookTarget: nil)
        }
        
        let journalDTOs = journal.map { j in
            JournalEntryDTO(
                id: j.id,
                bookId: j.book?.id,
                content: j.content,
                entryType: j.entryTypeRawValue,
                pageNumber: j.pageNumber,
                isFavorite: j.isFavorite,
                createdAt: j.createdAt,
                updatedAt: j.updatedAt
            )
        }
        
        let annotationDTOs = annotations.map { a in
            BookPageAnnotationDTO(
                id: a.id,
                bookId: a.bookId,
                pageNumber: a.pageNumber,
                bookmarkNote: a.bookmarkNote,
                highlightsData: a.highlightsData,
                drawingData: a.drawingData,
                createdAt: a.createdAt,
                updatedAt: a.updatedAt
            )
        }

        let folderService = SharedBackupFolderService.shared
        return BookStrideBackupPackage(
            schemaVersion: DataExportService.currentSchemaVersion,
            appVersion: "1.0.0",
            exportedAt: Date(),
            sourceDeviceId: folderService.deviceId,
            sourceDeviceName: folderService.deviceName,
            books: bookDTOs,
            sessions: sessionDTOs,
            goals: goalDTO,
            journalEntries: journalDTOs,
            pageAnnotations: annotationDTOs
        )
    }
    
    /// Performs automatic backup to sandbox `Documents/Backups` and any user-linked shared iCloud folder.
    @MainActor
    public static func performAutoBackup(in context: ModelContext) {
        do {
            let existingBooks = try context.fetch(FetchDescriptor<Book>())
            guard !existingBooks.isEmpty else { return }
            
            let package = try buildBackupPackage(in: context, includeCompressedCovers: true)
            DataExportService.performAutomaticLocalBackup(package: package)
            SharedBackupFolderService.shared.writeBackupToLinkedFolder(package)
        } catch {
            print("Auto backup encountered error: \(error.localizedDescription)")
        }
    }
    
    /// Safely merges an imported or remote backup package into SwiftData.
    /// When `respectUpdatedAt` is true (cross-device sync), older incoming records never overwrite newer local changes.
    @MainActor
    @discardableResult
    public static func mergeBackupPackage(
        _ package: BookStrideBackupPackage,
        into context: ModelContext,
        respectUpdatedAt: Bool = true
    ) throws -> BackupMergeSummary {
        var booksAdded = 0
        var booksUpdated = 0
        var sessionsAdded = 0
        var sessionsUpdated = 0
        var journalAdded = 0
        
        var bookMap: [UUID: Book] = [:]
        let existingBooks = try context.fetch(FetchDescriptor<Book>())
        for b in existingBooks {
            bookMap[b.id] = b
        }
        
        // Secondary title+author lookup for books created independently on two devices
        var dtoToLocalBook: [UUID: Book] = [:]
        
        for bDTO in package.books {
            let matchedById = bookMap[bDTO.id]
            let matchedByTitleAuthor = matchedById ?? existingBooks.first(where: { local in
                local.title.localizedCaseInsensitiveCompare(bDTO.title) == .orderedSame &&
                local.author.localizedCaseInsensitiveCompare(bDTO.author) == .orderedSame
            })
            
            if let existing = matchedByTitleAuthor {
                dtoToLocalBook[bDTO.id] = existing
                let shouldApply = !respectUpdatedAt || DataExportService.shouldApplyIncomingUpdate(
                    incomingUpdatedAt: bDTO.updatedAt,
                    localUpdatedAt: existing.updatedAt
                )
                if shouldApply {
                    existing.title = bDTO.title
                    existing.author = bDTO.author
                    existing.coverColorHex = bDTO.coverColorHex
                    existing.coverIcon = bDTO.coverIcon
                    if let coverData = bDTO.coverImageData {
                        existing.coverImageData = CoverImageOptimizer.compressCoverData(coverData)
                    }
                    existing.totalPages = bDTO.totalPages
                    existing.currentPage = bDTO.currentPage
                    existing.statusRawValue = bDTO.status
                    existing.startDate = bDTO.startDate
                    existing.finishDate = bDTO.finishDate
                    existing.rating = bDTO.rating
                    existing.bookDescription = bDTO.bookDescription
                    existing.appleBooksURL = bDTO.appleBooksURL
                    existing.importedFileName = bDTO.importedFileName
                    existing.sourceFormatRawValue = bDTO.sourceFormat
                    existing.queueOrder = bDTO.queueOrder
                    existing.tagsRawValue = bDTO.tagsRawValue
                    existing.bookmarkedPagesRaw = bDTO.bookmarkedPagesRaw
                    existing.updatedAt = bDTO.updatedAt
                    booksUpdated += 1
                } else if existing.coverImageData == nil, let coverData = bDTO.coverImageData {
                    // Fill missing cover art even if local book metadata is slightly newer
                    existing.coverImageData = CoverImageOptimizer.compressCoverData(coverData)
                    booksUpdated += 1
                }
            } else {
                let newBook = Book(
                    id: bDTO.id,
                    title: bDTO.title,
                    author: bDTO.author,
                    coverImageData: CoverImageOptimizer.compressOptionalCoverData(bDTO.coverImageData),
                    coverColorHex: bDTO.coverColorHex,
                    coverIcon: bDTO.coverIcon,
                    totalPages: bDTO.totalPages,
                    currentPage: bDTO.currentPage,
                    status: ReadingStatus(rawValue: bDTO.status) ?? .currentlyReading,
                    startDate: bDTO.startDate,
                    finishDate: bDTO.finishDate,
                    rating: bDTO.rating,
                    bookDescription: bDTO.bookDescription,
                    appleBooksURL: bDTO.appleBooksURL,
                    importedFileName: bDTO.importedFileName,
                    sourceFormat: BookSourceFormat(rawValue: bDTO.sourceFormat ?? "Manual") ?? .manual,
                    queueOrder: bDTO.queueOrder,
                    tags: BookTag.decodeList(from: bDTO.tagsRawValue),
                    bookmarkedPages: Book.decodePageList(from: bDTO.bookmarkedPagesRaw),
                    createdAt: bDTO.createdAt,
                    updatedAt: bDTO.updatedAt
                )
                context.insert(newBook)
                bookMap[newBook.id] = newBook
                dtoToLocalBook[bDTO.id] = newBook
                booksAdded += 1
            }
        }
        
        var sessionMap: [UUID: ReadingSession] = [:]
        let existingSessions = try context.fetch(FetchDescriptor<ReadingSession>())
        for s in existingSessions {
            sessionMap[s.id] = s
        }
        
        for sDTO in package.sessions {
            let book = sDTO.bookId.flatMap { dtoToLocalBook[$0] ?? bookMap[$0] }
            if let existing = sessionMap[sDTO.id] {
                let shouldApply = !respectUpdatedAt || DataExportService.shouldApplyIncomingUpdate(
                    incomingUpdatedAt: sDTO.updatedAt,
                    localUpdatedAt: existing.updatedAt
                )
                if shouldApply {
                    existing.book = book
                    existing.startedAt = sDTO.startedAt
                    existing.endedAt = sDTO.endedAt
                    existing.statusRawValue = sDTO.status
                    existing.accumulatedActiveSeconds = sDTO.accumulatedActiveSeconds
                    existing.pausedDurationSeconds = sDTO.pausedDurationSeconds
                    existing.startPage = sDTO.startPage
                    existing.endPage = sDTO.endPage
                    existing.notes = sDTO.notes
                    existing.updatedAt = sDTO.updatedAt
                    sessionsUpdated += 1
                }
            } else {
                let newSession = ReadingSession(
                    id: sDTO.id,
                    book: book,
                    startedAt: sDTO.startedAt,
                    endedAt: sDTO.endedAt,
                    status: SessionStatus(rawValue: sDTO.status) ?? .completed,
                    accumulatedActiveSeconds: sDTO.accumulatedActiveSeconds,
                    pausedDurationSeconds: sDTO.pausedDurationSeconds,
                    startPage: sDTO.startPage,
                    endPage: sDTO.endPage,
                    notes: sDTO.notes,
                    createdAt: sDTO.createdAt,
                    updatedAt: sDTO.updatedAt
                )
                context.insert(newSession)
                sessionMap[newSession.id] = newSession
                sessionsAdded += 1
            }
        }
        
        var journalMap: [UUID: JournalEntry] = [:]
        let existingJournals = try context.fetch(FetchDescriptor<JournalEntry>())
        for j in existingJournals {
            journalMap[j.id] = j
        }
        
        for jDTO in package.journalEntries {
            let book = jDTO.bookId.flatMap { dtoToLocalBook[$0] ?? bookMap[$0] }
            if let existing = journalMap[jDTO.id] {
                if !respectUpdatedAt || DataExportService.shouldApplyIncomingUpdate(
                    incomingUpdatedAt: jDTO.updatedAt,
                    localUpdatedAt: existing.updatedAt
                ) {
                    existing.book = book
                    existing.content = jDTO.content
                    existing.entryTypeRawValue = jDTO.entryType
                    existing.pageNumber = jDTO.pageNumber
                    existing.isFavorite = jDTO.isFavorite
                    existing.updatedAt = jDTO.updatedAt
                }
            } else {
                let newEntry = JournalEntry(
                    id: jDTO.id,
                    book: book,
                    content: jDTO.content,
                    entryType: JournalEntryType(rawValue: jDTO.entryType) ?? .note,
                    pageNumber: jDTO.pageNumber,
                    isFavorite: jDTO.isFavorite,
                    createdAt: jDTO.createdAt,
                    updatedAt: jDTO.updatedAt
                )
                context.insert(newEntry)
                journalMap[newEntry.id] = newEntry
                journalAdded += 1
            }
        }
        
        if let gDTO = package.goals {
            let existingGoals = try context.fetch(FetchDescriptor<ReadingGoal>())
            let targetGoal: ReadingGoal
            let goalIsNewer: Bool
            if let first = existingGoals.first {
                targetGoal = first
                goalIsNewer = !respectUpdatedAt || DataExportService.shouldApplyIncomingUpdate(
                    incomingUpdatedAt: package.exportedAt,
                    localUpdatedAt: first.updatedAt
                )
            } else {
                targetGoal = ReadingGoal()
                context.insert(targetGoal)
                goalIsNewer = true
            }
            if goalIsNewer {
                targetGoal.dailyMinutes = gDTO.dailyMinutes
                targetGoal.dailyPages = gDTO.dailyPages
                targetGoal.yearlyBookTarget = gDTO.yearlyBookTarget
                if let rw = gDTO.restWeekdaysRaw {
                    targetGoal.restWeekdaysRaw = rw
                }
                if let freeze = gDTO.autoStreakFreezeEnabled {
                    targetGoal.autoStreakFreezeEnabled = freeze
                }
                targetGoal.updatedAt = package.exportedAt
            }
        }
        
        let existingAnnotations = try context.fetch(FetchDescriptor<BookPageAnnotation>())
        var annotationByBookPage: [String: BookPageAnnotation] = [:]
        for ann in existingAnnotations {
            annotationByBookPage["\(ann.bookId.uuidString)_\(ann.pageNumber)"] = ann
        }

        for aDTO in package.pageAnnotations {
            let resolvedBookId = dtoToLocalBook[aDTO.bookId]?.id ?? aDTO.bookId
            let compositeKey = "\(resolvedBookId.uuidString)_\(aDTO.pageNumber)"
            if let existing = annotationByBookPage[compositeKey] {
                if !respectUpdatedAt || DataExportService.shouldApplyIncomingUpdate(
                    incomingUpdatedAt: aDTO.updatedAt,
                    localUpdatedAt: existing.updatedAt
                ) {
                    existing.bookmarkNote = aDTO.bookmarkNote
                    existing.highlightsData = aDTO.highlightsData
                    existing.drawingData = aDTO.drawingData
                    existing.updatedAt = aDTO.updatedAt
                }
            } else {
                let newAnnotation = BookPageAnnotation(
                    id: aDTO.id,
                    bookId: resolvedBookId,
                    pageNumber: aDTO.pageNumber,
                    bookmarkNote: aDTO.bookmarkNote,
                    highlightsData: aDTO.highlightsData,
                    drawingData: aDTO.drawingData,
                    createdAt: aDTO.createdAt,
                    updatedAt: aDTO.updatedAt
                )
                context.insert(newAnnotation)
                annotationByBookPage[compositeKey] = newAnnotation
            }
        }

        try context.save()
        IncomingShareProcessor.refreshBookCache(in: context)
        IncomingShareProcessor.syncTodayProgressSnapshot(in: context)
        
        return BackupMergeSummary(
            booksAdded: booksAdded,
            booksUpdated: booksUpdated,
            sessionsAdded: sessionsAdded,
            sessionsUpdated: sessionsUpdated,
            journalAdded: journalAdded
        )
    }
}

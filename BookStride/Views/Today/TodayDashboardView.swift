//
//  TodayDashboardView.swift
//  BookStride
//
//  Main landing dashboard for BookStride on iPadOS.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

public struct TodayDashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var timerService = ReadingTimerService.shared
    @ObservedObject private var sharedFolderService = SharedBackupFolderService.shared
    
    @Query(sort: \ReadingSession.startedAt, order: .reverse)
    private var allSessions: [ReadingSession]
    
    @Query(sort: \Book.updatedAt, order: .reverse)
    private var allBooks: [Book]
    
    @Query private var goals: [ReadingGoal]
    
    @AppStorage("BookStride_hasDismissedQuickStart") private var hasDismissedQuickStart: Bool = false
    @State private var showingBookPicker: Bool = false
    @State private var showingAddBookSheet: Bool = false
    @State private var showingManualSessionSheet: Bool = false
    @State private var showingActiveSessionModal: Bool = false
    @State private var showingImportPicker: Bool = false
    @State private var importedMetadataToReview: ExtractedBookMetadata?
    @State private var importErrorMessage: String?
    @State private var showingImportErrorAlert: Bool = false
    @State private var milestoneBanner: (title: String, subtitle: String, icon: String)? = nil
    @State private var didCelebrateDailyGoalToday: Bool = false
    @State private var bookForReader: Book? = nil
    
    // Motivational quotes rotation
    private let motivationalQuotes = [
        "“A reader lives a thousand lives before he dies.” — George R.R. Martin",
        "“Books are a uniquely portable magic.” — Stephen King",
        "“Reading is to the mind what exercise is to the body.” — Joseph Addison",
        "“There is no friend as loyal as a book.” — Ernest Hemingway",
        "“Today a reader, tomorrow a leader.” — Margaret Fuller"
    ]
    
    public init() {}
    
    private var dailyGoalMinutes: Int {
        goals.first?.dailyMinutes ?? 30
    }
    
    private var dailyGoalSeconds: Int {
        dailyGoalMinutes * 60
    }
    
    private var streakConfiguration: StreakConfiguration {
        let goal = goals.first
        return StreakConfiguration(
            restWeekdays: goal?.restWeekdays ?? [],
            autoFreezeEnabled: goal?.isAutoStreakFreezeEnabled ?? true
        )
    }
    
    // Compute today's active seconds, pages read, and streak
    private var todayStats: (todaySeconds: Int, todayPages: Int, sessionCountToday: Int, streak: StreakInfo) {
        let cal = Calendar.current
        let today = Date()
        let startOfToday = cal.startOfDay(for: today)
        
        var dailyTotals: [Date: Int] = [:]
        var todaySessions = 0
        var todayPages = 0
        
        let completed = allSessions.filter { $0.status == .completed }
        for s in completed {
            let activeSec = s.activeDurationSeconds
            guard activeSec > 0 else { continue }
            let end = s.endedAt ?? s.startedAt.addingTimeInterval(Double(activeSec))
            let allocations = DateUtilities.splitSessionAcrossDays(
                startedAt: s.startedAt,
                endedAt: end,
                activeSeconds: activeSec,
                calendar: cal
            )
            for a in allocations {
                dailyTotals[a.date, default: 0] += a.activeSeconds
            }
            if cal.isDateInToday(s.startedAt) {
                todaySessions += 1
                if let pages = s.pagesRead, pages > 0 {
                    todayPages += pages
                }
            }
        }
        
        // Add active session elapsed seconds to today if a session is currently open (running or paused)
        let liveSeconds = timerService.currentElapsedSeconds
        let isSessionActive = (timerService.activeState != nil)
        let todayTotal = (dailyTotals[startOfToday] ?? 0) + (isSessionActive ? liveSeconds : 0)
        dailyTotals[startOfToday] = todayTotal
        
        let streak = StreakCalculationService.calculateStreak(
            dailyTotals: dailyTotals,
            dailyGoalMinutes: dailyGoalMinutes,
            today: today,
            calendar: cal,
            configuration: streakConfiguration
        )
        
        return (todayTotal, todayPages, todaySessions, streak)
    }
    
    private var yearlyChallengeProgress: YearlyChallengeProgress? {
        guard let target = goals.first?.yearlyBookTarget, target > 0 else { return nil }
        let bookDTOs = allBooks.map {
            BookDTO(
                id: $0.id,
                title: $0.title,
                author: $0.author,
                status: $0.statusRawValue,
                startDate: $0.startDate,
                finishDate: $0.finishDate
            )
        }
        let sessionDTOs = allSessions.map {
            ReadingSessionDTO(
                id: $0.id,
                bookId: $0.book?.id,
                startedAt: $0.startedAt,
                endedAt: $0.endedAt,
                status: $0.statusRawValue,
                accumulatedActiveSeconds: $0.accumulatedActiveSeconds
            )
        }
        return ReadingStatisticsService.computeYearlyChallengeProgress(
            books: bookDTOs,
            sessions: sessionDTOs,
            targetBooks: target
        )
    }
    
    private var currentlyReadingBooks: [Book] {
        allBooks.filter { $0.status == .currentlyReading }
    }
    
    private var wantToReadQueueBooks: [Book] {
        allBooks
            .filter { $0.status == .wantToRead }
            .sorted {
                let q1 = $0.queueOrder ?? Int.max
                let q2 = $1.queueOrder ?? Int.max
                if q1 != q2 { return q1 < q2 }
                return $0.createdAt < $1.createdAt
            }
    }
    
    private var upNextBook: Book? {
        wantToReadQueueBooks.first
    }
    
    private var timeOfDayGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good Morning"
        case 12..<17: return "Good Afternoon"
        case 17..<22: return "Good Evening"
        default: return "Quiet Late Reading"
        }
    }
    
    private var todayFormattedDate: String {
        Date().formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
    
    private var completedSessions: [ReadingSession] {
        allSessions.filter { $0.status == .completed }
    }
    
    private var recentSessions: [ReadingSession] {
        Array(completedSessions.prefix(3))
    }
    
    private var activeBook: Book? {
        guard let bId = timerService.activeState?.bookId else { return nil }
        return allBooks.first(where: { $0.id == bId })
    }
    
    public var body: some View {
        GeometryReader { outerGeo in
            let isWideLayout = outerGeo.size.width >= 860
            
            ScrollView {
                VStack(spacing: 22) {
                    // Editorial Masthead Header
                    editorialMastheadHeader
                    
                    // Milestone Celebration Banner (Goal Met or Book Finished)
                    if let banner = milestoneBanner {
                        milestoneCelebrationCard(banner: banner)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    
                    // Shared iCloud Backup Folder Sync Prompt (Option B: 1-tap Sync Now)
                    if let remoteBackup = sharedFolderService.pendingRemoteBackup {
                        remoteBackupSyncBanner(notice: remoteBackup)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    
                    // Active Reading Banner (when a timer is running or paused)
                    if timerService.activeState != nil {
                        activeSessionBanner
                    }
                    
                    // Bento Hero: Podium + Daily Progress (Side-by-side on wide iPad/macOS)
                    if !allBooks.isEmpty {
                        if isWideLayout {
                            HStack(alignment: .top, spacing: 20) {
                                DeskPodiumView(
                                    currentlyReadingBooks: currentlyReadingBooks,
                                    upNextBook: upNextBook,
                                    allCompletedSessions: completedSessions,
                                    dailyGoalMinutes: dailyGoalMinutes,
                                    activeBookId: timerService.activeState?.bookId,
                                    isTimerRunning: timerService.isRunning,
                                    onQuickPageDelta: { book, delta in
                                        applyQuickPageDelta(to: book, delta: delta)
                                    },
                                    onStartOrResumeSession: { book in
                                        if timerService.activeState?.bookId == book.id {
                                            showingActiveSessionModal = true
                                        } else if timerService.activeState == nil {
                                            startNewSession(book: book, startPage: book.currentPage)
                                        } else {
                                            showingActiveSessionModal = true
                                        }
                                    },
                                    onStartUpNextBook: { nextBook in
                                        nextBook.status = .currentlyReading
                                        if nextBook.startDate == nil { nextBook.startDate = Date() }
                                        nextBook.queueOrder = nil
                                        nextBook.updatedAt = Date()
                                        try? modelContext.save()
                                        IncomingShareProcessor.refreshBookCache(in: modelContext)
                                        startNewSession(book: nextBook, startPage: nextBook.currentPage)
                                    },
                                    onPickAnotherBook: {
                                        showingBookPicker = true
                                    },
                                    canOpenReader: { book in
                                        canOpenBuiltInReader(for: book)
                                    },
                                    onOpenReader: { book in
                                        bookForReader = book
                                    }
                                )
                                .frame(maxWidth: .infinity)
                                
                                VStack(spacing: 16) {
                                    DailyProgressCard(
                                        todaySeconds: todayStats.todaySeconds,
                                        goalSeconds: dailyGoalSeconds,
                                        sessionCountToday: todayStats.sessionCountToday,
                                        currentStreakDays: todayStats.streak.currentStreak,
                                        dailyPagesToday: todayStats.todayPages,
                                        dailyPagesGoal: goals.first?.dailyPages,
                                        freezesAvailable: todayStats.streak.freezesAvailable,
                                        isTodayRestDay: todayStats.streak.isTodayRestDay
                                    )
                                    
                                    if let yearlyProgress = yearlyChallengeProgress {
                                        YearlyReadingChallengeCard(progress: yearlyProgress)
                                    }
                                }
                                .frame(width: min(max(330, outerGeo.size.width * 0.37), 410))
                            }
                        } else {
                            DeskPodiumView(
                                currentlyReadingBooks: currentlyReadingBooks,
                                upNextBook: upNextBook,
                                allCompletedSessions: completedSessions,
                                dailyGoalMinutes: dailyGoalMinutes,
                                activeBookId: timerService.activeState?.bookId,
                                isTimerRunning: timerService.isRunning,
                                onQuickPageDelta: { book, delta in
                                    applyQuickPageDelta(to: book, delta: delta)
                                },
                                onStartOrResumeSession: { book in
                                    if timerService.activeState?.bookId == book.id {
                                        showingActiveSessionModal = true
                                    } else if timerService.activeState == nil {
                                        startNewSession(book: book, startPage: book.currentPage)
                                    } else {
                                        showingActiveSessionModal = true
                                    }
                                },
                                onStartUpNextBook: { nextBook in
                                    nextBook.status = .currentlyReading
                                    if nextBook.startDate == nil { nextBook.startDate = Date() }
                                    nextBook.queueOrder = nil
                                    nextBook.updatedAt = Date()
                                    try? modelContext.save()
                                    IncomingShareProcessor.refreshBookCache(in: modelContext)
                                    startNewSession(book: nextBook, startPage: nextBook.currentPage)
                                },
                                onPickAnotherBook: {
                                    showingBookPicker = true
                                },
                                canOpenReader: { book in
                                    canOpenBuiltInReader(for: book)
                                },
                                onOpenReader: { book in
                                    bookForReader = book
                                }
                            )
                            
                            DailyProgressCard(
                                todaySeconds: todayStats.todaySeconds,
                                goalSeconds: dailyGoalSeconds,
                                sessionCountToday: todayStats.sessionCountToday,
                                currentStreakDays: todayStats.streak.currentStreak,
                                dailyPagesToday: todayStats.todayPages,
                                dailyPagesGoal: goals.first?.dailyPages,
                                freezesAvailable: todayStats.streak.freezesAvailable,
                                isTodayRestDay: todayStats.streak.isTodayRestDay
                            )
                            
                            if let yearlyProgress = yearlyChallengeProgress {
                                YearlyReadingChallengeCard(progress: yearlyProgress)
                            }
                        }
                    } else {
                        DailyProgressCard(
                            todaySeconds: todayStats.todaySeconds,
                            goalSeconds: dailyGoalSeconds,
                            sessionCountToday: todayStats.sessionCountToday,
                            currentStreakDays: todayStats.streak.currentStreak,
                            dailyPagesToday: todayStats.todayPages,
                            dailyPagesGoal: goals.first?.dailyPages,
                            freezesAvailable: todayStats.streak.freezesAvailable,
                            isTodayRestDay: todayStats.streak.isTodayRestDay
                        )
                        
                        if allSessions.isEmpty && !hasDismissedQuickStart {
                            quickStartWelcomeCard
                        }
                        
                        if let yearlyProgress = yearlyChallengeProgress {
                            YearlyReadingChallengeCard(progress: yearlyProgress)
                        }
                        
                        startReadingControlBar
                    }
                    
                    // Smarter Secondary Shelf: Other active books OR Up Next queue
                    if currentlyReadingBooks.count > 1 {
                        currentlyReadingSection
                    } else if currentlyReadingBooks.isEmpty && wantToReadQueueBooks.count > 1 {
                        upNextQueueShelfSection
                    } else if currentlyReadingBooks.count == 1 && !wantToReadQueueBooks.isEmpty {
                        upNextQueueShelfSection
                    }
                    
                    // Recent Reading Sessions
                    if !recentSessions.isEmpty {
                        recentSessionsSection
                    }
                    
                    // Non-intrusive editorial quote footer
                    motivationalCard
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .BookStrideBackground()
        .navigationTitle("Today")
        .animation(BookStrideMotion.snappy, value: milestoneBanner != nil)
        .sheet(isPresented: $showingBookPicker) {
            BookPickerSheet(
                onSelectBook: { book, startPage in
                    startNewSession(book: book, startPage: startPage)
                },
                onAddNewBook: {
                    showingAddBookSheet = true
                }
            )
        }
        .sheet(isPresented: $showingAddBookSheet) {
            AddEditBookSheet(bookToEdit: nil)
        }
        .sheet(isPresented: $showingManualSessionSheet) {
            ManualSessionSheet()
        }
        .sheet(isPresented: $showingActiveSessionModal) {
            ActiveSessionView(
                timerService: timerService,
                associatedBook: activeBook,
                onFinish: { endPage, notes in
                    saveFinishedSession(endPage: endPage, notes: notes)
                }
            )
        }
        .sheet(isPresented: $timerService.showStaleSessionAlert) {
            SessionRecoveryAlertView(timerService: timerService)
        }
        .fileImporter(
            isPresented: $showingImportPicker,
            allowedContentTypes: [.pdf, .epub],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let selectedURL = urls.first else { return }
                do {
                    let metadata = try BookImportService.extractMetadata(from: selectedURL)
                    importedMetadataToReview = metadata
                } catch {
                    importErrorMessage = error.localizedDescription
                    showingImportErrorAlert = true
                }
            case .failure(let error):
                importErrorMessage = error.localizedDescription
                showingImportErrorAlert = true
            }
        }
        .sheet(item: $importedMetadataToReview) { metadata in
            ImportBookReviewSheet(metadata: metadata)
        }
        #if os(iOS)
        .fullScreenCover(item: $bookForReader) { book in
            BookReaderContainerView(book: book)
        }
        #else
        .sheet(item: $bookForReader) { book in
            BookReaderContainerView(book: book)
        }
        #endif
        .alert("Import Failed", isPresented: $showingImportErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importErrorMessage ?? "Unable to import book.")
        }
        .onAppear {
            IncomingShareProcessor.reconcileExternalUpdates(modelContext: modelContext)
            syncTodayProgress()
            sharedFolderService.checkForNewerRemoteBackupAsync()
            didCelebrateDailyGoalToday = todayStats.todaySeconds >= dailyGoalSeconds
            if timerService.shouldOpenTimerModal {
                showingActiveSessionModal = true
                timerService.shouldOpenTimerModal = false
            } else if timerService.shouldTriggerBookPicker {
                if timerService.activeState != nil {
                    showingActiveSessionModal = true
                } else {
                    showingBookPicker = true
                }
                timerService.shouldTriggerBookPicker = false
            }
        }
        .onChange(of: todayStats.todaySeconds) { oldValue, newValue in
            syncTodayProgress()
            if !didCelebrateDailyGoalToday && oldValue < dailyGoalSeconds && newValue >= dailyGoalSeconds {
                didCelebrateDailyGoalToday = true
                milestoneBanner = (
                    title: "Daily Reading Goal Completed!",
                    subtitle: "You reached \(dailyGoalMinutes) minutes today and extended your streak.",
                    icon: "sparkles"
                )
            }
        }
        .onChange(of: timerService.shouldOpenTimerModal) { _, open in
            if open {
                showingActiveSessionModal = true
                timerService.shouldOpenTimerModal = false
            }
        }
        .onChange(of: timerService.shouldTriggerBookPicker) { _, trigger in
            if trigger {
                if timerService.activeState != nil {
                    showingActiveSessionModal = true
                } else {
                    showingBookPicker = true
                }
                timerService.shouldTriggerBookPicker = false
            }
        }
    }
    
    private func syncTodayProgress() {
        timerService.updateTodayProgress(
            todaySeconds: todayStats.todaySeconds,
            dailyGoalSeconds: dailyGoalSeconds,
            sessionCountToday: todayStats.sessionCountToday,
            currentStreakDays: todayStats.streak.currentStreak
        )
    }
    
    private func applyQuickPageDelta(to book: Book, delta: Int) {
        let current = book.currentPage ?? 0
        var updated = max(0, current + delta)
        if let total = book.totalPages {
            updated = min(total, updated)
        }
        guard updated != current else { return }
        book.currentPage = updated
        if let total = book.totalPages, updated >= total {
            let wasAlreadyFinished = (book.status == .finished)
            book.status = .finished
            if book.finishDate == nil {
                book.finishDate = Date()
            }
            if !wasAlreadyFinished {
                milestoneBanner = (
                    title: "Finished “\(book.title)”!",
                    subtitle: "Marked complete at page \(updated). Visit Book Detail to leave a rating.",
                    icon: "checkmark.seal.fill"
                )
            }
        }
        book.updatedAt = Date()
        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
    }
    
    // MARK: - Subviews
    
    private var editorialMastheadHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                mastheadGreetingBlock
                Spacer()
                mastheadQuickActions
            }
            
            VStack(alignment: .leading, spacing: 12) {
                mastheadGreetingBlock
                mastheadQuickActions
            }
        }
    }
    
    private var mastheadGreetingBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(timeOfDayGreeting)
                .font(.system(.title, design: .serif, weight: .bold))
                .foregroundColor(BookStrideTheme.deepCharcoal)
            
            HStack(spacing: 10) {
                Text(todayFormattedDate)
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                
                if todayStats.streak.currentStreak > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "flame.fill")
                            .foregroundColor(BookStrideTheme.streakAmber)
                        Text("\(todayStats.streak.currentStreak)d streak")
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                        if todayStats.streak.freezesAvailable > 0 {
                            Text("• \(todayStats.streak.freezesAvailable)🛡")
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .BookStrideSurface(.inset, cornerRadius: 14)
                }
            }
        }
    }
    
    private var mastheadQuickActions: some View {
        HStack(spacing: 10) {
            Button {
                showingManualSessionSheet = true
            } label: {
                Label("Log Session", systemImage: "plus.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .BookStrideSurface(.standard, cornerRadius: 20)
            }
            .buttonStyle(TactileCardButtonStyle())
            .bookStrideInteractiveHover(lift: -2)
            
            Button {
                showingAddBookSheet = true
            } label: {
                Label("Add Book", systemImage: "book.badge.plus")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .BookStrideSurface(.standard, cornerRadius: 20)
            }
            .buttonStyle(TactileCardButtonStyle())
            .bookStrideInteractiveHover(lift: -2)
            
            if !allBooks.isEmpty {
                Button {
                    if timerService.activeState != nil {
                        showingActiveSessionModal = true
                    } else {
                        showingBookPicker = true
                    }
                } label: {
                    Label(timerService.activeState != nil ? "Open Timer" : "Pick & Read", systemImage: timerService.activeState != nil ? "timer" : "play.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 9)
                        .background(BookStrideTheme.forestGreen)
                        .clipShape(Capsule())
                        .shadow(color: BookStrideTheme.forestGreen.opacity(0.24), radius: 6, x: 0, y: 2)
                }
                .buttonStyle(TactileCardButtonStyle())
                .bookStrideInteractiveHover(lift: -2)
            }
        }
    }
    
    private func milestoneCelebrationCard(banner: (title: String, subtitle: String, icon: String)) -> some View {
        HStack(spacing: 14) {
            Image(systemName: banner.icon)
                .font(.title3.weight(.semibold))
                .foregroundColor(BookStrideTheme.streakAmber)
                .frame(width: 40, height: 40)
                .background(BookStrideTheme.streakAmber.opacity(0.14))
                .clipShape(Circle())
            
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(.subheadline, design: .serif, weight: .bold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Text(banner.subtitle)
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            Spacer()
            
            Button {
                withAnimation(BookStrideMotion.snappy) {
                    milestoneBanner = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding(8)
                    .background(BookStrideTheme.insetSurface)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss celebration")
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [BookStrideTheme.streakAmber.opacity(0.08), Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .BookStrideSurface(.hero, cornerRadius: 16)
    }
    
    private var activeSessionBanner: some View {
        let coverTint = activeBook.flatMap { BookStrideTheme.bookCoverColors[$0.coverColorHex] } ?? BookStrideTheme.forestGreen
        
        return Button {
            showingActiveSessionModal = true
        } label: {
            HStack(spacing: 16) {
                Circle()
                    .fill(timerService.isPaused ? BookStrideTheme.streakAmber : coverTint)
                    .frame(width: 12, height: 12)
                    .shadow(color: (timerService.isPaused ? BookStrideTheme.streakAmber : coverTint).opacity(0.45), radius: 5)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(timerService.isPaused ? "Paused Reading Session" : "Reading in Progress")
                        .font(.headline)
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    
                    Text(timerService.activeState?.bookTitle ?? "Session")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .lineLimit(1)
                }
                
                Spacer()
                
                Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                    .font(.system(.title3, design: .monospaced, weight: .semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .bookStrideNumericTransition(value: timerService.currentElapsedSeconds)
                
                Image(systemName: "chevron.right")
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            .padding()
            .background(
                LinearGradient(
                    colors: [coverTint.opacity(0.08), Color.clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            )
            .BookStrideSurface(.hero, cornerRadius: 16)
        }
        .buttonStyle(TactileCardButtonStyle())
        .bookStrideInteractiveHover(lift: -2, highlightColor: coverTint)
    }
    
    private var startReadingControlBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                startReadingButton
                logPastSessionButton
            }
            VStack(spacing: 12) {
                startReadingButton
                logPastSessionButton
            }
        }
    }
    
    private var startReadingButton: some View {
        Button {
            if timerService.activeState != nil {
                showingActiveSessionModal = true
            } else {
                showingBookPicker = true
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: timerService.activeState != nil ? "hourglass" : "play.circle.fill")
                    .font(.title3)
                Text(timerService.activeState != nil ? "View Active Session" : "Start Reading")
                    .font(.headline)
                    .lineLimit(1)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(BookStrideTheme.forestGreen)
            .cornerRadius(LayoutConstants.cardCornerRadius)
        }
    }
    
    private var logPastSessionButton: some View {
        Button {
            showingManualSessionSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle")
                Text("Log Past Session")
                    .lineLimit(1)
            }
            .font(.callout.weight(.medium))
            .foregroundColor(BookStrideTheme.deepCharcoal)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(BookStrideTheme.cardLight)
            .overlay(
                RoundedRectangle(cornerRadius: LayoutConstants.cardCornerRadius)
                    .stroke(BookStrideTheme.borderLight, lineWidth: 1)
            )
            .cornerRadius(LayoutConstants.cardCornerRadius)
        }
    }
    
    private var currentlyReadingSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(
                title: "Also on Your Desk",
                subtitle: "\(currentlyReadingBooks.count) books in progress"
            )
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(currentlyReadingBooks) { book in
                        NavigationLink {
                            BookDetailView(book: book)
                        } label: {
                            HStack(spacing: 14) {
                                BookCoverThumbnail(
                                    imageData: book.coverImageData,
                                    title: book.title,
                                    author: book.author,
                                    colorHex: book.coverColorHex,
                                    iconName: book.coverIcon,
                                    width: 66,
                                    height: 99,
                                    cornerRadius: 6
                                )
                                
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(book.title)
                                        .font(.system(.headline, design: .serif))
                                        .foregroundColor(BookStrideTheme.deepCharcoal)
                                        .lineLimit(2)
                                    
                                    if !book.author.isEmpty {
                                        Text(book.author)
                                            .font(.caption)
                                            .foregroundColor(BookStrideTheme.mutedSlate)
                                            .lineLimit(1)
                                    }
                                    
                                    ProgressView(value: book.progressFraction)
                                        .tint(BookStrideTheme.forestGreen)
                                        .frame(width: 140)
                                    
                                    Text(Formatters.formatPages(current: book.currentPage, total: book.totalPages))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(BookStrideTheme.mutedSlate)
                                }
                            }
                            .padding(14)
                            .BookStrideSurface(.standard, cornerRadius: 14)
                        }
                        .buttonStyle(TactileCardButtonStyle())
                        .bookStrideInteractiveHover(lift: -3)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }
    
    private var upNextQueueShelfSection: some View {
        let shelfBooks = currentlyReadingBooks.isEmpty
            ? Array(wantToReadQueueBooks.dropFirst().prefix(8))
            : Array(wantToReadQueueBooks.prefix(8))
        
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(
                title: "Up Next in Your Queue",
                subtitle: "Ready when you turn the final page"
            )
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(shelfBooks) { book in
                        NavigationLink {
                            BookDetailView(book: book)
                        } label: {
                            HStack(spacing: 14) {
                                BookCoverThumbnail(
                                    imageData: book.coverImageData,
                                    title: book.title,
                                    author: book.author,
                                    colorHex: book.coverColorHex,
                                    iconName: book.coverIcon,
                                    width: 60,
                                    height: 90,
                                    cornerRadius: 6
                                )
                                
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(book.title)
                                        .font(.system(.subheadline, design: .serif, weight: .bold))
                                        .foregroundColor(BookStrideTheme.deepCharcoal)
                                        .lineLimit(2)
                                    
                                    if !book.author.isEmpty {
                                        Text(book.author)
                                            .font(.caption)
                                            .foregroundColor(BookStrideTheme.mutedSlate)
                                            .lineLimit(1)
                                    }
                                    
                                    if let total = book.totalPages, total > 0 {
                                        Text("\(total) pages")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(BookStrideTheme.forestGreen)
                                    }
                                }
                                .frame(width: 135, alignment: .leading)
                            }
                            .padding(12)
                            .BookStrideSurface(.standard, cornerRadius: 14)
                        }
                        .buttonStyle(TactileCardButtonStyle())
                        .bookStrideInteractiveHover(lift: -3)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }
    
    private var recentSessionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeaderView(title: "Recent Sessions")
            
            VStack(spacing: 10) {
                ForEach(recentSessions) { session in
                    SessionRowView(session: session)
                }
            }
        }
    }
    
    private var motivationalCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "quote.opening")
                .font(.title2)
                .foregroundColor(BookStrideTheme.forestGreen.opacity(0.6))
            
            Text(motivationalQuotes[abs(Calendar.current.component(.day, from: Date())) % motivationalQuotes.count])
                .font(.system(.subheadline, design: .serif))
                .foregroundColor(BookStrideTheme.mutedSlate)
                .italic()
            
            Spacer()
        }
        .padding(18)
        .BookStrideSurface(.inset, cornerRadius: 14)
    }
    
    private var quickStartWelcomeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to BookStride")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("Track reading time, capture quotes, and build a calm daily habit—100% offline on your device.")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                
                Spacer()
                
                Button {
                    hasDismissedQuickStart = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss welcome card")
            }
            
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    quickStartAddButton
                    quickStartImportButton
                }
                VStack(spacing: 8) {
                    quickStartAddButton
                    quickStartImportButton
                }
            }
        }
        .padding(18)
        .BookStrideCardStyle()
    }
    
    private var quickStartAddButton: some View {
        Button {
            showingAddBookSheet = true
        } label: {
            Label("Add First Book", systemImage: "plus.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(BookStrideTheme.forestGreen)
                .cornerRadius(10)
        }
        .buttonStyle(.plain)
    }
    
    private var quickStartImportButton: some View {
        Button {
            showingImportPicker = true
        } label: {
            Label("Import EPUB / PDF", systemImage: "square.and.arrow.down")
                .font(.caption.weight(.medium))
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(BookStrideTheme.warmIvory)
                .cornerRadius(10)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(BookStrideTheme.borderLight, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Handlers
    
    private func canOpenBuiltInReader(for book: Book) -> Bool {
        book.sourceFormat == .pdf
            || book.sourceFormat == .epub
            || book.importedFileName != nil
            || BookFileBookmarkService.shared.hasDirectBookmark(for: book.id)
    }
    
    private func startNewSession(book: Book?, startPage: Int?) {
        let title = book?.title ?? "Reading Session"
        let author = book?.author ?? ""
        let color = book?.coverColorHex ?? "forest"
        let page = startPage ?? book?.currentPage
        let success = timerService.startSession(
            bookId: book?.id,
            bookTitle: title,
            bookAuthor: author,
            coverColorHex: color,
            startPage: page
        )
        if success {
            showingActiveSessionModal = true
        }
    }
    
    private func saveFinishedSession(endPage: Int?, notes: String?) {
        // Look up associated book before finishSession clears activeState, and fallback to snapshot.bookId
        let targetBook = allBooks.first(where: { $0.id == timerService.activeState?.bookId })
        guard let snapshot = timerService.finishSession(endPage: endPage, notes: notes) else { return }
        let sessionBook = targetBook ?? allBooks.first(where: { $0.id == snapshot.bookId })
        
        let session = ReadingSession(
            id: snapshot.id,
            book: sessionBook,
            startedAt: snapshot.startedAt,
            endedAt: snapshot.endedAt,
            status: .completed,
            accumulatedActiveSeconds: snapshot.accumulatedActiveSeconds,
            lastResumedAt: nil,
            lastPausedAt: nil,
            pausedDurationSeconds: snapshot.pausedDurationSeconds,
            startPage: snapshot.startPage,
            endPage: snapshot.endPage,
            notes: snapshot.notes
        )
        
        modelContext.insert(session)
        
        // Update book's current page if an ending page was recorded
        if let book = sessionBook, let end = snapshot.endPage, end > 0 {
            book.currentPage = end
            if let total = book.totalPages, end >= total {
                book.status = .finished
                if book.finishDate == nil {
                    book.finishDate = Date()
                }
            } else if book.status == .wantToRead {
                book.status = .currentlyReading
                if book.startDate == nil {
                    book.startDate = Date()
                }
            }
            book.updatedAt = Date()
        }
        
        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
        syncTodayProgress()
        SwiftDataBackupCoordinator.performAutoBackup(in: modelContext)
    }
    
    private func remoteBackupSyncBanner(notice: RemoteBackupNotice) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.title2)
                .foregroundColor(BookStrideTheme.forestGreen)
            
            VStack(alignment: .leading, spacing: 3) {
                Text("Newer backup from \(notice.sourceDeviceName)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                
                Text("\(notice.bookCount) books • \(notice.sessionCount) sessions • \(Formatters.formatDate(notice.exportedAt, style: .relative))")
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            Spacer()
            
            Button("Sync Now") {
                syncRemoteBackup(notice)
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(BookStrideTheme.forestGreen)
            .clipShape(Capsule())
            .buttonStyle(.plain)
            
            Button {
                sharedFolderService.markRemoteBackupHandled(notice)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss backup sync notice")
        }
        .padding(16)
        .BookStrideCardStyle(cornerRadius: 16)
    }
    
    private func syncRemoteBackup(_ notice: RemoteBackupNotice) {
        Task {
            do {
                let package = try await sharedFolderService.loadRemoteBackupPackageAsync(from: notice)
                let summary = try SwiftDataBackupCoordinator.mergeBackupPackage(
                    package,
                    into: modelContext,
                    respectUpdatedAt: true
                )
                sharedFolderService.markRemoteBackupHandled(notice)
                SwiftDataBackupCoordinator.performAutoBackup(in: modelContext)
                syncTodayProgress()
                milestoneBanner = (
                    title: "Synced from \(notice.sourceDeviceName)",
                    subtitle: summary.humanReadableDescription,
                    icon: "checkmark.icloud.fill"
                )
            } catch {
                importErrorMessage = error.localizedDescription
                showingImportErrorAlert = true
            }
        }
    }
}


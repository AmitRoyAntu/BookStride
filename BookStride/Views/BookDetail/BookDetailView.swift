//
//  BookDetailView.swift
//  BookStride
//
//  Comprehensive book detail screen for iPad with session history, stats, and journal entries.
//

import SwiftUI
import SwiftData
import Charts
import UniformTypeIdentifiers

public struct BookDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var timerService = ReadingTimerService.shared
    @ObservedObject private var fileBookmarkService = BookFileBookmarkService.shared
    
    @Bindable var book: Book
    @Query private var goals: [ReadingGoal]
    @Query private var allSessions: [ReadingSession]
    
    @AppStorage(Formatters.preferredDurationStyleKey) private var durationStyleRaw: String = "full"
    @State private var showingEditSheet: Bool = false
    @State private var showingProgressSheet: Bool = false
    @State private var showingAddJournalSheet: Bool = false
    @State private var defaultJournalType: JournalEntryType = .note
    @State private var showingActiveSession: Bool = false
    @State private var showingBookReader: Bool = false
    @State private var showingFileLinkPicker: Bool = false
    @State private var fileLinkErrorMessage: String? = nil
    @State private var showingFileLinkErrorAlert: Bool = false
    @State private var showingDeleteAlert: Bool = false
    @State private var showingConflictAlert: Bool = false
    @State private var showingAppleBooksLinkSheet: Bool = false
    @State private var editedAppleBooksURL: String = ""
    @State private var markdownExportURL: URL? = nil
    @State private var showingMarkdownShareSheet: Bool = false
    @State private var markdownExportMessage: String? = nil
    @State private var showingMarkdownExportAlert: Bool = false
    @State private var selectedActivityDate: Date? = nil
    
    public init(book: Book) {
        self.book = book
    }
    
    private var completedSessions: [ReadingSession] {
        book.sessions
            .filter { $0.status == .completed }
            .sorted { $0.startedAt > $1.startedAt }
    }
    
    private var totalSecondsRead: Int {
        completedSessions.reduce(0) { $0 + $1.activeDurationSeconds }
    }
    
    private var dailyGoalMinutes: Int {
        goals.first?.dailyMinutes ?? 30
    }
    
    private var bookForecast: ReadingForecast {
        book.forecast(dailyReadingMinutes: dailyGoalMinutes, fallbackSessions: allSessions)
    }
    
    private var estimatedCompletionString: String? {
        guard let date = bookForecast.estimatedCompletionDate else { return nil }
        return Formatters.formatDate(date, style: .mediumDate)
    }
    
    private var coverAccentColor: Color {
        BookStrideTheme.bookCoverColors[book.coverColorHex] ?? BookStrideTheme.forestGreen
    }
    
    private var selectedActivityPoint: DailyBookActivity? {
        guard let selected = selectedActivityDate else { return nil }
        return dailyActivityPoints.first {
            Calendar.current.isDate($0.date, inSameDayAs: selected)
        }
    }
    
    private struct DailyBookActivity: Identifiable {
        let id: Date
        let date: Date
        let minutes: Double
        let pages: Int
    }
    
    private var dailyActivityPoints: [DailyBookActivity] {
        let calendar = Calendar.current
        var dict: [Date: (seconds: Int, pages: Int)] = [:]
        for s in completedSessions {
            let activeSec = s.activeDurationSeconds
            guard activeSec > 0 else { continue }
            let end = s.endedAt ?? s.startedAt.addingTimeInterval(Double(activeSec))
            let allocations = DateUtilities.splitSessionAcrossDays(
                startedAt: s.startedAt,
                endedAt: end,
                activeSeconds: activeSec,
                calendar: calendar
            )
            let startDay = calendar.startOfDay(for: s.startedAt)
            let pages = (s.endPage ?? 0) > (s.startPage ?? 0) ? ((s.endPage ?? 0) - (s.startPage ?? 0)) : 0
            
            for alloc in allocations {
                let prev = dict[alloc.date] ?? (0, 0)
                let addPages = (alloc.date == startDay) ? pages : 0
                dict[alloc.date] = (prev.seconds + alloc.activeSeconds, prev.pages + addPages)
            }
        }
        return dict.keys.sorted().map { day in
            let val = dict[day]!
            return DailyBookActivity(
                id: day,
                date: day,
                minutes: Double(val.seconds) / 60.0,
                pages: val.pages
            )
        }
    }
    
    public var body: some View {
        GeometryReader { outerGeo in
            let isWideLayout = outerGeo.size.width >= 820
            
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    // 1. Cover-Lit Hero Book Banner
                    heroHeader(isWide: isWideLayout)
                    
                    // 2. Action Controls
                    actionControls
                    
                    // 3. Progress & Forecast + Book Analytics (Side-by-side on wide screens)
                    if isWideLayout {
                        HStack(alignment: .top, spacing: 22) {
                            progressAndInsightsSection
                                .frame(maxWidth: .infinity)
                            bookAnalyticsSection(isCompactGrid: true)
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        progressAndInsightsSection
                        bookAnalyticsSection(isCompactGrid: false)
                    }
                    
                    // 4. Interactive Reading Activity Over Time Chart
                    activityOverTimeSection
                    
                    // 5. Book Description
                    if let desc = book.bookDescription, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeaderView(title: "About the Book")
                            Text(desc)
                                .font(.body)
                                .foregroundColor(BookStrideTheme.deepCharcoal)
                                .lineSpacing(4)
                                .padding()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .BookStrideSurface(.standard, cornerRadius: 14)
                        }
                    }
                    
                    // 6. Notes, Quotes & Reflections for this Book
                    notesAndQuotesSection
                    
                    // 7. Session History for this Book
                    sessionsHistorySection
                }
                .padding(.horizontal, isWideLayout ? 32 : 20)
                .padding(.vertical, 24)
            }
        }
        .BookStrideBackground()
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showingEditSheet = true
                    } label: {
                        Label("Edit Book", systemImage: "pencil")
                    }
                    
                    if book.status != .finished {
                        Button {
                            markFinished()
                        } label: {
                            Label("Mark as Finished", systemImage: "checkmark.circle")
                        }
                    }
                    
                    if !book.journalEntries.isEmpty {
                        Button {
                            exportBookJournalToMarkdown()
                        } label: {
                            Label("Export Notes (Markdown)", systemImage: "doc.text")
                        }
                    }
                    
                    Button(role: .destructive) {
                        showingDeleteAlert = true
                    } label: {
                        Label("Delete Book", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                        .foregroundColor(BookStrideTheme.forestGreen)
                }
            }
        }
        .sheet(isPresented: $showingEditSheet) {
            AddEditBookSheet(bookToEdit: book)
        }
        .sheet(isPresented: $showingProgressSheet) {
            UpdateProgressSheet(book: book)
        }
        .sheet(isPresented: $showingAddJournalSheet) {
            AddEditJournalEntrySheet(associatedBook: book, defaultEntryType: defaultJournalType)
        }
        .sheet(isPresented: $showingActiveSession) {
            ActiveSessionView(
                timerService: timerService,
                associatedBook: book,
                onFinish: { endPage, notes in
                    saveFinishedSession(endPage: endPage, notes: notes)
                }
            )
        }
        .sheet(isPresented: $showingAppleBooksLinkSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Apple Books URL or Scheme")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                        
                        TextField("https://books.apple.com/... or ibooks://", text: $editedAppleBooksURL)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "info.circle")
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .font(.body)
                        
                        Text("Enter a valid Apple Books Store URL or ibooks:// scheme. BookStride tracks your reading sessions, journal notes, and progress independently on your device.")
                            .font(.caption)
                            .foregroundColor(BookStrideTheme.mutedSlate)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BookStrideTheme.forestGreen.opacity(0.08))
                    .cornerRadius(8)
                    
                    Spacer()
                }
                .padding(24)
                .background(BookStrideTheme.warmIvory)
                .navigationTitle(book.hasAppleBooksLink ? "Edit Apple Books Link" : "Link Apple Books")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            showingAppleBooksLinkSheet = false
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let trimmed = editedAppleBooksURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            book.appleBooksURL = trimmed.isEmpty ? nil : trimmed
                            try? modelContext.save()
                            showingAppleBooksLinkSheet = false
                        }
                        .fontWeight(.semibold)
                        .foregroundColor(BookStrideTheme.forestGreen)
                    }
                }
                .frame(minWidth: 460, idealWidth: 500, minHeight: 230, idealHeight: 270)
            }
        }
        .alert("Session in Progress", isPresented: $showingConflictAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A reading session is already active for \"\(timerService.activeState?.bookTitle ?? "another book")\". Please pause or finish that session before starting a new one.")
        }
        .confirmationDialog("Delete Book?", isPresented: $showingDeleteAlert, titleVisibility: .visible) {
            Button("Delete \"\(book.title)\"", role: .destructive) {
                modelContext.delete(book)
                try? modelContext.save()
                IncomingShareProcessor.refreshBookCache(in: modelContext)
                IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deleting this book will remove its reading sessions. Your journal notes, quotes, and reflections will be safely preserved in your Reading Journal.")
        }
        #if canImport(UIKit)
        .sheet(isPresented: $showingMarkdownShareSheet) {
            if let url = markdownExportURL {
                ActivityViewSheet(activityItems: [url])
            }
        }
        #endif
        .alert("Export Notes", isPresented: $showingMarkdownExportAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(markdownExportMessage ?? "")
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showingBookReader) {
            BookReaderContainerView(book: book)
        }
        #else
        .sheet(isPresented: $showingBookReader) {
            BookReaderContainerView(book: book)
        }
        #endif
        .fileImporter(
            isPresented: $showingFileLinkPicker,
            allowedContentTypes: [.pdf, .epub],
            allowsMultipleSelection: false
        ) { result in
            handleFileAttachmentSelection(result)
        }
        .alert("Link File Failed", isPresented: $showingFileLinkErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fileLinkErrorMessage ?? "Could not link PDF/EPUB file.")
        }
    }
    
    // MARK: - Subviews
    
    private func heroHeader(isWide: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 28) {
                heroCoverArtwork(width: LayoutConstants.bookDetailCoverWidth, height: LayoutConstants.bookDetailCoverHeight)
                heroDetailsColumn
            }
            
            VStack(alignment: .leading, spacing: 20) {
                heroCoverArtwork(width: 170, height: 255)
                    .frame(maxWidth: .infinity, alignment: .center)
                heroDetailsColumn
            }
        }
        .padding(isWide ? 26 : 20)
        .background(alignment: .topLeading) {
            RadialGradient(
                colors: [coverAccentColor.opacity(0.16), Color.clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 420
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .BookStrideSurface(.hero, cornerRadius: 20)
    }
    
    private func heroCoverArtwork(width: CGFloat, height: CGFloat) -> some View {
        BookCoverThumbnail(
            imageData: book.coverImageData,
            title: book.title,
            author: book.author,
            colorHex: book.coverColorHex,
            iconName: book.coverIcon,
            width: width,
            height: height,
            cornerRadius: 12
        )
        .shadow(color: coverAccentColor.opacity(0.28), radius: 14, x: 0, y: 6)
    }
    
    private var heroDetailsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Status pill & 1-tap Interactive Star Rating
            HStack {
                Label(book.status.rawValue, systemImage: book.status.iconName)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(BookStrideTheme.forestGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(BookStrideTheme.forestGreen.opacity(0.12))
                    .clipShape(Capsule())
                
                Spacer()
                
                interactiveStarRating
            }
            
            Text(book.title)
                .font(.system(.largeTitle, design: .serif, weight: .bold))
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .lineLimit(3)
            
            if !book.author.isEmpty {
                Text("by \(book.author)")
                    .font(.title3.weight(.medium))
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            if !book.tags.isEmpty || bookForecast.compactTimeLeftBadge != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if let etaBadge = bookForecast.compactTimeLeftBadge {
                            Label(etaBadge, systemImage: "hourglass")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(BookStrideTheme.forestGreen)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(BookStrideTheme.forestGreen.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        
                        ForEach(book.tags) { tag in
                            Label(tag.rawValue, systemImage: tag.iconName)
                                .font(.caption.weight(.medium))
                                .foregroundColor(BookStrideTheme.mutedSlate)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .BookStrideSurface(.inset, cornerRadius: 12)
                        }
                    }
                }
            }
            
            Spacer(minLength: 4)
            
            // Key metrics inset strip (no nested outer shadow box)
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reading Time")
                        .font(.caption2)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                    Text(Formatters.formatPreferredDuration(seconds: totalSecondsRead, overrideRawStyle: durationStyleRaw))
                        .font(.headline.weight(.bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .bookStrideNumericTransition(value: totalSecondsRead)
                }
                
                Divider().frame(height: 28)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sessions")
                        .font(.caption2)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                    Text("\(completedSessions.count)")
                        .font(.headline.weight(.bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .bookStrideNumericTransition(value: completedSessions.count)
                }
                
                if let firstDate = book.firstReadingDate {
                    Divider().frame(height: 28)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Started")
                            .font(.caption2)
                            .foregroundColor(BookStrideTheme.mutedSlate)
                        Text(Formatters.formatDate(firstDate, style: .shortDate))
                            .font(.headline.weight(.bold))
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                    }
                }
                
                Spacer(minLength: 0)
            }
            .padding(14)
            .BookStrideSurface(.inset, cornerRadius: 12)
        }
    }
    
    private var interactiveStarRating: some View {
        let current = book.rating ?? 0
        return HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    withAnimation(BookStrideMotion.bouncy) {
                        book.rating = (current == star) ? nil : star
                        book.updatedAt = Date()
                        try? modelContext.save()
                    }
                    #if canImport(UIKit) && !targetEnvironment(macCatalyst)
                    let generator = UIImpactFeedbackGenerator(style: .light)
                    generator.impactOccurred()
                    #endif
                } label: {
                    Image(systemName: star <= current ? "star.fill" : "star")
                        .font(.subheadline)
                        .foregroundColor(star <= current ? BookStrideTheme.streakAmber : BookStrideTheme.mutedSlate.opacity(0.45))
                        .scaleEffect(star == current ? 1.12 : 1.0)
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.85))
                .accessibilityLabel("Rate \(star) \(star == 1 ? "star" : "stars")")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .BookStrideSurface(.inset, cornerRadius: 14)
        .help("Tap a star to rate this book")
    }
    
    private var isReaderAvailableForBook: Bool {
        book.sourceFormat == .pdf
            || book.sourceFormat == .epub
            || book.importedFileName != nil
            || fileBookmarkService.hasDirectBookmark(for: book.id)
    }

    private func handleFileAttachmentSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let metadata = try BookImportService.extractMetadata(from: url)
                if let bookmark = metadata.sourceBookmarkData {
                    fileBookmarkService.saveBookmarkData(bookmark, for: book.id)
                } else {
                    try fileBookmarkService.saveFileURL(url, for: book.id)
                }
                book.importedFileName = metadata.fileName
                book.sourceFormat = metadata.format
                book.coverIcon = metadata.format.iconName
                if book.totalPages == nil, let pages = metadata.totalPages, pages > 0 {
                    book.totalPages = pages
                }
                if book.coverImageData == nil, let cover = metadata.coverImageData {
                    book.coverImageData = cover
                }
                book.updatedAt = Date()
                try? modelContext.save()
                IncomingShareProcessor.refreshBookCache(in: modelContext)
                showingBookReader = true
            } catch {
                fileLinkErrorMessage = error.localizedDescription
                showingFileLinkErrorAlert = true
            }
        case .failure(let error):
            fileLinkErrorMessage = error.localizedDescription
            showingFileLinkErrorAlert = true
        }
    }

    private var actionControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                if isReaderAvailableForBook {
                    Button {
                        showingBookReader = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "book.pages.fill")
                            Text(book.sourceFormat == .manual ? "Read Book" : "Read \(book.sourceFormat.displayName)")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(BookStrideTheme.forestGreen)
                        .cornerRadius(12)
                        .shadow(color: BookStrideTheme.forestGreen.opacity(0.24), radius: 6, x: 0, y: 3)
                    }
                    .buttonStyle(TactileCardButtonStyle())
                    .bookStrideInteractiveHover(lift: -2)
                    .fixedSize(horizontal: true, vertical: false)

                    Button {
                        if timerService.activeState?.bookId == book.id {
                            showingActiveSession = true
                        } else {
                            let success = timerService.startSession(
                                bookId: book.id,
                                bookTitle: book.title,
                                bookAuthor: book.author,
                                coverColorHex: book.coverColorHex,
                                startPage: book.currentPage
                            )
                            if success {
                                showingActiveSession = true
                            } else {
                                showingConflictAlert = true
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: timerService.activeState?.bookId == book.id ? "hourglass" : "stopwatch")
                            Text(timerService.activeState?.bookId == book.id ? "Active Timer" : "Timer Only")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .font(.callout.weight(.medium))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .BookStrideSurface(.standard, cornerRadius: 12)
                    }
                    .buttonStyle(TactileCardButtonStyle())
                    .bookStrideInteractiveHover(lift: -2)
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    // Start Reading Button
                    Button {
                        if timerService.activeState?.bookId == book.id {
                            showingActiveSession = true
                        } else {
                            let success = timerService.startSession(
                                bookId: book.id,
                                bookTitle: book.title,
                                bookAuthor: book.author,
                                coverColorHex: book.coverColorHex,
                                startPage: book.currentPage
                            )
                            if success {
                                showingActiveSession = true
                            } else {
                                showingConflictAlert = true
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: timerService.activeState?.bookId == book.id ? "hourglass" : "play.circle.fill")
                            Text(timerService.activeState?.bookId == book.id ? "View Active Session" : "Start Reading")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(BookStrideTheme.forestGreen)
                        .cornerRadius(12)
                        .shadow(color: BookStrideTheme.forestGreen.opacity(0.24), radius: 6, x: 0, y: 3)
                    }
                    .buttonStyle(TactileCardButtonStyle())
                    .bookStrideInteractiveHover(lift: -2)
                    .fixedSize(horizontal: true, vertical: false)

                    Button {
                        showingFileLinkPicker = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.badge.plus")
                            Text("Link PDF/EPUB")
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .font(.callout.weight(.medium))
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .BookStrideSurface(.standard, cornerRadius: 12)
                    }
                    .buttonStyle(TactileCardButtonStyle())
                    .bookStrideInteractiveHover(lift: -2)
                    .fixedSize(horizontal: true, vertical: false)
                }
                
                // Update Page Button
                Button {
                    showingProgressSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bookmark")
                        Text("Update Page")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .font(.callout.weight(.medium))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .BookStrideSurface(.standard, cornerRadius: 12)
                }
                .buttonStyle(TactileCardButtonStyle())
                .bookStrideInteractiveHover(lift: -2)
                .fixedSize(horizontal: true, vertical: false)
                
                // Apple Books Action Menu
                Menu {
                    if book.hasAppleBooksLink {
                        Button {
                            AppleBooksService.openBook(urlString: book.appleBooksURL, fallbackToApp: true)
                        } label: {
                            Label("Open in Apple Books", systemImage: "arrow.up.forward.app")
                        }
                        
                        Button {
                            editedAppleBooksURL = book.appleBooksURL ?? ""
                            showingAppleBooksLinkSheet = true
                        } label: {
                            Label("Edit Apple Books Link", systemImage: "link.badge.plus")
                        }
                        
                        Button(role: .destructive) {
                            book.appleBooksURL = nil
                            try? modelContext.save()
                        } label: {
                            Label("Remove Link", systemImage: "link.slash")
                        }
                    } else {
                        Button {
                            AppleBooksService.openAppleBooks()
                        } label: {
                            Label("Open Apple Books App", systemImage: "book.pages")
                        }
                        
                        if let searchURL = AppleBooksService.searchStoreURL(title: book.title, author: book.author) {
                            Link(destination: searchURL) {
                                Label("Search in Apple Books", systemImage: "magnifyingglass")
                            }
                        }
                        
                        Button {
                            editedAppleBooksURL = ""
                            showingAppleBooksLinkSheet = true
                        } label: {
                            Label("Add Apple Books Link…", systemImage: "link.badge.plus")
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: book.hasAppleBooksLink ? "arrow.up.forward.app.fill" : "book.pages")
                        Text("Apple Books")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.callout.weight(.medium))
                    .foregroundColor(BookStrideTheme.forestGreen)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .BookStrideSurface(.standard, cornerRadius: 12)
                }
                .fixedSize(horizontal: true, vertical: false)
                
                // Add Entry Menu (Note, Quote, Reflection, Takeaway)
                Menu {
                    Button {
                        defaultJournalType = .note
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Note", systemImage: "note.text")
                    }
                    
                    Button {
                        defaultJournalType = .quote
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Quote", systemImage: "quote.opening")
                    }
                    
                    Button {
                        defaultJournalType = .reflection
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Reflection", systemImage: "sparkles")
                    }
                    
                    Button {
                        defaultJournalType = .keyTakeaway
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Key Takeaway", systemImage: "lightbulb")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.pencil")
                        Text("Add Journal Entry")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .font(.callout.weight(.medium))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .BookStrideSurface(.standard, cornerRadius: 12)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
    
    private var progressAndInsightsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(title: "Reading Progress")
            
            VStack(spacing: 16) {
                // Sleek Rounded Cover-Tinted Progress Ribbon
                VStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(BookStrideTheme.insetSurface)
                                .frame(height: 8)
                            
                            Capsule()
                                .fill(book.status == .finished ? BookStrideTheme.forestGreen : coverAccentColor)
                                .frame(
                                    width: max(book.progressFraction > 0 ? 10 : 0, geo.size.width * CGFloat(book.progressFraction)),
                                    height: 8
                                )
                                .animation(BookStrideMotion.gentle, value: book.progressFraction)
                        }
                    }
                    .frame(height: 8)
                    
                    HStack {
                        Text(Formatters.formatPages(current: book.currentPage, total: book.totalPages))
                            .font(.subheadline.monospacedDigit())
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                        Spacer()
                        Text(Formatters.formatPercentage(book.progressFraction))
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .bookStrideNumericTransition(value: book.progressFraction)
                    }
                }
                
                Divider()
                
                // Estimated Completion Forecast Inset Card
                let forecast = bookForecast
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: forecast.status == .completed ? "checkmark.circle.fill" : "calendar.badge.clock")
                        .font(.title2)
                        .foregroundColor(BookStrideTheme.forestGreen)
                    
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Reading Forecast")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(BookStrideTheme.mutedSlate)
                            
                            if forecast.status == .accurate {
                                Text("Approximate")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(BookStrideTheme.forestGreen)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BookStrideTheme.forestGreen.opacity(0.12))
                                    .cornerRadius(6)
                            }
                        }
                        
                        if let est = forecast.estimatedCompletionDate {
                            Text(Formatters.formatDate(est, style: .mediumDate))
                                .font(.headline.weight(.bold))
                                .foregroundColor(BookStrideTheme.deepCharcoal)
                            
                            Text(forecast.explanation)
                                .font(.caption)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        } else {
                            Text(forecast.explanation)
                                .font(.subheadline)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                    }
                    Spacer()
                }
                .padding(14)
                .BookStrideSurface(.inset, cornerRadius: 12)
            }
            .padding(20)
            .BookStrideSurface(.standard, cornerRadius: 16)
        }
    }
    
    private func bookAnalyticsSection(isCompactGrid: Bool) -> some View {
        let columns = isCompactGrid
            ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
            : [GridItem(.adaptive(minimum: 175, maximum: 240), spacing: 12)]
        
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(title: "Book Analytics")
            
            LazyVGrid(columns: columns, spacing: 12) {
                MetricCard(
                    title: "Reading Time",
                    value: Formatters.formatPreferredDuration(seconds: book.totalActiveReadingSeconds, overrideRawStyle: durationStyleRaw),
                    subtitle: "Across \(completedSessions.count) sessions",
                    iconName: "clock.fill",
                    accentColor: coverAccentColor,
                    surfaceTier: .inset
                )
                
                MetricCard(
                    title: "Pages Read",
                    value: "\(book.totalRecordedPagesRead)",
                    subtitle: "Logged in sessions",
                    iconName: "book.pages",
                    accentColor: BookStrideTheme.forestGreen,
                    surfaceTier: .inset
                )
                
                MetricCard(
                    title: "Avg Session",
                    value: Formatters.formatPreferredDuration(seconds: book.averageSessionDurationSeconds, overrideRawStyle: durationStyleRaw),
                    subtitle: "Active per session",
                    iconName: "timer",
                    accentColor: BookStrideTheme.forestGreenLight,
                    surfaceTier: .inset
                )
                
                MetricCard(
                    title: "Reading Speed",
                    value: speedDisplayString,
                    subtitle: speedSubtitleString,
                    iconName: "gauge.with.needle",
                    accentColor: BookStrideTheme.streakAmber,
                    surfaceTier: .inset
                )
                
                MetricCard(
                    title: "Started",
                    value: book.firstReadingDate.map { Formatters.formatDate($0, style: .shortDate) } ?? "—",
                    subtitle: "First session",
                    iconName: "calendar",
                    accentColor: BookStrideTheme.forestGreen,
                    surfaceTier: .inset
                )
                
                MetricCard(
                    title: "Last Read",
                    value: book.lastReadingDate.map { Formatters.formatDate($0, style: .shortDate) } ?? "—",
                    subtitle: "Most recent session",
                    iconName: "calendar.badge.clock",
                    accentColor: BookStrideTheme.forestGreen,
                    surfaceTier: .inset
                )
            }
        }
    }
    
    private var speedDisplayString: String {
        if let speed = book.readingSpeedPagesPerHour() {
            return String(format: "%.1f p/h", speed)
        }
        return "—"
    }
    
    private var speedSubtitleString: String {
        if book.readingSpeedPagesPerHour() != nil {
            return "Pages read per hour"
        }
        return "Need ≥5 pgs logged"
    }
    
    private var activityOverTimeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(title: "Reading Activity Over Time")
            
            if dailyActivityPoints.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.title2)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                    Text("No session activity recorded yet")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("Start a reading session to see your progress chart over time.")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .BookStrideCardStyle()
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Minutes Read Per Day")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(BookStrideTheme.deepCharcoal)
                            Text("Tap or scrub any bar to inspect details")
                                .font(.caption2)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                        Spacer()
                        if let active = selectedActivityPoint {
                            Text("\(Formatters.formatDate(active.date, style: .shortDate)) • \(Int(active.minutes.rounded()))m • \(active.pages) p.")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundColor(BookStrideTheme.forestGreen)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .BookStrideSurface(.inset, cornerRadius: 10)
                        } else {
                            Text("\(dailyActivityPoints.count) active days")
                                .font(.caption)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                    }
                    
                    Chart {
                        if let selected = selectedActivityPoint {
                            RuleMark(x: .value("Selected", selected.date, unit: .day))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                                .foregroundStyle(BookStrideTheme.streakAmber.opacity(0.7))
                        }
                        
                        ForEach(dailyActivityPoints) { item in
                            let isSelected = selectedActivityPoint?.id == item.id
                            BarMark(
                                x: .value("Date", item.date, unit: .day),
                                y: .value("Minutes", item.minutes)
                            )
                            .foregroundStyle(
                                isSelected
                                ? BookStrideTheme.streakAmber.gradient
                                : coverAccentColor.gradient
                            )
                            .opacity(selectedActivityPoint == nil || isSelected ? 1.0 : 0.45)
                            .cornerRadius(5)
                        }
                    }
                    .chartXSelection(value: $selectedActivityDate)
                    .chartXAxis {
                        AxisMarks(values: .automatic) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))
                            AxisTick()
                            AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                                .font(.caption2)
                        }
                    }
                    .chartYAxis {
                        AxisMarks { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))
                            AxisTick()
                            AxisValueLabel {
                                if let mins = value.as(Double.self) {
                                    Text("\(Int(mins))m")
                                        .font(.caption2)
                                }
                            }
                        }
                    }
                    .frame(height: 180)
                }
                .padding(20)
                .BookStrideCardStyle()
            }
        }
    }
    
    private var notesAndQuotesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(title: "Journal & Quotes (\(book.journalEntries.count))") {
                Menu {
                    Button {
                        defaultJournalType = .note
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Note", systemImage: "note.text")
                    }
                    
                    Button {
                        defaultJournalType = .quote
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Quote", systemImage: "quote.opening")
                    }
                    
                    Button {
                        defaultJournalType = .reflection
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Reflection", systemImage: "sparkles")
                    }
                    
                    Button {
                        defaultJournalType = .keyTakeaway
                        showingAddJournalSheet = true
                    } label: {
                        Label("Add Key Takeaway", systemImage: "lightbulb")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("Add")
                    }
                    .font(.callout.weight(.medium))
                    .foregroundColor(BookStrideTheme.forestGreen)
                }
            }
            
            if book.journalEntries.isEmpty {
                Text("No notes, quotes, or reflections recorded for this book yet.")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .BookStrideCardStyle()
            } else {
                VStack(spacing: 12) {
                    ForEach(book.journalEntries.sorted { $0.createdAt > $1.createdAt }) { entry in
                        NavigationLink {
                            JournalDetailView(entry: entry)
                        } label: {
                            JournalCardView(entry: entry, onDelete: {
                                modelContext.delete(entry)
                                try? modelContext.save()
                            })
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
    
    private var sessionsHistorySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeaderView(title: "Reading History (\(completedSessions.count))")
            
            if completedSessions.isEmpty {
                Text("No reading sessions logged yet.")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .BookStrideCardStyle()
            } else {
                VStack(spacing: 10) {
                    ForEach(completedSessions) { session in
                        SessionRowView(session: session)
                    }
                }
            }
        }
    }
    
    private func markFinished() {
        book.status = .finished
        book.finishDate = Date()
        if let total = book.totalPages {
            book.currentPage = total
        }
        book.updatedAt = Date()
        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
    }
    
    private func saveFinishedSession(endPage: Int?, notes: String?) {
        guard let snapshot = timerService.finishSession(endPage: endPage, notes: notes) else { return }
        
        let session = ReadingSession(
            id: snapshot.id,
            book: book,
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
        
        if let end = snapshot.endPage, end > 0 {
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
        IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
    }
    
    private func exportBookJournalToMarkdown() {
        let entryDTOs = book.journalEntries.map {
            JournalEntryDTO(
                id: $0.id,
                bookId: book.id,
                content: $0.content,
                entryType: $0.entryTypeRawValue,
                pageNumber: $0.pageNumber,
                isFavorite: $0.isFavorite,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt
            )
        }
        let markdown = DataExportService.exportJournalToMarkdown(
            entries: entryDTOs,
            bookTitles: [book.id: (book.title, book.author)],
            heading: book.title
        )
        do {
            let fileURL = try DataExportService.writeMarkdownExportFile(content: markdown, filenameBase: book.title)
            #if canImport(UIKit)
            self.markdownExportURL = fileURL
            self.showingMarkdownShareSheet = true
            #elseif canImport(AppKit)
            MacFileExportPresenter.saveFiles([fileURL]) { saved in
                if saved {
                    markdownExportMessage = "Exported notes for \"\(book.title)\" successfully."
                    showingMarkdownExportAlert = true
                }
            }
            #endif
        } catch {
            markdownExportMessage = "Failed to export notes: \(error.localizedDescription)"
            showingMarkdownExportAlert = true
        }
    }
}


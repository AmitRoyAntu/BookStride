//
//  JournalView.swift
//  BookStride
//
//  Reading journal screen for reflections, notes, and favorite quotes.
//

import SwiftUI
import SwiftData

public enum JournalFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case favorites = "Favorites"
    case notes = "Notes"
    case quotes = "Quotes"
    case takeaways = "Takeaways"
    case reflections = "Reflections"
    
    public var id: String { rawValue }
}

public enum JournalDateScope: String, CaseIterable, Identifiable {
    case allTime = "All Time"
    case thisMonth = "This Month"
    case thisYear = "This Year"
    
    public var id: String { rawValue }
}

public enum JournalLayoutMode: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case stream = "Stream"
    
    public var id: String { rawValue }
}

public struct JournalView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \JournalEntry.createdAt, order: .reverse)
    private var allEntries: [JournalEntry]
    @Query(sort: \Book.title)
    private var allBooks: [Book]
    
    @AppStorage("BookStride_journalLayoutMode") private var layoutMode: JournalLayoutMode = .grid
    @State private var selectedFilter: JournalFilter = .all
    @State private var selectedBookId: UUID? = nil
    @State private var selectedDateScope: JournalDateScope = .allTime
    @State private var sortAscending: Bool = false
    @State private var searchText: String = ""
    @State private var showingAddSheet: Bool = false
    @State private var showingScanQuoteSheet: Bool = false
    @State private var markdownExportURL: URL? = nil
    @State private var showingExportShareSheet: Bool = false
    @State private var exportNoticeMessage: String? = nil
    @State private var showingExportNotice: Bool = false
    
    @Namespace private var layoutSwitcherNamespace
    
    public init() {}
    
    private var selectedBookTitle: String {
        if let id = selectedBookId, let book = allBooks.first(where: { $0.id == id }) {
            return book.title
        }
        return "All Books"
    }
    
    private var filteredEntries: [JournalEntry] {
        var list = allEntries
        
        switch selectedFilter {
        case .all:
            break
        case .favorites:
            list = list.filter { $0.isFavorite }
        case .notes:
            list = list.filter { $0.entryType == .note }
        case .quotes:
            list = list.filter { $0.entryType == .quote }
        case .takeaways:
            list = list.filter { $0.entryType == .keyTakeaway }
        case .reflections:
            list = list.filter { $0.entryType == .reflection }
        }
        
        if let bookId = selectedBookId {
            list = list.filter { $0.book?.id == bookId }
        }
        
        let cal = Calendar.current
        let now = Date()
        switch selectedDateScope {
        case .allTime:
            break
        case .thisMonth:
            list = list.filter { cal.isDate($0.createdAt, equalTo: now, toGranularity: .month) }
        case .thisYear:
            list = list.filter { cal.isDate($0.createdAt, equalTo: now, toGranularity: .year) }
        }
        
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            list = list.filter {
                $0.content.lowercased().contains(query) ||
                ($0.book?.title.lowercased().contains(query) ?? false)
            }
        }
        
        if sortAscending {
            list = list.sorted { $0.createdAt < $1.createdAt }
        } else {
            list = list.sorted { $0.createdAt > $1.createdAt }
        }
        
        return list
    }
    
    private var spotlightQuote: JournalEntry? {
        guard searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              selectedBookId == nil,
              selectedFilter == .all || selectedFilter == .favorites || selectedFilter == .quotes else {
            return nil
        }
        return allEntries.first { $0.entryType == .quote && $0.isFavorite }
            ?? allEntries.first { $0.entryType == .quote }
    }
    
    private func entryCount(for filter: JournalFilter) -> Int {
        switch filter {
        case .all: return allEntries.count
        case .favorites: return allEntries.filter { $0.isFavorite }.count
        case .notes: return allEntries.filter { $0.entryType == .note }.count
        case .quotes: return allEntries.filter { $0.entryType == .quote }.count
        case .takeaways: return allEntries.filter { $0.entryType == .keyTakeaway }.count
        case .reflections: return allEntries.filter { $0.entryType == .reflection }.count
        }
    }
    
    private func filterIcon(for filter: JournalFilter) -> String? {
        switch filter {
        case .all: return nil
        case .favorites: return "star.fill"
        case .notes: return "note.text"
        case .quotes: return "quote.opening"
        case .takeaways: return "lightbulb"
        case .reflections: return "sparkles"
        }
    }
    
    public var body: some View {
        GeometryReader { outerGeo in
            let useEditorialGrid = (layoutMode == .grid && outerGeo.size.width >= 760)
            
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Filter bar: Sliding Type tabs & Dropdown menus + Layout Switcher
                    HStack(alignment: .center, spacing: 10) {
                        AnimatedSegmentedPillBar(
                            items: JournalFilter.allCases,
                            selection: $selectedFilter,
                            title: { $0.rawValue },
                            iconName: { filterIcon(for: $0) },
                            badgeCount: { entryCount(for: $0) },
                            compact: true
                        )
                        
                        Spacer(minLength: 4)
                        
                        // Book Filter Menu
                        Menu {
                            Button {
                                selectedBookId = nil
                            } label: {
                                if selectedBookId == nil {
                                    Label("All Books", systemImage: "checkmark")
                                } else {
                                    Text("All Books")
                                }
                            }
                            
                            if !allBooks.isEmpty {
                                Divider()
                                ForEach(allBooks) { book in
                                    Button {
                                        selectedBookId = book.id
                                    } label: {
                                        if selectedBookId == book.id {
                                            Label(book.title, systemImage: "checkmark")
                                        } else {
                                            Text(book.title)
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: selectedBookId == nil ? "books.vertical" : "book.fill")
                                    .font(.caption)
                                    .foregroundColor(selectedBookId != nil ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                                
                                Text(selectedBookTitle)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                    .foregroundColor(selectedBookId != nil ? BookStrideTheme.forestGreen : BookStrideTheme.deepCharcoal)
                                
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                                    .foregroundColor(BookStrideTheme.mutedSlate)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .BookStrideSurface(.standard, cornerRadius: 20)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        
                        // Date & Sort Filter Menu
                        Menu {
                            Section("Date Period") {
                                ForEach(JournalDateScope.allCases) { scope in
                                    Button {
                                        selectedDateScope = scope
                                    } label: {
                                        if selectedDateScope == scope {
                                            Label(scope.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(scope.rawValue)
                                        }
                                    }
                                }
                            }
                            
                            Section("Sort Order") {
                                Button {
                                    sortAscending = false
                                } label: {
                                    if !sortAscending {
                                        Label("Newest First", systemImage: "checkmark")
                                    } else {
                                        Text("Newest First")
                                    }
                                }
                                
                                Button {
                                    sortAscending = true
                                } label: {
                                    if sortAscending {
                                        Label("Oldest First", systemImage: "checkmark")
                                    } else {
                                        Text("Oldest First")
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: selectedDateScope == .allTime ? "calendar" : "calendar.badge.clock")
                                    .font(.caption)
                                    .foregroundColor(selectedDateScope != .allTime ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                                Text(selectedDateScope == .allTime ? (sortAscending ? "Oldest" : "Date") : selectedDateScope.rawValue)
                                    .font(.callout.weight(.medium))
                                    .foregroundColor(selectedDateScope != .allTime ? BookStrideTheme.forestGreen : BookStrideTheme.deepCharcoal)
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                                    .foregroundColor(BookStrideTheme.mutedSlate)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .BookStrideSurface(.standard, cornerRadius: 20)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        
                        if outerGeo.size.width >= 760 {
                            journalLayoutSwitcher
                        }
                    }
                    .padding(.horizontal, 24)
                    
                    // Featured Quote Spotlight
                    if let spotlight = spotlightQuote {
                        featuredQuoteSpotlightCard(for: spotlight)
                            .padding(.horizontal, 24)
                    }
                    
                    // Content
                    if allEntries.isEmpty {
                        VStack {
                            Spacer(minLength: 40)
                            EmptyStateCard(
                                iconName: "quote.opening",
                                title: "Reading Journal is Empty",
                                message: "Capture resonant quotes, passages, key takeaways, and personal reflections while reading.",
                                buttonTitle: "Write First Note",
                                action: { showingAddSheet = true }
                            )
                            .padding(.horizontal, 24)
                            Spacer(minLength: 40)
                        }
                    } else if filteredEntries.isEmpty {
                        EmptyStateCard(
                            iconName: "magnifyingglass",
                            title: "No Matching Entries",
                            message: "No journal entries matched your current filter or search criteria.",
                            buttonTitle: (selectedBookId != nil || selectedFilter != .all || selectedDateScope != .allTime || !searchText.isEmpty) ? "Clear Filters" : nil,
                            action: {
                                withAnimation(BookStrideMotion.snappy) {
                                    selectedFilter = .all
                                    selectedBookId = nil
                                    selectedDateScope = .allTime
                                    sortAscending = false
                                    searchText = ""
                                }
                            }
                        )
                        .padding(.horizontal, 24)
                    } else if useEditorialGrid {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 340, maximum: 560), spacing: 16, alignment: .top)],
                            spacing: 16
                        ) {
                            ForEach(filteredEntries) { entry in
                                NavigationLink {
                                    JournalDetailView(entry: entry)
                                } label: {
                                    JournalCardView(entry: entry, onDelete: {
                                        modelContext.delete(entry)
                                        try? modelContext.save()
                                    })
                                    .frame(maxHeight: .infinity, alignment: .top)
                                }
                                .buttonStyle(TactileCardButtonStyle())
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 32)
                    } else {
                        LazyVStack(spacing: 14) {
                            ForEach(filteredEntries) { entry in
                                NavigationLink {
                                    JournalDetailView(entry: entry)
                                } label: {
                                    JournalCardView(entry: entry, onDelete: {
                                        modelContext.delete(entry)
                                        try? modelContext.save()
                                    })
                                }
                                .buttonStyle(TactileCardButtonStyle())
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 32)
                    }
                }
                .frame(minWidth: outerGeo.size.width)
                .padding(.top, 16)
            }
        }
        .BookStrideBackground()
        .navigationTitle("Reading Journal")
        .animation(BookStrideMotion.snappy, value: selectedFilter)
        .animation(BookStrideMotion.snappy, value: layoutMode)
        .searchable(text: $searchText, prompt: "Search notes, quotes, or books")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 12) {
                    if !filteredEntries.isEmpty {
                        Button {
                            exportFilteredMarkdown()
                        } label: {
                            Label("Export Markdown", systemImage: "doc.text")
                                .foregroundColor(BookStrideTheme.forestGreen)
                        }
                        .help("Export visible journal entries to Markdown (.md)")
                    }
                    
                    Button {
                        showingScanQuoteSheet = true
                    } label: {
                        Label("Scan Quote", systemImage: "camera.viewfinder")
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                    
                    Button {
                        showingAddSheet = true
                    } label: {
                        Label("Add Entry", systemImage: "plus")
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddEditJournalEntrySheet()
        }
        .sheet(isPresented: $showingScanQuoteSheet) {
            ScanQuoteSheet()
        }
        #if canImport(UIKit)
        .sheet(isPresented: $showingExportShareSheet) {
            if let url = markdownExportURL {
                ActivityViewSheet(activityItems: [url])
            }
        }
        #endif
        .alert("Journal Export", isPresented: $showingExportNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportNoticeMessage ?? "")
        }
    }
    
    private var journalLayoutSwitcher: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(BookStrideMotion.snappy) {
                    layoutMode = .grid
                }
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(layoutMode == .grid ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background {
                        if layoutMode == .grid {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(BookStrideTheme.forestGreen.opacity(0.14))
                                .matchedGeometryEffect(id: "JournalLayoutPill", in: layoutSwitcherNamespace)
                        }
                    }
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.94))
            .help("Editorial Grid")
            
            Button {
                withAnimation(BookStrideMotion.snappy) {
                    layoutMode = .stream
                }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(layoutMode == .stream ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background {
                        if layoutMode == .stream {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(BookStrideTheme.forestGreen.opacity(0.14))
                                .matchedGeometryEffect(id: "JournalLayoutPill", in: layoutSwitcherNamespace)
                        }
                    }
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.94))
            .help("Reading Stream")
        }
        .padding(3)
        .BookStrideSurface(.standard, cornerRadius: 10)
    }
    
    private func featuredQuoteSpotlightCard(for entry: JournalEntry) -> some View {
        let coverTint = entry.book.flatMap { BookStrideTheme.bookCoverColors[$0.coverColorHex] } ?? BookStrideTheme.streakAmber
        
        return NavigationLink {
            JournalDetailView(entry: entry)
        } label: {
            HStack(alignment: .top, spacing: 16) {
                Text("“")
                    .font(.system(size: 52, weight: .bold, design: .serif))
                    .foregroundColor(BookStrideTheme.streakAmber.opacity(0.7))
                    .offset(y: -8)
                
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(entry.isFavorite ? "Featured Quote" : "Latest Quote", systemImage: entry.isFavorite ? "star.fill" : "quote.opening")
                            .font(.caption2.weight(.bold))
                            .textCase(.uppercase)
                            .foregroundColor(BookStrideTheme.streakAmber)
                        
                        Spacer()
                        
                        if let book = entry.book {
                            Text(book.title)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(BookStrideTheme.forestGreen)
                                .lineLimit(1)
                        }
                    }
                    
                    Text(entry.content)
                        .font(.system(.title3, design: .serif))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .italic()
                        .lineSpacing(4)
                        .lineLimit(3)
                    
                    if let author = entry.book?.author, !author.isEmpty {
                        Text("— \(author)")
                            .font(.caption.weight(.medium))
                            .foregroundColor(BookStrideTheme.mutedSlate)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RadialGradient(
                    colors: [coverTint.opacity(0.10), Color.clear],
                    center: .topLeading,
                    startRadius: 15,
                    endRadius: 360
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            )
            .BookStrideSurface(.hero, cornerRadius: 16)
        }
        .buttonStyle(TactileCardButtonStyle())
        .bookStrideInteractiveHover(lift: -2, highlightColor: coverTint)
    }
    
    private func exportFilteredMarkdown() {
        let entryDTOs = filteredEntries.map {
            JournalEntryDTO(
                id: $0.id,
                bookId: $0.book?.id,
                content: $0.content,
                entryType: $0.entryTypeRawValue,
                pageNumber: $0.pageNumber,
                isFavorite: $0.isFavorite,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt
            )
        }
        var bookMap: [UUID: (title: String, author: String)] = [:]
        for book in allBooks {
            bookMap[book.id] = (book.title, book.author)
        }
        let heading = selectedBookId != nil ? "\(selectedBookTitle) — Reading Notes" : "BookStride Reading Journal"
        let markdown = DataExportService.exportJournalToMarkdown(
            entries: entryDTOs,
            bookTitles: bookMap,
            heading: heading
        )
        do {
            let fileURL = try DataExportService.writeMarkdownExportFile(content: markdown, filenameBase: heading)
            #if canImport(UIKit)
            self.markdownExportURL = fileURL
            self.showingExportShareSheet = true
            #elseif canImport(AppKit)
            MacFileExportPresenter.saveFiles([fileURL]) { saved in
                if saved {
                    exportNoticeMessage = "Exported Markdown notes successfully."
                    showingExportNotice = true
                }
            }
            #endif
        } catch {
            exportNoticeMessage = "Failed to export Markdown: \(error.localizedDescription)"
            showingExportNotice = true
        }
    }
}


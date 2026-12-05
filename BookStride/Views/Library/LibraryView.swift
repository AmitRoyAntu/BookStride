//
//  LibraryView.swift
//  BookStride
//
//  iPad library view featuring responsive cover grid, filters, sorting, and search.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

public enum LibrarySortOption: String, CaseIterable, Identifiable {
    case recentlyAdded = "Recently Added"
    case lastRead = "Last Read"
    case title = "Title (A-Z)"
    case author = "Author (A-Z)"
    case progress = "Progress"
    case rating = "Highest Rated"
    
    public var id: String { rawValue }
}

public enum LibraryLayoutMode: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case bookshelf = "Bookshelf"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .bookshelf: return "books.vertical.fill"
        }
    }
}

public struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allBooks: [Book]
    
    @AppStorage("libraryLayoutMode") private var layoutMode: LibraryLayoutMode = .grid
    @AppStorage("libraryGroupBookshelfByStatus") private var groupBookshelfByStatus: Bool = false
    @ObservedObject private var timerService = ReadingTimerService.shared
    @State private var selectedDetailBook: Book? = nil
    @State private var selectedStatusFilter: ReadingStatus? = nil
    @State private var sortOption: LibrarySortOption = .recentlyAdded
    @State private var searchText: String = ""
    @State private var showingAddBookSheet: Bool = false
    @State private var showingImportPicker: Bool = false
    @State private var importedMetadataToReview: ExtractedBookMetadata?
    @State private var importErrorMessage: String?
    @State private var showingImportErrorAlert: Bool = false
    @State private var bookToDelete: Book?
    @State private var showingDeleteConfirmation: Bool = false
    @State private var bookForProgressUpdate: Book? = nil
    @State private var showingSessionConflictAlert: Bool = false
    @State private var selectedTagFilter: BookTag? = nil
    @State private var showingUpNextQueue: Bool = false
    @State private var finishedPromptNextBook: Book? = nil
    @State private var showingStartNextPrompt: Bool = false
    @State private var bookForReader: Book? = nil
    
    @Namespace private var viewModeNamespace
    @Namespace private var tagPillNamespace
    
    private enum LibraryStatusTab: Identifiable, Hashable {
        case all
        case status(ReadingStatus)
        
        var id: String {
            switch self {
            case .all: return "all"
            case .status(let s): return s.rawValue
            }
        }
        
        var title: String {
            switch self {
            case .all: return "All"
            case .status(let s): return s.rawValue
            }
        }
        
        var statusValue: ReadingStatus? {
            switch self {
            case .all: return nil
            case .status(let s): return s
            }
        }
        
        static let allTabs: [LibraryStatusTab] = [
            .all,
            .status(.currentlyReading),
            .status(.wantToRead),
            .status(.finished),
            .status(.abandoned)
        ]
    }
    
    private var statusTabBinding: Binding<LibraryStatusTab> {
        Binding(
            get: {
                if let filter = selectedStatusFilter {
                    return .status(filter)
                }
                return .all
            },
            set: { tab in
                selectedStatusFilter = tab.statusValue
            }
        )
    }
    
    public init() {}
    
    private var filteredAndSortedBooks: [Book] {
        var list = allBooks
        
        // Filter by Status
        if let filter = selectedStatusFilter {
            list = list.filter { $0.status == filter }
        }
        
        // Filter by Tap-Only Shelf Tag
        if let tag = selectedTagFilter {
            list = list.filter { $0.hasTag(tag) }
        }
        
        // Filter by Search Query
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(query) ||
                $0.author.lowercased().contains(query)
            }
        }
        
        // Sort
        switch sortOption {
        case .recentlyAdded:
            list.sort { $0.createdAt > $1.createdAt }
        case .lastRead:
            list.sort { ($0.lastReadingDate ?? $0.updatedAt) > ($1.lastReadingDate ?? $1.updatedAt) }
        case .title:
            list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .author:
            list.sort { $0.author.localizedCaseInsensitiveCompare($1.author) == .orderedAscending }
        case .progress:
            list.sort { $0.progressFraction > $1.progressFraction }
        case .rating:
            list.sort {
                let r1 = $0.rating ?? 0
                let r2 = $1.rating ?? 0
                if r1 != r2 { return r1 > r2 }
                return $0.updatedAt > $1.updatedAt
            }
        }
        
        return list
    }
    
    public var body: some View {
        GeometryReader { outerGeo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Filter Pills & Sort Menu (Responsive with smooth sliding capsule selection)
                    HStack(spacing: 12) {
                        AnimatedSegmentedPillBar(
                            items: LibraryStatusTab.allTabs,
                            selection: statusTabBinding,
                            title: { $0.title },
                            badgeCount: { tab in
                                switch tab {
                                case .all: return allBooks.count
                                case .status(let s): return allBooks.filter { $0.status == s }.count
                                }
                            }
                        )
                        .padding(.leading, 24)
                        
                        // View Mode Switcher (Grid vs Bookshelf)
                        viewModeSwitcher
                        
                        // Trailing Sort Menu
                        sortMenuButton
                            .padding(.trailing, 24)
                    }
                    
                    // Tap-Only Tag Filters & Up Next Queue Strip
                    HStack(spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                tagChip(title: "All Tags", icon: "tag", tag: nil)
                                ForEach(BookTag.allCases) { tag in
                                    tagChip(title: tag.rawValue, icon: tag.iconName, tag: tag)
                                }
                            }
                            .padding(.leading, 24)
                            .padding(.trailing, 8)
                        }
                        
                        let wantCount = allBooks.filter { $0.status == .wantToRead }.count
                        Button {
                            showingUpNextQueue = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "list.number")
                                Text("Up Next (\(wantCount))")
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(BookStrideTheme.forestGreen.opacity(0.10))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))
                        .bookStrideInteractiveHover(lift: -1.5)
                        .padding(.trailing, 24)
                    }
                    
                    // Book Content (Grid vs Bookshelf) or Empty State
                    if filteredAndSortedBooks.isEmpty {
                        VStack {
                            Spacer(minLength: 40)
                            EmptyStateCard(
                                iconName: "books.vertical",
                                title: emptyStateTitle,
                                message: emptyStateMessage,
                                buttonTitle: "Add Book",
                                action: { showingAddBookSheet = true }
                            )
                            .padding(.horizontal, 24)
                            Spacer(minLength: 40)
                        }
                    } else if layoutMode == .bookshelf {
                        WoodenBookshelfView(
                            books: filteredAndSortedBooks,
                            availableWidth: outerGeo.size.width,
                            groupByStatus: groupBookshelfByStatus && selectedStatusFilter == nil,
                            onSelectBook: { book in
                                selectedDetailBook = book
                            },
                            onStartReading: { book in
                                startReadingSession(for: book)
                            },
                            onUpdateProgress: { book in
                                bookForProgressUpdate = book
                            },
                            onMarkFinished: { book in
                                markBookAsFinished(book)
                            },
                            onDeleteBook: { book in
                                bookToDelete = book
                                showingDeleteConfirmation = true
                            }
                        )
                    } else {
                        LazyVGrid(columns: LayoutConstants.libraryColumns, spacing: 28) {
                            ForEach(filteredAndSortedBooks) { book in
                                NavigationLink {
                                    BookDetailView(book: book)
                                } label: {
                                    BookCardView(
                                        book: book,
                                        onStartReading: { startReadingSession(for: book) },
                                        onUpdateProgress: { bookForProgressUpdate = book },
                                        onMarkFinished: { markBookAsFinished(book) },
                                        onDelete: {
                                            bookToDelete = book
                                            showingDeleteConfirmation = true
                                        }
                                    )
                                }
                                .buttonStyle(.plain)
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
        .navigationTitle("Library")
        .animation(BookStrideMotion.snappy, value: selectedStatusFilter)
        .animation(BookStrideMotion.snappy, value: selectedTagFilter)
        .animation(BookStrideMotion.snappy, value: layoutMode)
        .navigationDestination(item: $selectedDetailBook) { book in
            BookDetailView(book: book)
        }
        .searchable(text: $searchText, prompt: "Search by title or author")
        .onAppear {
            IncomingShareProcessor.processPendingShares(modelContext: modelContext)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showingAddBookSheet = true
                    } label: {
                        Label("Add Book Manually", systemImage: "plus")
                    }
                    
                    Button {
                        showingImportPicker = true
                    } label: {
                        Label("Import Book (EPUB, PDF)…", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundColor(BookStrideTheme.forestGreen)
                }
            }
        }
        .sheet(isPresented: $showingAddBookSheet) {
            AddEditBookSheet()
        }
        .fileImporter(
            isPresented: $showingImportPicker,
            allowedContentTypes: [.pdf, .epub],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let selectedURL = urls.first else { return }
                guard selectedURL.startAccessingSecurityScopedResource() else {
                    importErrorMessage = "Access to the selected file was denied by iPadOS security."
                    showingImportErrorAlert = true
                    return
                }
                defer { selectedURL.stopAccessingSecurityScopedResource() }
                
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
        .sheet(item: $bookForProgressUpdate) { book in
            UpdateProgressSheet(book: book)
        }
        .sheet(isPresented: $showingUpNextQueue) {
            UpNextQueueSheet { startedBook in
                startReadingSession(for: startedBook)
            }
        }
        .confirmationDialog(
            "Book Completed! Start Next in Queue?",
            isPresented: $showingStartNextPrompt,
            titleVisibility: .visible,
            presenting: finishedPromptNextBook
        ) { nextBook in
            Button("Start \"\(nextBook.title)\"") {
                nextBook.status = .currentlyReading
                if nextBook.startDate == nil { nextBook.startDate = Date() }
                nextBook.queueOrder = nil
                nextBook.updatedAt = Date()
                try? modelContext.save()
                IncomingShareProcessor.refreshBookCache(in: modelContext)
            }
            Button("Not Now", role: .cancel) {}
        } message: { nextBook in
            Text("Move \"\(nextBook.title)\" onto your reading desk now?")
        }
        .alert("Session in Progress", isPresented: $showingSessionConflictAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A reading session is already active for \"\(timerService.activeState?.bookTitle ?? "another book")\". Please pause or finish it before starting another.")
        }
        .alert("Import Failed", isPresented: $showingImportErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importErrorMessage ?? "An unknown error occurred while importing.")
        }
        .confirmationDialog(
            "Delete Book?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible,
            presenting: bookToDelete
        ) { book in
            Button("Delete \"\(book.title)\"", role: .destructive) {
                deleteBook(book)
            }
            Button("Cancel", role: .cancel) {}
        } message: { book in
            Text("This will permanently delete this book, its reading sessions, and associated journal notes.")
        }
    }
    
    private var sortMenuButton: some View {
        Menu {
            Picker("Sort By", selection: $sortOption) {
                ForEach(LibrarySortOption.allCases) { opt in
                    Text(opt.rawValue).tag(opt)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                Text(sortOption.rawValue)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.callout.weight(.medium))
            .foregroundColor(BookStrideTheme.deepCharcoal)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(BookStrideTheme.cardLight)
            .cornerRadius(20)
            .overlay(
                RoundedRectangle(cornerRadius: 20)
                    .stroke(BookStrideTheme.borderLight, lineWidth: 1)
            )
        }
        .fixedSize(horizontal: true, vertical: false)
    }
    
    private var viewModeSwitcher: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(BookStrideMotion.snappy) {
                    layoutMode = .grid
                }
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.subheadline)
                    .foregroundColor(layoutMode == .grid ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background {
                        if layoutMode == .grid {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(BookStrideTheme.forestGreen.opacity(0.14))
                                .matchedGeometryEffect(id: "LibraryViewModePill", in: viewModeNamespace)
                        }
                    }
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.94))
            
            Button {
                withAnimation(BookStrideMotion.snappy) {
                    layoutMode = .bookshelf
                }
            } label: {
                Image(systemName: "books.vertical.fill")
                    .font(.subheadline)
                    .foregroundColor(layoutMode == .bookshelf ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background {
                        if layoutMode == .bookshelf {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(BookStrideTheme.forestGreen.opacity(0.14))
                                .matchedGeometryEffect(id: "LibraryViewModePill", in: viewModeNamespace)
                        }
                    }
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.94))
            
            if layoutMode == .bookshelf && selectedStatusFilter == nil {
                Button {
                    withAnimation(BookStrideMotion.snappy) {
                        groupBookshelfByStatus.toggle()
                    }
                } label: {
                    Image(systemName: groupBookshelfByStatus ? "rectangle.3.group.fill" : "rectangle.3.group")
                        .font(.subheadline)
                        .foregroundColor(groupBookshelfByStatus ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background(groupBookshelfByStatus ? BookStrideTheme.forestGreen.opacity(0.12) : Color.clear)
                        .cornerRadius(8)
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.94))
                .help("Group shelves by reading status")
                .accessibilityLabel("Group shelves by reading status")
            }
        }
        .padding(3)
        .background(BookStrideTheme.cardLight)
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(BookStrideTheme.borderLight, lineWidth: 1)
        )
    }
    
    private var emptyStateTitle: String {
        if !searchText.isEmpty {
            return "No Matching Books"
        } else if let filter = selectedStatusFilter {
            return "No \(filter.rawValue) Books"
        } else {
            return "Your Library is Empty"
        }
    }
    
    private var emptyStateMessage: String {
        if !searchText.isEmpty {
            return "No books matched \"\(searchText)\". Try another query."
        } else if selectedStatusFilter == .currentlyReading {
            return "You have no books marked as currently reading. Pick a book from your want-to-read shelf or add a new one."
        } else if selectedStatusFilter == .wantToRead {
            return "Add books you'd like to read next to build your reading queue."
        } else if selectedStatusFilter == .finished {
            return "Finished books will appear here once you complete them."
        } else if selectedStatusFilter == .abandoned {
            return "Books you've paused or set aside will appear here."
        } else {
            return "Add your first book to track reading sessions, notes, and milestones."
        }
    }
    
    private func startReadingSession(for book: Book) {
        if book.sourceFormat == .pdf
            || book.sourceFormat == .epub
            || book.importedFileName != nil
            || BookFileBookmarkService.shared.hasDirectBookmark(for: book.id) {
            bookForReader = book
            return
        }
        if timerService.activeState?.bookId == book.id {
            timerService.shouldOpenTimerModal = true
            return
        }
        let started = timerService.startSession(
            bookId: book.id,
            bookTitle: book.title,
            bookAuthor: book.author,
            coverColorHex: book.coverColorHex,
            startPage: book.currentPage
        )
        if started {
            timerService.shouldOpenTimerModal = true
        } else {
            showingSessionConflictAlert = true
        }
    }
    
    private func markBookAsFinished(_ book: Book) {
        book.status = .finished
        book.finishDate = Date()
        if let total = book.totalPages {
            book.currentPage = total
        }
        book.updatedAt = Date()
        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
        
        if let next = allBooks
            .filter({ $0.status == .wantToRead && $0.id != book.id })
            .sorted(by: { ($0.queueOrder ?? Int.max, $0.createdAt) < ($1.queueOrder ?? Int.max, $1.createdAt) })
            .first {
            finishedPromptNextBook = next
            showingStartNextPrompt = true
        }
    }
    
    private func tagChip(title: String, icon: String, tag: BookTag?) -> some View {
        let isSelected = selectedTagFilter == tag
        return Button {
            withAnimation(BookStrideMotion.snappy) {
                selectedTagFilter = (isSelected && tag != nil) ? nil : tag
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2)
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundColor(isSelected ? .white : BookStrideTheme.mutedSlate)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    Capsule()
                        .fill(BookStrideTheme.forestGreen)
                        .matchedGeometryEffect(id: "LibraryTagPill", in: tagPillNamespace)
                } else {
                    Capsule()
                        .fill(BookStrideTheme.cardLight)
                        .overlay(
                            Capsule()
                                .stroke(BookStrideTheme.borderLight, lineWidth: 1)
                        )
                }
            }
        }
        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))
        .fixedSize(horizontal: true, vertical: false)
    }
    
    private func deleteBook(_ book: Book) {
        modelContext.delete(book)
        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
    }
}


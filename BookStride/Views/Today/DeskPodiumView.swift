//
//  DeskPodiumView.swift
//  BookStride
//
//  Aesthetic centerpiece displaying the active book propped upright on a
//  wooden desk stand with quick one-tap page steppers and pace ETA.
//

import SwiftUI

public struct DeskPodiumView: View {
    public var currentlyReadingBooks: [Book]
    public var upNextBook: Book?
    public var allCompletedSessions: [ReadingSession]
    public var dailyGoalMinutes: Int
    public var activeBookId: UUID?
    public var isTimerRunning: Bool
    public var onQuickPageDelta: (Book, Int) -> Void
    public var onStartOrResumeSession: (Book) -> Void
    public var onStartUpNextBook: (Book) -> Void
    public var onPickAnotherBook: () -> Void
    public var canOpenReader: ((Book) -> Bool)? = nil
    public var onOpenReader: ((Book) -> Void)? = nil
    
    @State private var selectedIndex: Int = 0
    @State private var breathingAura: Bool = false
    
    public init(
        currentlyReadingBooks: [Book],
        upNextBook: Book?,
        allCompletedSessions: [ReadingSession],
        dailyGoalMinutes: Int,
        activeBookId: UUID? = nil,
        isTimerRunning: Bool = false,
        onQuickPageDelta: @escaping (Book, Int) -> Void,
        onStartOrResumeSession: @escaping (Book) -> Void,
        onStartUpNextBook: @escaping (Book) -> Void,
        onPickAnotherBook: @escaping () -> Void,
        canOpenReader: ((Book) -> Bool)? = nil,
        onOpenReader: ((Book) -> Void)? = nil
    ) {
        self.currentlyReadingBooks = currentlyReadingBooks
        self.upNextBook = upNextBook
        self.allCompletedSessions = allCompletedSessions
        self.dailyGoalMinutes = dailyGoalMinutes
        self.activeBookId = activeBookId
        self.isTimerRunning = isTimerRunning
        self.onQuickPageDelta = onQuickPageDelta
        self.onStartOrResumeSession = onStartOrResumeSession
        self.onStartUpNextBook = onStartUpNextBook
        self.onPickAnotherBook = onPickAnotherBook
        self.canOpenReader = canOpenReader
        self.onOpenReader = onOpenReader
    }
    
    private var featuredBook: Book? {
        if let activeId = activeBookId,
           let match = currentlyReadingBooks.first(where: { $0.id == activeId }) {
            return match
        }
        guard !currentlyReadingBooks.isEmpty else { return nil }
        let safeIndex = min(max(0, selectedIndex), currentlyReadingBooks.count - 1)
        return currentlyReadingBooks[safeIndex]
    }
    
    public var body: some View {
        Group {
            if let book = featuredBook {
                podiumCard(for: book)
            } else if let nextBook = upNextBook {
                upNextPodiumCard(for: nextBook)
            } else {
                emptyDeskCard
            }
        }
        .onAppear {
            if isTimerRunning {
                withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                    breathingAura = true
                }
            }
        }
        .onChange(of: isTimerRunning) { _, running in
            if running {
                withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                    breathingAura = true
                }
            } else {
                breathingAura = false
            }
        }
    }
    
    private func podiumCard(for book: Book) -> some View {
        let isBookActiveTimer = (activeBookId == book.id)
        let forecast = book.forecast(dailyReadingMinutes: dailyGoalMinutes, fallbackSessions: allCompletedSessions)
        let coverAccent = BookStrideTheme.bookCoverColors[book.coverColorHex] ?? BookStrideTheme.forestGreen
        
        return VStack(spacing: 16) {
            // Top bar: Podium title & multi-book switcher
            HStack {
                Label(
                    isBookActiveTimer && isTimerRunning ? "On Desk • Reading Now" : "On Your Desk",
                    systemImage: isBookActiveTimer && isTimerRunning ? "sparkles" : "book.closed.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundColor(isBookActiveTimer ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                
                Spacer()
                
                if currentlyReadingBooks.count > 1 && activeBookId == nil {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(BookStrideMotion.snappy) {
                                selectedIndex = (selectedIndex - 1 + currentlyReadingBooks.count) % currentlyReadingBooks.count
                            }
                        } label: {
                            Image(systemName: "chevron.left.circle.fill")
                                .font(.title3)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                        
                        Text("\(min(selectedIndex + 1, currentlyReadingBooks.count))/\(currentlyReadingBooks.count)")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundColor(BookStrideTheme.mutedSlate)
                            .bookStrideNumericTransition(value: selectedIndex)
                        
                        Button {
                            withAnimation(BookStrideMotion.snappy) {
                                selectedIndex = (selectedIndex + 1) % currentlyReadingBooks.count
                            }
                        } label: {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.title3)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                    }
                }
            }
            
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 28) {
                    uprightStandView(for: book, isGlowing: isBookActiveTimer && isTimerRunning)
                    bookDetailsColumn(for: book, forecast: forecast, isBookActiveTimer: isBookActiveTimer)
                }
                
                VStack(spacing: 20) {
                    uprightStandView(for: book, isGlowing: isBookActiveTimer && isTimerRunning)
                    bookDetailsColumn(for: book, forecast: forecast, isBookActiveTimer: isBookActiveTimer)
                }
            }
        }
        .padding(24)
        .background(alignment: .topLeading) {
            RadialGradient(
                colors: [coverAccent.opacity(0.11), Color.clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 340
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .BookStrideSurface(.hero, cornerRadius: 20)
    }
    
    private func uprightStandView(for book: Book, isGlowing: Bool) -> some View {
        let accentColor = BookStrideTheme.bookCoverColors[book.coverColorHex] ?? BookStrideTheme.forestGreen
        
        return VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                // Soft ambient breathing glow when timer is running
                if isGlowing {
                    Ellipse()
                        .fill(accentColor.opacity(breathingAura ? 0.28 : 0.12))
                        .frame(width: 150, height: 180)
                        .blur(radius: 24)
                        .offset(y: -12)
                }
                
                // Contact shadow on stand
                Ellipse()
                    .fill(Color.black.opacity(0.24))
                    .frame(width: 118, height: 14)
                    .blur(radius: 5)
                    .offset(y: 4)
                
                // Layered upright book with subtle 3D podium tilt & page deckle edges
                ZStack(alignment: .leading) {
                    // Page thickness stack on right & bottom
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(red: 242/255, green: 236/255, blue: 224/255))
                        .frame(width: 122, height: 174)
                        .offset(x: 6, y: 3)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.black.opacity(0.12), lineWidth: 0.75)
                                .offset(x: 6, y: 3)
                        )
                    
                    // Actual book cover
                    BookCoverThumbnail(
                        imageData: book.coverImageData,
                        title: book.title,
                        author: book.author,
                        colorHex: book.coverColorHex,
                        iconName: book.coverIcon,
                        width: 122,
                        height: 174,
                        cornerRadius: 8
                    )
                    // Spine crease highlight
                    .overlay(alignment: .leading) {
                        LinearGradient(
                            colors: [.black.opacity(0.25), .white.opacity(0.16), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 12)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    // Silk bookmark ribbon peeking out the bottom
                    .overlay(alignment: .bottomTrailing) {
                        BookmarkRibbonShape()
                            .fill(Color(red: 178/255, green: 58/255, blue: 58/255))
                            .frame(width: 14, height: 22)
                            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                            .offset(x: -18, y: 12)
                    }
                    .shadow(color: .black.opacity(0.22), radius: 10, x: -4, y: 6)
                }
                .rotation3DEffect(.degrees(-6), axis: (x: 0.08, y: 1, z: 0))
            }
            
            // Wooden desk podium base with brass retaining lip
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 208/255, green: 162/255, blue: 92/255),
                                Color(red: 166/255, green: 120/255, blue: 56/255)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 112, height: 3.5)
                    .offset(y: 1)
                
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 143/255, green: 100/255, blue: 64/255),
                                Color(red: 108/255, green: 72/255, blue: 44/255)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 160, height: 14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 6, x: 0, y: 4)
            }
            .padding(.top, 2)
        }
        .frame(width: 175)
    }
    
    private func bookDetailsColumn(for book: Book, forecast: ReadingForecast, isBookActiveTimer: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(book.title)
                    .font(.system(.title2, design: .serif, weight: .bold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .lineLimit(2)
                
                if !book.author.isEmpty {
                    Text("by \(book.author)")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .lineLimit(1)
                }
            }
            
            // Pace ETA + Preset Tag Badges
            HStack(spacing: 8) {
                if let etaBadge = forecast.compactTimeLeftBadge {
                    Label(etaBadge, systemImage: "hourglass")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(BookStrideTheme.forestGreen.opacity(0.12))
                        .clipShape(Capsule())
                }
                
                ForEach(book.tags.prefix(2)) { tag in
                    Label(tag.rawValue, systemImage: tag.iconName)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(BookStrideTheme.warmBeige.opacity(0.3))
                        .clipShape(Capsule())
                }
            }
            
            // Progress bar & page label
            VStack(alignment: .leading, spacing: 6) {
                if let total = book.totalPages, total > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(BookStrideTheme.insetSurface)
                                .frame(height: 7)
                            Capsule()
                                .fill(BookStrideTheme.forestGreen)
                                .frame(width: max(book.progressFraction > 0 ? 8 : 0, geo.size.width * CGFloat(book.progressFraction)), height: 7)
                                .animation(BookStrideMotion.snappy, value: book.progressFraction)
                        }
                    }
                    .frame(height: 7)
                    HStack {
                        Text(Formatters.formatPages(current: book.currentPage, total: book.totalPages))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(BookStrideTheme.mutedSlate)
                            .bookStrideNumericTransition(value: book.currentPage ?? 0)
                        Spacer()
                        Text(Formatters.formatPercentage(book.progressFraction))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .bookStrideNumericTransition(value: book.progressFraction)
                    }
                } else {
                    Text(Formatters.formatPages(current: book.currentPage, total: book.totalPages))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .bookStrideNumericTransition(value: book.currentPage ?? 0)
                }
            }
            
            // Zero-typing 1-tap bookmark steppers
            VStack(alignment: .leading, spacing: 6) {
                Text("Quick Bookmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
                
                QuickPageStepperControl(
                    page: Binding(
                        get: { book.currentPage ?? 0 },
                        set: { newVal in
                            let delta = newVal - (book.currentPage ?? 0)
                            if delta != 0 {
                                onQuickPageDelta(book, delta)
                            }
                        }
                    ),
                    minPage: 0,
                    maxPage: book.totalPages,
                    compact: true
                )
            }
            
            // Action Row
            HStack(spacing: 10) {
                if let onOpenReader, canOpenReader?(book) == true {
                    Button {
                        onOpenReader(book)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "book.pages.fill")
                            Text(book.sourceFormat == .manual ? "Read Book" : "Read \(book.sourceFormat.displayName)")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(BookStrideTheme.forestGreen)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: BookStrideTheme.forestGreen.opacity(0.24), radius: 6, x: 0, y: 3)
                    }
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.97))

                    Button {
                        onStartOrResumeSession(book)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isBookActiveTimer ? "timer" : "stopwatch")
                            Text(isBookActiveTimer ? "Active Timer" : "Timer Only")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .BookStrideSurface(.standard, cornerRadius: 12)
                    }
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.97))
                } else {
                    Button {
                        onStartOrResumeSession(book)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isBookActiveTimer ? "timer" : "play.fill")
                            Text(isBookActiveTimer ? "Open Active Timer" : "Start Reading")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(BookStrideTheme.forestGreen)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: BookStrideTheme.forestGreen.opacity(0.24), radius: 6, x: 0, y: 3)
                    }
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.97))
                }
                
                if book.hasAppleBooksLink {
                    Button {
                        AppleBooksService.openBook(urlString: book.appleBooksURL, fallbackToApp: true)
                    } label: {
                        Label("Apple Books", systemImage: "book.pages")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(BookStrideTheme.forestGreen.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.97))
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    private func upNextPodiumCard(for nextBook: Book) -> some View {
        HStack(spacing: 20) {
            BookCoverThumbnail(
                imageData: nextBook.coverImageData,
                title: nextBook.title,
                author: nextBook.author,
                colorHex: nextBook.coverColorHex,
                iconName: nextBook.coverIcon,
                width: 78,
                height: 116,
                cornerRadius: 8
            )
            
            VStack(alignment: .leading, spacing: 8) {
                Label("Up Next in Your Queue", systemImage: "bookmark.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(BookStrideTheme.streakAmber)
                
                Text(nextBook.title)
                    .font(.system(.title3, design: .serif, weight: .bold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .lineLimit(2)
                
                if !nextBook.author.isEmpty {
                    Text(nextBook.author)
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                
                HStack(spacing: 10) {
                    Button {
                        onStartUpNextBook(nextBook)
                    } label: {
                        Label("Start Reading This Book", systemImage: "play.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(BookStrideTheme.forestGreen)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    
                    Button("Pick Another") {
                        onPickAnotherBook()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(BookStrideTheme.forestGreen)
                }
                .padding(.top, 2)
            }
            Spacer()
        }
        .padding(20)
        .BookStrideSurface(.hero, cornerRadius: 18)
    }
    
    private var emptyDeskCard: some View {
        HStack(spacing: 18) {
            Image(systemName: "books.vertical.fill")
                .font(.largeTitle)
                .foregroundColor(BookStrideTheme.forestGreen)
                .frame(width: 64, height: 64)
                .background(BookStrideTheme.forestGreen.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            
            VStack(alignment: .leading, spacing: 6) {
                Text("Your Reading Desk is Clear")
                    .font(.system(.headline, design: .serif, weight: .bold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Text("Pick a book from your library to place it on the podium.")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            Spacer()
        }
        .padding(20)
        .BookStrideSurface(.standard, cornerRadius: 18)
    }
}

private struct BookmarkRibbonShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 6))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

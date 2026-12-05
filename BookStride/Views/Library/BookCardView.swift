//
//  BookCardView.swift
//  BookStride
//
//  Grid card representation of a book for the iPad and macOS library view.
//

import SwiftUI

public struct BookCardView: View {
    public var book: Book
    public var onStartReading: (() -> Void)?
    public var onUpdateProgress: (() -> Void)?
    public var onMarkFinished: () -> Void
    public var onDelete: () -> Void
    
    @State private var isHovered: Bool = false
    
    public init(
        book: Book,
        onStartReading: (() -> Void)? = nil,
        onUpdateProgress: (() -> Void)? = nil,
        onMarkFinished: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.book = book
        self.onStartReading = onStartReading
        self.onUpdateProgress = onUpdateProgress
        self.onMarkFinished = onMarkFinished
        self.onDelete = onDelete
    }
    
    private var coverAccent: Color {
        BookStrideTheme.bookCoverColors[book.coverColorHex] ?? BookStrideTheme.forestGreen
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Book cover with interactive overlays
            ZStack(alignment: .bottomTrailing) {
                BookCoverThumbnail(
                    imageData: book.coverImageData,
                    title: book.title,
                    author: book.author,
                    colorHex: book.coverColorHex,
                    iconName: book.coverIcon,
                    width: LayoutConstants.bookGridCardWidth,
                    height: LayoutConstants.bookGridCardHeight,
                    cornerRadius: 8
                )
                .overlay(alignment: .topTrailing) {
                    if book.status == .finished {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundColor(BookStrideTheme.forestGreen)
                            if let rating = book.rating, rating > 0 {
                                Text("\(rating)★")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(BookStrideTheme.streakAmber)
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1)
                        .offset(x: -8, y: 8)
                    }
                }
                
                // Quick-Start Play badge on Currently Reading covers
                if book.status == .currentlyReading, let onStartReading {
                    Button {
                        onStartReading()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.caption2.weight(.bold))
                            if isHovered {
                                Text("Read")
                                    .font(.caption2.weight(.bold))
                                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                            }
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, isHovered ? 11 : 9)
                        .padding(.vertical, 8)
                        .background(BookStrideTheme.forestGreen)
                        .clipShape(Capsule())
                        .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 2)
                    }
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                    .padding(10)
                    .help("Start Reading Session")
                    .accessibilityLabel("Start reading \(book.title)")
                }
            }
            .shadow(
                color: isHovered ? coverAccent.opacity(0.28) : Color.clear,
                radius: isHovered ? 12 : 0,
                x: 0,
                y: isHovered ? 6 : 0
            )
            
            // Title & Author
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title)
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .lineLimit(2)
                    .frame(height: 38, alignment: .topLeading)
                
                if !book.author.isEmpty {
                    Text(book.author)
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .lineLimit(1)
                }
            }
            
            // Sleek Rounded Progress Ribbon & Stats
            if let total = book.totalPages, total > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(BookStrideTheme.insetSurface)
                                .frame(height: 5)
                            
                            Capsule()
                                .fill(book.status == .finished ? BookStrideTheme.forestGreen : coverAccent)
                                .frame(
                                    width: max(book.progressFraction > 0 ? 6 : 0, geo.size.width * CGFloat(book.progressFraction)),
                                    height: 5
                                )
                                .animation(BookStrideMotion.snappy, value: book.progressFraction)
                        }
                    }
                    .frame(height: 5)
                    
                    HStack {
                        Text("\(book.currentPage ?? 0) / \(total) p.")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(BookStrideTheme.mutedSlate)
                        Spacer()
                        Text(Formatters.formatPercentage(book.progressFraction))
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                }
            } else if let current = book.currentPage, current > 0 {
                Text("Page \(current)")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            // Compact shelf tags if assigned
            if !book.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(book.tags.prefix(2)) { tag in
                        Text(tag.rawValue)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(BookStrideTheme.mutedSlate)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .BookStrideSurface(.inset, cornerRadius: 6)
                    }
                }
            }
        }
        .frame(width: LayoutConstants.bookGridCardWidth)
        .scaleEffect(isHovered ? 1.015 : 1.0)
        .offset(y: isHovered ? -4 : 0)
        .animation(BookStrideMotion.snappy, value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            if let onStartReading {
                let isFileBacked = book.sourceFormat == .pdf || book.sourceFormat == .epub || book.importedFileName != nil
                Button {
                    onStartReading()
                } label: {
                    Label(
                        isFileBacked ? "Read \(book.sourceFormat == .manual ? "Book" : book.sourceFormat.displayName)" : "Start Reading Session",
                        systemImage: isFileBacked ? "book.pages.fill" : "play.circle"
                    )
                }
            }
            
            if let onUpdateProgress {
                Button {
                    onUpdateProgress()
                } label: {
                    Label("Update Page Progress", systemImage: "bookmark")
                }
            }
            
            if book.status != .finished {
                Button {
                    onMarkFinished()
                } label: {
                    Label("Mark as Finished", systemImage: "checkmark.circle")
                }
            }
            
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete Book", systemImage: "trash")
            }
        }
    }
}

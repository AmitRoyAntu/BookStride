//
//  JournalCardView.swift
//  BookStride
//
//  Stylized reading journal entry card with book-color spine ribbon,
//  editorial quote treatment, and hover/press feedback.
//

import SwiftUI
import SwiftData

public struct JournalCardView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var entry: JournalEntry
    public var onDelete: () -> Void
    
    @State private var showingEditSheet: Bool = false
    @State private var showingDeleteAlert: Bool = false
    @State private var showingQuoteCardSheet: Bool = false
    
    public init(entry: JournalEntry, onDelete: @escaping () -> Void) {
        self.entry = entry
        self.onDelete = onDelete
    }
    
    private var badgeColor: Color {
        switch entry.entryType {
        case .quote:
            return BookStrideTheme.streakAmber
        case .keyTakeaway:
            return BookStrideTheme.streakAmber
        case .reflection:
            return BookStrideTheme.forestGreen
        case .note:
            return BookStrideTheme.forestGreen
        }
    }
    
    private var bookSpineColor: Color {
        if let hex = entry.book?.coverColorHex,
           let bookColor = BookStrideTheme.bookCoverColors[hex] {
            return bookColor
        }
        return badgeColor
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header with type badge, book link, and quick actions
            HStack(spacing: 8) {
                Label(entry.entryType.rawValue, systemImage: entry.entryType.iconName)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(badgeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.12))
                    .cornerRadius(8)
                
                if let book = entry.book {
                    Text(book.title)
                        .font(.caption.weight(.medium))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .lineLimit(1)
                }
                
                if let page = entry.pageNumber, page >= 0 {
                    Text("• p. \(page)")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                
                Spacer()
                
                // Quote Card Share Action
                Button {
                    showingQuoteCardSheet = true
                } label: {
                    Image(systemName: "sparkles.rectangle.stack")
                        .foregroundColor(BookStrideTheme.forestGreen.opacity(0.85))
                        .font(.caption)
                        .padding(4)
                }
                .buttonStyle(.borderless)
                .help("Create Quote Card")
                
                // Favorite Button
                Button {
                    withAnimation(BookStrideMotion.bouncy) {
                        entry.isFavorite.toggle()
                        entry.updatedAt = Date()
                        try? modelContext.save()
                    }
                } label: {
                    Image(systemName: entry.isFavorite ? "star.fill" : "star")
                        .foregroundColor(entry.isFavorite ? BookStrideTheme.streakAmber : BookStrideTheme.mutedSlate)
                        .font(.subheadline)
                        .scaleEffect(entry.isFavorite ? 1.1 : 1.0)
                        .padding(4)
                }
                .buttonStyle(.borderless)
            }
            
            // Content styled distinctly per entry type
            if entry.entryType == .quote {
                HStack(alignment: .top, spacing: 10) {
                    Text("“")
                        .font(.system(size: 38, weight: .bold, design: .serif))
                        .foregroundColor(BookStrideTheme.streakAmber.opacity(0.65))
                        .offset(y: -4)
                    
                    Text(entry.content)
                        .font(.system(.body, design: .serif))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .italic()
                        .lineSpacing(4)
                }
                .padding(.horizontal, 2)
            } else if entry.entryType == .keyTakeaway {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "lightbulb.fill")
                            .font(.caption2)
                            .foregroundColor(BookStrideTheme.streakAmber)
                        Text("Key Takeaway")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(BookStrideTheme.streakAmber)
                            .textCase(.uppercase)
                    }
                    Text(entry.content)
                        .font(.body)
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .lineSpacing(3)
                }
            } else if entry.entryType == .reflection {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundColor(BookStrideTheme.forestGreen)
                        Text("Reflection")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .textCase(.uppercase)
                    }
                    Text(entry.content)
                        .font(.body)
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .lineSpacing(3)
                }
            } else {
                Text(entry.content)
                    .font(.body)
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .lineSpacing(3)
            }
            
            Spacer(minLength: 0)
            
            // Footer date + author attribution if book present
            HStack {
                if let author = entry.book?.author, !author.isEmpty {
                    Text(author)
                        .font(.caption2)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .lineLimit(1)
                }
                Spacer()
                Text(Formatters.formatDate(entry.createdAt, style: .mediumDate))
                    .font(.caption2)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 18)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(alignment: .leading) {
            // Subtle paper parchment tint on quotes
            if entry.entryType == .quote {
                LinearGradient(
                    colors: [bookSpineColor.opacity(0.06), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .overlay(alignment: .leading) {
            Capsule()
                .fill(bookSpineColor.opacity(0.85))
                .frame(width: 4)
                .padding(.vertical, 14)
                .padding(.leading, 8)
        }
        .BookStrideSurface(entry.entryType == .quote ? .hero : .standard, cornerRadius: 14)
        .bookStrideInteractiveHover(lift: -2.5, highlightColor: bookSpineColor)
        .contextMenu {
            Button {
                showingQuoteCardSheet = true
            } label: {
                Label("Create Quote Card", systemImage: "sparkles.rectangle.stack")
            }
            
            Button {
                showingEditSheet = true
            } label: {
                Label("Edit Entry", systemImage: "pencil")
            }
            
            Button {
                entry.isFavorite.toggle()
                entry.updatedAt = Date()
                try? modelContext.save()
            } label: {
                Label(entry.isFavorite ? "Unfavorite" : "Favorite", systemImage: "star")
            }
            
            Button(role: .destructive) {
                showingDeleteAlert = true
            } label: {
                Label("Delete Entry", systemImage: "trash")
            }
        }
        .sheet(isPresented: $showingEditSheet) {
            AddEditJournalEntrySheet(entryToEdit: entry, associatedBook: entry.book)
        }
        .sheet(isPresented: $showingQuoteCardSheet) {
            QuoteCardSheet(entry: entry)
        }
        .confirmationDialog("Delete Journal Entry?", isPresented: $showingDeleteAlert, titleVisibility: .visible) {
            Button("Delete Entry", role: .destructive) {
                onDelete()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

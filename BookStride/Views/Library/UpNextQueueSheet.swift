//
//  UpNextQueueSheet.swift
//  BookStride
//
//  Drag-to-reorder "Up Next" reading queue for Want to Read books.
//

import SwiftUI
import SwiftData

public struct UpNextQueueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    
    @Query private var allBooks: [Book]
    public var onStartBook: ((Book) -> Void)?
    
    public init(onStartBook: ((Book) -> Void)? = nil) {
        self.onStartBook = onStartBook
    }
    
    private var queuedBooks: [Book] {
        allBooks
            .filter { $0.status == .wantToRead }
            .sorted {
                let q1 = $0.queueOrder ?? Int.max
                let q2 = $1.queueOrder ?? Int.max
                if q1 != q2 { return q1 < q2 }
                return $0.createdAt < $1.createdAt
            }
    }
    
    public var body: some View {
        NavigationStack {
            Group {
                if queuedBooks.isEmpty {
                    EmptyStateCard(
                        iconName: "bookmark",
                        title: "Your Up Next Queue is Empty",
                        message: "Mark any book in your library as \"Want to Read\" to queue it here.",
                        buttonTitle: "Done",
                        action: { dismiss() }
                    )
                    .padding(24)
                } else {
                    List {
                        Section {
                            ForEach(Array(queuedBooks.enumerated()), id: \.element.id) { index, book in
                                HStack(spacing: 14) {
                                    Text("#\(index + 1)")
                                        .font(.caption.monospacedDigit().weight(.bold))
                                        .foregroundColor(index == 0 ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                                        .frame(width: 28, alignment: .leading)
                                    
                                    BookCoverThumbnail(
                                        imageData: book.coverImageData,
                                        title: book.title,
                                        author: book.author,
                                        colorHex: book.coverColorHex,
                                        iconName: book.coverIcon,
                                        width: 40,
                                        height: 60,
                                        cornerRadius: 4
                                    )
                                    
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(book.title)
                                            .font(.system(.subheadline, design: .serif, weight: .semibold))
                                            .foregroundColor(BookStrideTheme.deepCharcoal)
                                            .lineLimit(2)
                                        
                                        if !book.author.isEmpty {
                                            Text(book.author)
                                                .font(.caption)
                                                .foregroundColor(BookStrideTheme.mutedSlate)
                                                .lineLimit(1)
                                        }
                                        
                                        if !book.tags.isEmpty {
                                            Text(book.tags.prefix(2).map(\.rawValue).joined(separator: " • "))
                                                .font(.caption2)
                                                .foregroundColor(BookStrideTheme.forestGreen)
                                        }
                                    }
                                    
                                    Spacer()
                                    
                                    Button("Start") {
                                        promoteToCurrentlyReading(book)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(BookStrideTheme.forestGreen)
                                    .clipShape(Capsule())
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 4)
                            }
                            .onMove(perform: moveBooks)
                        } header: {
                            Text("Drag handles to prioritize what you'll read next")
                        }
                    }
                    #if os(iOS)
                    .environment(\.editMode, .constant(.active))
                    #endif
                }
            }
            .BookStrideBackground()
            .navigationTitle("Up Next Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(BookStrideTheme.forestGreen)
                }
            }
            .frame(minWidth: 480, idealWidth: 540, minHeight: 420, idealHeight: 540)
        }
    }
    
    private func moveBooks(from source: IndexSet, to destination: Int) {
        var reordered = queuedBooks
        reordered.move(fromOffsets: source, toOffset: destination)
        for (idx, book) in reordered.enumerated() {
            book.queueOrder = idx
            book.updatedAt = Date()
        }
        try? modelContext.save()
    }
    
    private func promoteToCurrentlyReading(_ book: Book) {
        book.status = .currentlyReading
        if book.startDate == nil {
            book.startDate = Date()
        }
        book.queueOrder = nil
        book.updatedAt = Date()
        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
        onStartBook?(book)
        dismiss()
    }
}

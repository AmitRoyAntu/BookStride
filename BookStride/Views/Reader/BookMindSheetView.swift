//
//  BookMindSheetView.swift
//  BookStride
//
//  Spoiler-free reader memory companion ("Where Was I?" recap + "Who Is This?" Cast & Terms)
//  strictly bounded to pages already read.
//

import SwiftUI

public enum BookMindTab: Int, CaseIterable, Identifiable {
    case catchMeUp = 0
    case castAndTerms = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .catchMeUp: return "Where Was I?"
        case .castAndTerms: return "Who Is This?"
        }
    }
}

public struct BookMindSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let bookTitle: String
    let currentPage: Int
    let isDarkTheme: Bool
    @ObservedObject var controller: BookMindController
    @Binding var selectedTab: BookMindTab
    let initialLookupTerm: String?
    let onJumpToPage: (Int) -> Void

    @State private var searchText: String = ""

    private var primaryText: Color {
        isDarkTheme ? .white : BookStrideTheme.deepCharcoal
    }

    private var secondaryText: Color {
        isDarkTheme ? .white.opacity(0.68) : BookStrideTheme.mutedSlate
    }

    private var cardBackground: Color {
        isDarkTheme ? Color.white.opacity(0.08) : Color.black.opacity(0.04)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                spoilerFenceBanner
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)

                Picker("Book Mind Section", selection: $selectedTab) {
                    ForEach(BookMindTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

                Divider()

                if selectedTab == .catchMeUp {
                    catchMeUpContent
                } else {
                    castAndTermsContent
                }
            }
            .navigationTitle("Book Mind")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 520, idealHeight: 620)
        #endif
        .onAppear {
            controller.advanceSpoilerCeiling(to: currentPage, immediate: true)
            if let initial = initialLookupTerm?.trimmingCharacters(in: .whitespacesAndNewlines),
               !initial.isEmpty {
                searchText = initial
                controller.runSearch(query: initial)
            }
        }
    }

    // MARK: - Spoiler-Free Status Header

    private var spoilerFenceBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "shield.lefthalf.filled")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(BookStrideTheme.forestGreen)

            VStack(alignment: .leading, spacing: 1) {
                Text("Spoiler-Free Fence: Pages 1–\(controller.spoilerCeilingPage)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(primaryText)
                Text("Pages after \(controller.spoilerCeilingPage) are never read or shown.")
                    .font(.caption2)
                    .foregroundColor(secondaryText)
            }

            Spacer()

            if controller.isIndexing {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("\(controller.indexedPageCount)/\(controller.spoilerCeilingPage)")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundColor(secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(cardBackground)
                .clipShape(Capsule())
            } else {
                Text("\(controller.indexedPageCount) indexed")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundColor(BookStrideTheme.forestGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(BookStrideTheme.forestGreen.opacity(0.12))
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(BookStrideTheme.forestGreen.opacity(isDarkTheme ? 0.16 : 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Tab 1: Where Was I? (Catch Me Up)

    private var catchMeUpContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let recap = controller.recap {
                    // Header Summary Card
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bookTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(secondaryText)
                            .lineLimit(1)

                        Text(recap.lastReadLabel)
                            .font(.title3.weight(.bold))
                            .foregroundColor(primaryText)

                        Text("Recapping Pages \(recap.windowStartPage)–\(recap.ceilingPage) only")
                            .font(.caption.weight(.medium))
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    // Story / Topic Recap Bullets
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Recent Key Moments", systemImage: "text.book.closed")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(primaryText)
                            Spacer()
                            if recap.indexedWindowPageCount < recap.totalWindowPageCount {
                                Text("\(recap.indexedWindowPageCount)/\(recap.totalWindowPageCount) scanned")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(secondaryText)
                            }
                        }

                        if recap.bullets.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                if controller.isIndexing {
                                    HStack(spacing: 8) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Reading Pages \(recap.windowStartPage)–\(recap.ceilingPage) via offline OCR (Bengali & English)...")
                                            .font(.caption)
                                            .foregroundColor(secondaryText)
                                    }
                                } else {
                                    Text("No dense prose excerpts detected in Pages \(recap.windowStartPage)–\(recap.ceilingPage). Advance a few pages or check Cast & Terms.")
                                        .font(.caption)
                                        .foregroundColor(secondaryText)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            ForEach(recap.bullets) { bullet in
                                Button {
                                    jumpAndClose(to: bullet.page)
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("p. \(bullet.page)")
                                            .font(.caption2.monospacedDigit().weight(.bold))
                                            .foregroundColor(BookStrideTheme.forestGreen)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(BookStrideTheme.forestGreen.opacity(0.14))
                                            .clipShape(Capsule())
                                            .padding(.top, 2)

                                        Text(bullet.text)
                                            .font(.subheadline)
                                            .foregroundColor(primaryText)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)

                                        Image(systemName: "arrow.up.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(secondaryText)
                                            .padding(.top, 4)
                                    }
                                    .padding(12)
                                    .background(cardBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // User's Own Bookmarks / Notes / Highlights
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Your Traces So Far", systemImage: "bookmark.square")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(primaryText)

                        if recap.userTraces.isEmpty {
                            Text("Bookmarks, highlights, margin notes, and saved quotes up to Page \(recap.ceilingPage) will appear here.")
                                .font(.caption)
                                .foregroundColor(secondaryText)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            ForEach(recap.userTraces) { trace in
                                Button {
                                    jumpAndClose(to: trace.pageNumber)
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: trace.kind.iconName)
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(trace.kind == .quote || trace.kind == .markup ? BookStrideTheme.forestGreen : BookStrideTheme.streakAmber)
                                            .frame(width: 24, height: 24)
                                            .background(BookStrideTheme.streakAmber.opacity(0.12))
                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(trace.kind.label) • Page \(trace.pageNumber)")
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(secondaryText)
                                            Text(trace.preview)
                                                .font(.subheadline)
                                                .foregroundColor(primaryText)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }

                                        Spacer()

                                        Image(systemName: "arrow.up.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(secondaryText)
                                    }
                                    .padding(11)
                                    .background(cardBackground)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Tab 2: Who Is This? (Cast & Terms)

    private var castAndTermsContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(secondaryText)
                TextField("Search name, place, or term (EN / বাংলা)...", text: $searchText)
                    .textFieldStyle(.plain)
                    .onChange(of: searchText) { _, newValue in
                        controller.runSearch(query: newValue)
                    }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        controller.runSearch(query: "")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedQuery.count >= 2 {
                        if let found = controller.customLookupResult {
                            entityCard(found, highlightMentions: true)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "magnifyingglass.circle")
                                    .font(.title2)
                                    .foregroundColor(secondaryText)
                                Text("No mentions of \"\(trimmedQuery)\" in Pages 1–\(controller.spoilerCeilingPage)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(primaryText)
                                    .multilineTextAlignment(.center)
                                Text(controller.isIndexing
                                     ? "Still scanning earlier pages via offline OCR..."
                                     : "Book Mind only searches pages you have already read.")
                                    .font(.caption)
                                    .foregroundColor(secondaryText)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(24)
                            .background(cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    } else if controller.entities.isEmpty {
                        VStack(spacing: 10) {
                            if controller.isIndexing {
                                ProgressView()
                                Text("Extracting characters, places & terms from Pages 1–\(controller.spoilerCeilingPage)...")
                                    .font(.subheadline)
                                    .foregroundColor(secondaryText)
                                    .multilineTextAlignment(.center)
                            } else {
                                Image(systemName: "person.2.wave.2")
                                    .font(.title2)
                                    .foregroundColor(secondaryText)
                                Text("No Cast or Key Terms Extracted Yet")
                                    .font(.headline)
                                    .foregroundColor(primaryText)
                                Text("As you read further or search any name above, recurring characters, places, and concepts appear here strictly from pages behind your bookmark.")
                                    .font(.caption)
                                    .foregroundColor(secondaryText)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(28)
                    } else {
                        ForEach(controller.entities) { entity in
                            entityCard(entity, highlightMentions: false)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
    }

    private func entityCard(_ entity: BookMindEntity, highlightMentions: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: entity.kind.iconName)
                    .font(.caption.weight(.bold))
                    .foregroundColor(entity.kind == .person ? BookStrideTheme.forestGreen : secondaryText)
                    .frame(width: 26, height: 26)
                    .background(BookStrideTheme.forestGreen.opacity(0.12))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 1) {
                    Text(entity.displayName)
                        .font(.headline)
                        .foregroundColor(primaryText)
                    Text("\(entity.kind.displayName) • \(entity.mentionCount) mention\(entity.mentionCount == 1 ? "" : "s") across \(entity.appearancePages.count) page\(entity.appearancePages.count == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundColor(secondaryText)
                }

                Spacer()

                Button {
                    jumpAndClose(to: entity.firstAppearancePage)
                } label: {
                    HStack(spacing: 4) {
                        Text("First: p. \(entity.firstAppearancePage)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(BookStrideTheme.forestGreen)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Teleport to first appearance on Page \(entity.firstAppearancePage)")
            }

            if highlightMentions {
                ForEach(entity.mentions.prefix(6)) { mention in
                    Button {
                        jumpAndClose(to: mention.page)
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Text("p. \(mention.page)")
                                .font(.caption2.monospacedDigit().weight(.bold))
                                .foregroundColor(BookStrideTheme.forestGreen)
                            Text(mention.snippet)
                                .font(.caption)
                                .foregroundColor(primaryText)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(8)
                        .background(isDarkTheme ? Color.white.opacity(0.05) : Color.white.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                if !entity.firstAppearanceSnippet.isEmpty {
                    Text(entity.firstAppearanceSnippet)
                        .font(.subheadline)
                        .foregroundColor(primaryText.opacity(0.92))
                        .lineLimit(3)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(entity.appearancePages, id: \.self) { page in
                            Button {
                                jumpAndClose(to: page)
                            } label: {
                                Text("p. \(page)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundColor(page == entity.firstAppearancePage ? BookStrideTheme.forestGreen : primaryText)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(isDarkTheme ? Color.white.opacity(0.08) : Color.white.opacity(0.8))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func jumpAndClose(to page: Int) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            onJumpToPage(page)
        }
    }
}

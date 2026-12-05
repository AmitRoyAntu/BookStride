//
//  ReadingWrappedCardView.swift
//  BookStride
//
//  Editorial Reading Wrapped share card supporting Instagram Stories (9:16)
//  and Square Posts (1:1). Showcases featured book cover artwork, fanned book
//  collections, and verified reading statistics rendered off-screen cleanly.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Card Configuration Types

public enum WrappedCardFormat: String, CaseIterable, Identifiable {
    case story = "Story (9:16)"
    case post = "Square (1:1)"
    
    public var id: String { rawValue }
    
    public var designSize: CGSize {
        switch self {
        case .story: return CGSize(width: 360, height: 640)
        case .post: return CGSize(width: 400, height: 400)
        }
    }
    
    public var renderScale: CGFloat {
        switch self {
        case .story: return 3.0 // 1080 x 1920 px
        case .post: return 2.7  // 1080 x 1080 px
        }
    }
}

public enum WrappedThemeStyle: String, CaseIterable, Identifiable {
    case forest = "Forest Green"
    case ivory = "Warm Ivory"
    case obsidian = "Midnight Ink"
    case terracotta = "Terracotta"
    
    public var id: String { rawValue }
    
    public var isDark: Bool {
        self != .ivory
    }
    
    public var swatchColor: Color {
        switch self {
        case .forest: return Color(red: 24/255, green: 52/255, blue: 38/255)
        case .ivory: return Color(red: 245/255, green: 239/255, blue: 226/255)
        case .obsidian: return Color(red: 22/255, green: 24/255, blue: 30/255)
        case .terracotta: return Color(red: 92/255, green: 38/255, blue: 32/255)
        }
    }
    
    var backgroundGradientColors: [Color] {
        switch self {
        case .forest:
            return [
                Color(red: 20/255, green: 42/255, blue: 31/255),
                Color(red: 13/255, green: 29/255, blue: 21/255)
            ]
        case .ivory:
            return [
                Color(red: 251/255, green: 248/255, blue: 241/255),
                Color(red: 241/255, green: 234/255, blue: 220/255)
            ]
        case .obsidian:
            return [
                Color(red: 22/255, green: 24/255, blue: 30/255),
                Color(red: 13/255, green: 14/255, blue: 18/255)
            ]
        case .terracotta:
            return [
                Color(red: 66/255, green: 30/255, blue: 25/255),
                Color(red: 36/255, green: 17/255, blue: 15/255)
            ]
        }
    }
    
    var cardSurfaceColor: Color {
        switch self {
        case .forest: return Color.white.opacity(0.075)
        case .ivory: return Color.white.opacity(0.88)
        case .obsidian: return Color.white.opacity(0.065)
        case .terracotta: return Color.white.opacity(0.08)
        }
    }
    
    var elevatedSurfaceColor: Color {
        switch self {
        case .forest: return Color.white.opacity(0.11)
        case .ivory: return Color.white
        case .obsidian: return Color.white.opacity(0.095)
        case .terracotta: return Color.white.opacity(0.115)
        }
    }
    
    var cardBorderColor: Color {
        switch self {
        case .ivory: return Color(red: 214/255, green: 206/255, blue: 192/255)
        default: return Color.white.opacity(0.14)
        }
    }
    
    var primaryTextColor: Color {
        switch self {
        case .ivory: return Color(red: 30/255, green: 28/255, blue: 25/255)
        default: return Color(red: 248/255, green: 246/255, blue: 240/255)
        }
    }
    
    var secondaryTextColor: Color {
        switch self {
        case .forest: return Color(red: 189/255, green: 204/255, blue: 194/255)
        case .ivory: return Color(red: 108/255, green: 102/255, blue: 93/255)
        case .obsidian: return Color(red: 174/255, green: 180/255, blue: 192/255)
        case .terracotta: return Color(red: 222/255, green: 197/255, blue: 188/255)
        }
    }
    
    var accentColor: Color {
        switch self {
        case .forest: return Color(red: 228/255, green: 188/255, blue: 120/255)
        case .ivory: return Color(red: 39/255, green: 84/255, blue: 62/255)
        case .obsidian: return Color(red: 232/255, green: 196/255, blue: 132/255)
        case .terracotta: return Color(red: 238/255, green: 190/255, blue: 122/255)
        }
    }
    
    var secondaryRuleColor: Color {
        switch self {
        case .ivory: return Color(red: 178/255, green: 136/255, blue: 76/255)
        default: return accentColor
        }
    }
}

public struct WrappedCardCustomization: Equatable {
    public var format: WrappedCardFormat
    public var theme: WrappedThemeStyle
    public var showCovers: Bool
    public var showMostRead: Bool
    public var showHighlights: Bool
    public var showLongestSession: Bool
    
    public init(
        format: WrappedCardFormat = .story,
        theme: WrappedThemeStyle = .forest,
        showCovers: Bool = true,
        showMostRead: Bool = true,
        showHighlights: Bool = true,
        showLongestSession: Bool = true
    ) {
        self.format = format
        self.theme = theme
        self.showCovers = showCovers
        self.showMostRead = showMostRead
        self.showHighlights = showHighlights
        self.showLongestSession = showLongestSession
    }
}

// MARK: - Editorial Reading Wrapped Share Card

public struct ReadingWrappedCardView: View {
    public let monthlyData: MonthlyWrappedData?
    public let yearlyData: YearlyWrappedData?
    public let config: WrappedCardCustomization
    
    public init(
        monthlyData: MonthlyWrappedData? = nil,
        yearlyData: YearlyWrappedData? = nil,
        config: WrappedCardCustomization
    ) {
        self.monthlyData = monthlyData
        self.yearlyData = yearlyData
        self.config = config
    }
    
    private var isMonthly: Bool {
        monthlyData != nil
    }
    
    private var theme: WrappedThemeStyle {
        config.theme
    }
    
    public var body: some View {
        Group {
            if config.format == .story {
                storyLayout
            } else {
                squarePostLayout
            }
        }
        .frame(width: config.format.designSize.width, height: config.format.designSize.height)
        .background(cardBackdrop)
        .overlay(editorialBorderFrame)
        .clipped()
    }
    
    // MARK: - Atmospheric Backdrop & Frame
    
    private var cardBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: theme.backgroundGradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            
            // Atmospheric aura tinted from the featured book cover
            if let auraColor = featuredAuraColor {
                RadialGradient(
                    colors: [
                        auraColor.opacity(theme.isDark ? 0.34 : 0.14),
                        auraColor.opacity(theme.isDark ? 0.10 : 0.04),
                        Color.clear
                    ],
                    center: .init(x: 0.25, y: 0.22),
                    startRadius: 12,
                    endRadius: 340
                )
            }
            
            // Soft blurred cover color wash when actual cover artwork exists
            if let coverData = featuredBook?.coverImageData {
                ambientCoverWash(imageData: coverData)
            }
            
            // Secondary subtle golden corner warmth
            RadialGradient(
                colors: [theme.accentColor.opacity(theme.isDark ? 0.12 : 0.08), Color.clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 320
            )
        }
    }
    
    @ViewBuilder
    private func ambientCoverWash(imageData: Data) -> some View {
        #if canImport(UIKit)
        if let uiImage = UIImage(data: imageData) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: config.format.designSize.width, height: config.format.designSize.height)
                .scaleEffect(1.2)
                .blur(radius: 44)
                .opacity(theme.isDark ? 0.15 : 0.07)
                .clipped()
        }
        #elseif canImport(AppKit)
        if let nsImage = NSImage(data: imageData) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: config.format.designSize.width, height: config.format.designSize.height)
                .scaleEffect(1.2)
                .blur(radius: 44)
                .opacity(theme.isDark ? 0.15 : 0.07)
                .clipped()
        }
        #endif
    }
    
    private var editorialBorderFrame: some View {
        let inset: CGFloat = config.format == .story ? 10 : 9
        let radius: CGFloat = config.format == .story ? 14 : 12
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(theme.cardBorderColor.opacity(0.85), lineWidth: 0.9)
            .padding(inset)
    }
    
    // MARK: - Story (9:16) Layout (360 x 640)
    
    private var storyLayout: some View {
        VStack(spacing: 0) {
            // Editorial Masthead
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    Rectangle()
                        .fill(theme.secondaryRuleColor.opacity(0.55))
                        .frame(width: 18, height: 1)
                    
                    Text("BOOKSTRIDE · \(isMonthly ? "MONTHLY WRAPPED" : "YEAR IN BOOKS")")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .tracking(1.8)
                        .foregroundColor(theme.accentColor)
                    
                    Rectangle()
                        .fill(theme.secondaryRuleColor.opacity(0.55))
                        .frame(width: 18, height: 1)
                }
                
                Text(cardTitle)
                    .font(.system(size: 27, weight: .bold, design: .serif))
                    .foregroundColor(theme.primaryTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 18)
                
                Text(storySubtitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(theme.secondaryTextColor)
            }
            .padding(.top, 24)
            .padding(.bottom, 12)
            
            // Hero Book Cover Stage
            if let featured = featuredBook, (config.showCovers || config.showMostRead) {
                storyHeroStage(featured: featured)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 11)
            }
            
            // Companion Book Shelf Strip (when 2+ distinct books exist and not already fanned above)
            if config.showCovers && config.showMostRead && !companionShelfBooks.isEmpty {
                storyCompanionShelf
                    .padding(.bottom, 12)
            }
            
            // 2x2 Metrics Grid
            storyMetricsGrid
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            
            // Highlight / Milestones Pull-Quote
            if config.showHighlights {
                storyHighlightBanner
                    .padding(.horizontal, 20)
            }
            
            Spacer(minLength: 10)
            
            cardFooter(horizontalPadding: 22, bottomPadding: 18, fontSize: 9.5)
        }
    }
    
    @ViewBuilder
    private func storyHeroStage(featured: WrappedBookSummary) -> some View {
        let isSingleBookShowcase = companionShelfBooks.isEmpty
        let coverW: CGFloat = isSingleBookShowcase ? 104 : 86
        let coverH: CGFloat = isSingleBookShowcase ? 156 : 128
        
        if !config.showMostRead && config.showCovers {
            // Cover-first gallery layout when user hides "Most-Read" stats
            VStack(spacing: 8) {
                if !companionShelfBooks.isEmpty {
                    fannedBookCluster(
                        hero: featured,
                        companions: companionShelfBooks,
                        heroWidth: 92,
                        heroHeight: 136
                    )
                } else {
                    heroCoverView(for: featured, width: coverW, height: coverH, radius: 7)
                }
                
                Text(featured.title)
                    .font(.system(size: 14, weight: .bold, design: .serif))
                    .foregroundColor(theme.primaryTextColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(editorialSurface(cornerRadius: 16, elevated: true))
        } else {
            HStack(alignment: .center, spacing: 14) {
                heroCoverView(for: featured, width: coverW, height: coverH, radius: 6)
                
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Image(systemName: isMostReadMatch(featured) ? "crown.fill" : "book.fill")
                            .font(.system(size: 9.5))
                        Text(isMostReadMatch(featured) ? "MOST READ BOOK" : "FEATURED READ")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(1.1)
                    }
                    .foregroundColor(theme.accentColor)
                    
                    Text(featured.title)
                        .font(.system(size: 16, weight: .bold, design: .serif))
                        .foregroundColor(theme.primaryTextColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    
                    if !featured.author.isEmpty {
                        Text(featured.author)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(theme.secondaryTextColor)
                            .lineLimit(1)
                    }
                    
                    bookStatsPills(for: featured)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(editorialSurface(cornerRadius: 16, elevated: true))
        }
    }
    
    private var storyCompanionShelf: some View {
        let maxVisible = companionShelfBooks.count > 5 ? 4 : 5
        let booksToShow = Array(companionShelfBooks.prefix(maxVisible))
        let overflowCount = max(0, companionShelfBooks.count - booksToShow.count)
        
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(completedBooksCount > 0 ? "ALSO ON YOUR SHELF" : "BOOKS EXPLORED")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tracking(1.3)
                    .foregroundColor(theme.accentColor)
                Spacer()
                Text("\(allPeriodBooks.count) \(allPeriodBooks.count == 1 ? "book" : "books")")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.secondaryTextColor)
            }
            
            HStack(spacing: 10) {
                ForEach(booksToShow) { book in
                    BookCoverThumbnail(
                        imageData: book.coverImageData,
                        title: book.title,
                        author: book.author,
                        colorHex: book.coverColorHex,
                        iconName: book.coverIcon,
                        width: 50,
                        height: 75,
                        cornerRadius: 4
                    )
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.36 : 0.16), radius: 4, x: 1, y: 2)
                }
                
                if overflowCount > 0 {
                    overflowCoverTile(count: overflowCount, width: 50, height: 75)
                }
            }
            .frame(maxWidth: .infinity, alignment: booksToShow.count >= 4 ? .center : .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(editorialSurface(cornerRadius: 14, elevated: false))
        .padding(.horizontal, 20)
    }
    
    private var storyMetricsGrid: some View {
        let fourthTitle = isMonthly
            ? (config.showLongestSession ? "LONGEST FOCUS" : "PAGES READ")
            : "PEAK MONTH"
        let fourthValue = isMonthly
            ? (config.showLongestSession ? longestSessionFormatted : pagesReadFormatted)
            : peakMonthFormatted
        let fourthIcon = isMonthly
            ? (config.showLongestSession ? "flame.fill" : "book.pages.fill")
            : "chart.line.uptrend.xyaxis"
        
        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
            spacing: 10
        ) {
            metricTile(title: "READING TIME", value: totalReadingFormatted, icon: "clock.fill")
            metricTile(title: "COMPLETED", value: completedValueLabel, icon: "checkmark.seal.fill")
            metricTile(title: "READING DAYS", value: readingDaysFormatted, icon: "calendar")
            metricTile(title: fourthTitle, value: fourthValue, icon: fourthIcon)
        }
    }
    
    private var storyHighlightBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(theme.accentColor)
                .frame(width: 2.5)
                .padding(.vertical, 2)
            
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10))
                        .foregroundColor(theme.accentColor)
                    Text(isMonthly ? "MONTHLY HIGHLIGHT" : "ANNUAL MILESTONES")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .tracking(1.2)
                        .foregroundColor(theme.accentColor)
                }
                
                if isMonthly {
                    Text(monthlyData?.dataGroundedHighlight ?? "")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(theme.primaryTextColor)
                        .lineSpacing(2)
                        .lineLimit(3)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array((yearlyData?.milestones.prefix(2) ?? []).enumerated()), id: \.offset) { _, milestone in
                            Text("• \(milestone)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(theme.primaryTextColor)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(editorialSurface(cornerRadius: 13, elevated: false))
    }
    
    // MARK: - Square Post (1:1) Layout (400 x 400)
    
    private var squarePostLayout: some View {
        VStack(spacing: 10) {
            // Header
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("BOOKSTRIDE · \(isMonthly ? "WRAPPED" : "YEAR IN BOOKS")")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.6)
                        .foregroundColor(theme.accentColor)
                    
                    Text(cardTitle)
                        .font(.system(size: 22, weight: .bold, design: .serif))
                        .foregroundColor(theme.primaryTextColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                
                Spacer()
                
                headerSummaryPill
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            
            // Centerpiece Book Cover Showcase Stage
            if let featured = featuredBook, (config.showCovers || config.showMostRead) {
                squareCoverStage(featured: featured)
                    .padding(.horizontal, 20)
            } else {
                // Balanced stats-only hero when covers & most-read are hidden
                VStack(spacing: 6) {
                    Text("TOTAL IMMERSION")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundColor(theme.accentColor)
                    Text(totalReadingFormatted)
                        .font(.system(size: 38, weight: .bold, design: .serif))
                        .foregroundColor(theme.primaryTextColor)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(editorialSurface(cornerRadius: 16, elevated: true))
                .padding(.horizontal, 20)
            }
            
            // Compact Metrics Strip
            HStack(spacing: 8) {
                compactMetricCell(title: "TIME READ", value: totalReadingFormatted)
                compactMetricCell(title: "DAYS", value: readingDaysFormatted)
                compactMetricCell(
                    title: isMonthly ? "LONGEST" : "PEAK MONTH",
                    value: isMonthly ? longestSessionFormatted : peakMonthFormatted
                )
            }
            .padding(.horizontal, 20)
            
            // Highlights Strip
            if config.showHighlights {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(theme.accentColor)
                        .frame(width: 2.5)
                        .padding(.vertical, 2)
                    
                    Text(summaryHighlightText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(theme.primaryTextColor)
                        .lineSpacing(2)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(editorialSurface(cornerRadius: 12, elevated: false))
                .padding(.horizontal, 20)
            }
            
            Spacer(minLength: 4)
            
            cardFooter(horizontalPadding: 20, bottomPadding: 15, fontSize: 9)
        }
    }
    
    @ViewBuilder
    private func squareCoverStage(featured: WrappedBookSummary) -> some View {
        let companions = config.showCovers ? companionShelfBooks : []
        
        if !config.showMostRead && config.showCovers {
            // Centered showcase shelf when Most Read label is disabled
            VStack(spacing: 10) {
                if !companions.isEmpty {
                    let maxSlots = allPeriodBooks.count > 4 ? 3 : 4
                    HStack(spacing: 10) {
                        ForEach(Array(allPeriodBooks.prefix(maxSlots))) { book in
                            BookCoverThumbnail(
                                imageData: book.coverImageData,
                                title: book.title,
                                author: book.author,
                                colorHex: book.coverColorHex,
                                iconName: book.coverIcon,
                                width: 64,
                                height: 96,
                                cornerRadius: 5
                            )
                            .shadow(color: Color.black.opacity(theme.isDark ? 0.36 : 0.16), radius: 5, x: 1, y: 3)
                        }
                        if allPeriodBooks.count > maxSlots {
                            overflowCoverTile(count: allPeriodBooks.count - maxSlots, width: 64, height: 96)
                        }
                    }
                } else {
                    heroCoverView(for: featured, width: 82, height: 122, radius: 6)
                }
                
                Text(allPeriodBooks.count > 1 ? "\(allPeriodBooks.count) Books in This Chapter" : featured.title)
                    .font(.system(size: 12, weight: .semibold, design: .serif))
                    .foregroundColor(theme.primaryTextColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 12)
            .background(editorialSurface(cornerRadius: 16, elevated: true))
        } else {
            HStack(alignment: .center, spacing: 14) {
                // Hero cover OR hero + fanned companion stack
                if !companions.isEmpty {
                    fannedBookCluster(
                        hero: featured,
                        companions: companions,
                        heroWidth: 92,
                        heroHeight: 136
                    )
                } else {
                    heroCoverView(for: featured, width: 96, height: 142, radius: 6)
                }
                
                // Top / Featured Book Metadata
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: isMostReadMatch(featured) ? "crown.fill" : "book.closed.fill")
                            .font(.system(size: 9))
                        Text(isMostReadMatch(featured) ? "TOP READ" : "FEATURED BOOK")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .tracking(1.1)
                    }
                    .foregroundColor(theme.accentColor)
                    
                    Text(featured.title)
                        .font(.system(size: 16, weight: .bold, design: .serif))
                        .foregroundColor(theme.primaryTextColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    
                    if !featured.author.isEmpty {
                        Text(featured.author)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(theme.secondaryTextColor)
                            .lineLimit(1)
                    }
                    
                    bookStatsPills(for: featured)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(editorialSurface(cornerRadius: 16, elevated: true))
        }
    }
    
    // MARK: - Reusable Cover & Metric Components
    
    private func heroCoverView(
        for book: WrappedBookSummary,
        width: CGFloat,
        height: CGFloat,
        radius: CGFloat
    ) -> some View {
        ZStack {
            // Subtle warm halo behind cover
            RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
                .fill(coverBaseColor(for: book).opacity(theme.isDark ? 0.36 : 0.16))
                .frame(width: width + 8, height: height + 8)
                .blur(radius: 8)
            
            BookCoverThumbnail(
                imageData: book.coverImageData,
                title: book.title,
                author: book.author,
                colorHex: book.coverColorHex,
                iconName: book.coverIcon,
                width: width,
                height: height,
                cornerRadius: radius
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(Color.white.opacity(theme.isDark ? 0.22 : 0.35), lineWidth: 0.7)
            )
            .shadow(color: Color.black.opacity(theme.isDark ? 0.45 : 0.22), radius: 9, x: 2, y: 5)
        }
    }
    
    private func fannedBookCluster(
        hero: WrappedBookSummary,
        companions: [WrappedBookSummary],
        heroWidth: CGFloat,
        heroHeight: CGFloat
    ) -> some View {
        let backBooks = Array(companions.prefix(2))
        let extraCount = companions.count - backBooks.count
        let clusterWidth = heroWidth + CGFloat(backBooks.count) * 18 + (backBooks.isEmpty ? 0 : 8)
        
        return ZStack(alignment: .leading) {
            ForEach(Array(backBooks.enumerated().reversed()), id: \.element.id) { index, book in
                let offsetX = CGFloat(index + 1) * 19
                let angle = Double(index + 1) * 5.0
                let scale = index == 0 ? 0.90 : 0.82
                
                BookCoverThumbnail(
                    imageData: book.coverImageData,
                    title: book.title,
                    author: book.author,
                    colorHex: book.coverColorHex,
                    iconName: book.coverIcon,
                    width: heroWidth,
                    height: heroHeight,
                    cornerRadius: 5
                )
                .scaleEffect(scale, anchor: .bottom)
                .rotationEffect(.degrees(angle), anchor: .bottomLeading)
                .offset(x: offsetX, y: CGFloat(index + 1) * 1.5)
                .opacity(index == 0 ? 0.94 : 0.84)
                .shadow(color: Color.black.opacity(theme.isDark ? 0.38 : 0.16), radius: 5, x: 1, y: 2)
                .zIndex(Double(2 - index))
            }
            
            heroCoverView(for: hero, width: heroWidth, height: heroHeight, radius: 6)
                .zIndex(5)
            
            if extraCount > 0 {
                Text("+\(extraCount)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(theme.isDark ? Color.black : Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(theme.accentColor)
                    )
                    .shadow(color: Color.black.opacity(0.25), radius: 3, x: 0, y: 1)
                    .offset(x: clusterWidth - 26, y: (heroHeight * 0.5) - 10)
                    .zIndex(10)
            }
        }
        .frame(width: clusterWidth, height: heroHeight + 6, alignment: .leading)
    }
    
    @ViewBuilder
    private func bookStatsPills(for book: WrappedBookSummary) -> some View {
        let items: [String] = {
            var parts: [String] = []
            if book.totalActiveSeconds > 0 {
                parts.append(Formatters.formatDuration(seconds: book.totalActiveSeconds, style: .short))
            }
            if book.pagesRead > 0 {
                parts.append("\(book.pagesRead) pgs")
            }
            return parts
        }()
        
        if !items.isEmpty || (book.rating ?? 0) > 0 {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(theme.primaryTextColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(theme.cardSurfaceColor)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .stroke(theme.cardBorderColor, lineWidth: 0.75)
                                )
                        )
                }
                
                if let rating = book.rating, rating > 0 {
                    HStack(spacing: 1.5) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8.5))
                        Text("\(rating)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(theme.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(theme.accentColor.opacity(theme.isDark ? 0.16 : 0.12))
                    )
                }
            }
        }
    }
    
    private var headerSummaryPill: some View {
        let label = completedBooksCount > 0
            ? "\(completedBooksCount) Finished"
            : "\(allPeriodBooks.count) \(allPeriodBooks.count == 1 ? "Book" : "Books")"
        return Text(label)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundColor(theme.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(theme.cardSurfaceColor)
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(theme.cardBorderColor, lineWidth: 0.9)
                    )
            )
    }
    
    private func overflowCoverTile(count: Int, width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(theme.cardSurfaceColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(theme.cardBorderColor, lineWidth: 0.9)
                )
                .frame(width: width, height: height)
            
            VStack(spacing: 2) {
                Text("+\(count)")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(theme.accentColor)
                Text("MORE")
                    .font(.system(size: 7.5, weight: .heavy, design: .monospaced))
                    .foregroundColor(theme.secondaryTextColor)
            }
        }
    }
    
    private func metricTile(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundColor(theme.accentColor)
                
                Text(title)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundColor(theme.secondaryTextColor)
            }
            
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .foregroundColor(theme.primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(editorialSurface(cornerRadius: 12, elevated: false))
    }
    
    private func compactMetricCell(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundColor(theme.secondaryTextColor)
            
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundColor(theme.primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 5)
        .background(editorialSurface(cornerRadius: 11, elevated: false))
    }
    
    private func cardFooter(horizontalPadding: CGFloat, bottomPadding: CGFloat, fontSize: CGFloat) -> some View {
        HStack {
            Text("Personal Reading Companion")
                .font(.system(size: fontSize, weight: .medium))
                .foregroundColor(theme.secondaryTextColor)
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "book.pages")
                    .font(.system(size: fontSize, weight: .semibold))
                Text("bookstride.app")
                    .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
            }
            .foregroundColor(theme.accentColor)
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.bottom, bottomPadding)
    }
    
    private func editorialSurface(cornerRadius: CGFloat, elevated: Bool) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(elevated ? theme.elevatedSurfaceColor : theme.cardSurfaceColor)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(theme.cardBorderColor, lineWidth: 0.9)
            )
    }
    
    // MARK: - Computed Properties
    
    private var cardTitle: String {
        if let m = monthlyData {
            return m.title
        } else if let y = yearlyData {
            return "\(y.year)"
        }
        return "Reading Wrapped"
    }
    
    private var storySubtitle: String {
        if isMonthly {
            let count = allPeriodBooks.count
            return count > 0
                ? "\(count) \(count == 1 ? "Book" : "Books") in Your Chapter"
                : "Monthly Reading Recap"
        } else {
            return yearlyData.map { "\($0.year) Annual Reading Journey" } ?? "Annual Reading Journey"
        }
    }
    
    private var totalReadingFormatted: String {
        let secs = isMonthly ? (monthlyData?.totalReadingSeconds ?? 0) : (yearlyData?.totalReadingSeconds ?? 0)
        return Formatters.formatDuration(seconds: secs, style: .short)
    }
    
    private var completedBooksCount: Int {
        if let m = monthlyData {
            return m.completedBooks.count
        } else if let y = yearlyData {
            return y.uniqueBooksCompleted.count
        }
        return 0
    }
    
    private var completedValueLabel: String {
        "\(completedBooksCount) \(completedBooksCount == 1 ? "Book" : "Books")"
    }
    
    private var readingDaysFormatted: String {
        if let m = monthlyData {
            return "\(m.readingDaysCount)/\(m.totalDaysInMonth)"
        } else if let y = yearlyData {
            return "\(y.readingDaysCount) Days"
        }
        return "0 Days"
    }
    
    private var longestSessionFormatted: String {
        let secs = monthlyData?.longestSessionSeconds ?? 0
        guard secs > 0 else { return "0m" }
        return Formatters.formatDuration(seconds: secs, style: .short)
    }
    
    private var pagesReadFormatted: String {
        let pages = monthlyData?.totalPagesRead ?? 0
        return "\(pages)"
    }
    
    private var peakMonthFormatted: String {
        if let peak = yearlyData?.mostProductiveMonthName, !peak.isEmpty {
            return peak
        }
        return "None"
    }
    
    /// Unified, deduplicated book list prioritized by most-read, completed, and active books.
    private var allPeriodBooks: [WrappedBookSummary] {
        var seenIds = Set<UUID>()
        var result: [WrappedBookSummary] = []
        
        func appendUnique(_ book: WrappedBookSummary?) {
            guard let book, !seenIds.contains(book.id) else { return }
            seenIds.insert(book.id)
            result.append(book)
        }
        
        if let m = monthlyData {
            appendUnique(m.mostReadBook)
            m.completedBooks.forEach { appendUnique($0) }
            m.activeBooks.forEach { appendUnique($0) }
        } else if let y = yearlyData {
            appendUnique(y.mostReadBook)
            y.uniqueBooksCompleted.forEach { appendUnique($0) }
            y.activeBooks.forEach { appendUnique($0) }
        }
        
        return result
    }
    
    private var mostReadBook: WrappedBookSummary? {
        isMonthly ? monthlyData?.mostReadBook : yearlyData?.mostReadBook
    }
    
    private var featuredBook: WrappedBookSummary? {
        mostReadBook ?? allPeriodBooks.first
    }
    
    private var companionShelfBooks: [WrappedBookSummary] {
        guard let heroId = featuredBook?.id else { return allPeriodBooks }
        return allPeriodBooks.filter { $0.id != heroId }
    }
    
    private var featuredAuraColor: Color? {
        guard let book = featuredBook else { return nil }
        return coverBaseColor(for: book)
    }
    
    private func coverBaseColor(for book: WrappedBookSummary) -> Color {
        BookStrideTheme.bookCoverColors[book.coverColorHex] ?? theme.accentColor
    }
    
    private func isMostReadMatch(_ book: WrappedBookSummary) -> Bool {
        guard let top = mostReadBook else { return false }
        return top.id == book.id && config.showMostRead
    }
    
    private var summaryHighlightText: String {
        if let m = monthlyData {
            return m.dataGroundedHighlight
        } else if let y = yearlyData {
            return y.milestones.first ?? "Focused reading in \(y.year)."
        }
        return "Your personal reading recap."
    }
}

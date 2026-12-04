//
//  InsightsView.swift
//  BookStride
//
//  Rich analytics dashboard on iPad & macOS with two-tier summary,
//  interactive Swift Charts, streaks, and habits.
//

import SwiftUI
import SwiftData

public struct InsightsView: View {
    @Query private var allSessions: [ReadingSession]
    @Query private var allBooks: [Book]
    @Query private var allJournalEntries: [JournalEntry]
    @Query private var goals: [ReadingGoal]
    
    @AppStorage(Formatters.preferredDurationStyleKey) private var durationStyleRaw: String = "full"
    @State private var selectedFilter: TimeFilter = .last30Days
    
    public init() {}
    
    private var dailyGoalMinutes: Int {
        goals.first?.dailyMinutes ?? 30
    }
    
    public var body: some View {
        let sessionDTOs = allSessions.map { s in
            ReadingSessionDTO(
                id: s.id,
                bookId: s.book?.id,
                startedAt: s.startedAt,
                endedAt: s.endedAt,
                status: s.statusRawValue,
                accumulatedActiveSeconds: s.accumulatedActiveSeconds,
                pausedDurationSeconds: s.pausedDurationSeconds,
                startPage: s.startPage,
                endPage: s.endPage,
                notes: s.notes
            )
        }
        
        let bookDTOs = allBooks.map { b in
            BookDTO(
                id: b.id,
                title: b.title,
                author: b.author,
                coverColorHex: b.coverColorHex,
                coverIcon: b.coverIcon,
                totalPages: b.totalPages,
                currentPage: b.currentPage,
                status: b.statusRawValue,
                startDate: b.startDate,
                finishDate: b.finishDate,
                rating: b.rating
            )
        }
        
        let journalDTOs = allJournalEntries.map { j in
            JournalEntryDTO(
                id: j.id,
                bookId: j.book?.id,
                content: j.content,
                entryType: j.entryTypeRawValue,
                pageNumber: j.pageNumber,
                isFavorite: j.isFavorite,
                createdAt: j.createdAt,
                updatedAt: j.updatedAt
            )
        }
        
        let analytics = ReadingStatisticsService.computeAnalytics(
            sessions: sessionDTOs,
            books: bookDTOs,
            filter: selectedFilter,
            dailyGoalMinutes: dailyGoalMinutes
        )
        
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Time Filter Pills & Quick Destinations
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        timeFilterPicker
                        Spacer()
                        readingWrappedButton
                        sessionLogsButton
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        timeFilterPicker
                        HStack(spacing: 12) {
                            readingWrappedButton
                            sessionLogsButton
                        }
                    }
                }
                .padding(.horizontal, 24)
                
                // Reading Wrapped Showcase Banner
                readingWrappedShowcaseCard
                    .padding(.horizontal, 24)
                
                // Yearly Reading Challenge Card (when configured)
                if let yearlyTarget = goals.first?.yearlyBookTarget, yearlyTarget > 0 {
                    let yearlyProgress = ReadingStatisticsService.computeYearlyChallengeProgress(
                        books: bookDTOs,
                        sessions: sessionDTOs,
                        targetBooks: yearlyTarget
                    )
                    YearlyReadingChallengeCard(progress: yearlyProgress)
                        .padding(.horizontal, 24)
                }
                
                // Tier 1: Two Featured Hero Summary Tiles
                heroInsightsSummaryRow(summary: analytics.summary)
                    .padding(.horizontal, 24)
                
                // Tier 2: Compact Secondary Inset Strip
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 190, maximum: 300), spacing: 12)],
                    spacing: 12
                ) {
                    MetricCard(
                        title: "Reading Today",
                        value: Formatters.formatPreferredDuration(seconds: analytics.summary.readingSecondsToday, overrideRawStyle: durationStyleRaw),
                        subtitle: "Goal: \(dailyGoalMinutes)m",
                        iconName: "sun.max.fill",
                        accentColor: BookStrideTheme.forestGreen,
                        surfaceTier: .inset
                    )
                    
                    MetricCard(
                        title: "This Week",
                        value: Formatters.formatPreferredDuration(seconds: analytics.summary.readingSecondsThisWeek, overrideRawStyle: durationStyleRaw),
                        subtitle: "Active local week",
                        iconName: "calendar.badge.clock",
                        accentColor: BookStrideTheme.forestGreenLight,
                        surfaceTier: .inset
                    )
                    
                    MetricCard(
                        title: "This Month",
                        value: Formatters.formatPreferredDuration(seconds: analytics.summary.readingSecondsThisMonth, overrideRawStyle: durationStyleRaw),
                        subtitle: "Active local month",
                        iconName: "calendar",
                        accentColor: BookStrideTheme.forestGreenLight,
                        surfaceTier: .inset
                    )
                    
                    MetricCard(
                        title: "Sessions Completed",
                        value: "\(analytics.summary.totalSessionsCount)",
                        subtitle: "Avg: \(Formatters.formatPreferredDuration(seconds: analytics.summary.averageSessionSeconds, overrideRawStyle: durationStyleRaw))",
                        iconName: "book.pages.fill",
                        accentColor: BookStrideTheme.forestGreen,
                        surfaceTier: .inset
                    )
                }
                .padding(.horizontal, 24)
                
                // Interactive Daily Reading Chart (Last 7 days)
                DailyReadingBarChart(
                    points: analytics.dailyPoints,
                    goalMinutes: Double(dailyGoalMinutes)
                )
                .padding(.horizontal, 24)
                
                // Goal Consistency Breakdown
                GoalConsistencyCard(
                    summary: analytics.summary,
                    dailyPoints: analytics.dailyPoints,
                    dailyGoalMinutes: dailyGoalMinutes
                )
                .padding(.horizontal, 24)
                
                // Side-by-side interactive trends on iPad/macOS
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) {
                        WeeklyTrendChart(points: analytics.weeklyTrend)
                        MonthlyActivityChart(points: analytics.monthlyActivity)
                    }
                    VStack(spacing: 20) {
                        WeeklyTrendChart(points: analytics.weeklyTrend)
                        MonthlyActivityChart(points: analytics.monthlyActivity)
                    }
                }
                .padding(.horizontal, 24)
                
                // GitHub-style Reading Consistency Heatmap
                ReadingCalendarHeatmap(
                    sessions: sessionDTOs,
                    books: bookDTOs,
                    journalEntries: journalDTOs,
                    dailyGoalMinutes: dailyGoalMinutes
                )
                .padding(.horizontal, 24)
                
                // Book Distribution Breakdown
                BookTimeDistributionChart(distribution: analytics.bookDistribution)
                    .padding(.horizontal, 24)
            }
            .padding(.vertical, 20)
        }
        .BookStrideBackground()
        .navigationTitle("Insights")
        .animation(BookStrideMotion.snappy, value: selectedFilter)
    }
    
    private func heroInsightsSummaryRow(summary: InsightsAnalyticsSummary) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                focusVolumeHeroCard(summary: summary)
                habitMomentumHeroCard(summary: summary)
            }
            
            VStack(spacing: 14) {
                focusVolumeHeroCard(summary: summary)
                habitMomentumHeroCard(summary: summary)
            }
        }
    }
    
    private func focusVolumeHeroCard(summary: InsightsAnalyticsSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Focus Volume", systemImage: "clock.fill")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundColor(BookStrideTheme.forestGreen)
                
                Spacer()
                
                Text(selectedFilter.rawValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .BookStrideSurface(.inset, cornerRadius: 10)
            }
            
            Text(Formatters.formatPreferredDuration(seconds: summary.totalReadingSeconds, overrideRawStyle: durationStyleRaw))
                .font(.system(.largeTitle, design: .serif, weight: .bold))
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
                .bookStrideNumericTransition(value: summary.totalReadingSeconds)
            
            HStack(spacing: 14) {
                Label("\(summary.totalPagesRead) pages", systemImage: "book.pages")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                
                Label("\(summary.booksFinishedInPeriodCount) finished", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundColor(BookStrideTheme.forestGreen)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .BookStrideSurface(.hero, cornerRadius: 16)
    }
    
    private func habitMomentumHeroCard(summary: InsightsAnalyticsSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Habit Momentum", systemImage: "flame.fill")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundColor(BookStrideTheme.streakAmber)
                
                Spacer()
                
                Text("Best: \(summary.longestStreak)d")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .BookStrideSurface(.inset, cornerRadius: 10)
            }
            
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(summary.currentStreak) Days")
                    .font(.system(.largeTitle, design: .serif, weight: .bold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .bookStrideNumericTransition(value: summary.currentStreak)
                
                Spacer()
                
                Text("\(Formatters.formatPercentage(summary.goalCompletionRate)) goal rate")
                    .font(.caption.weight(.bold))
                    .foregroundColor(BookStrideTheme.forestGreen)
                    .bookStrideNumericTransition(value: summary.goalCompletionRate)
            }
            
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(BookStrideTheme.insetSurface)
                        .frame(height: 7)
                    
                    Capsule()
                        .fill(BookStrideTheme.forestGreen)
                        .frame(width: max(8, geo.size.width * CGFloat(min(1.0, summary.goalCompletionRate))), height: 7)
                        .animation(BookStrideMotion.gentle, value: summary.goalCompletionRate)
                }
            }
            .frame(height: 7)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .BookStrideSurface(.hero, cornerRadius: 16)
    }
    
    private var timeFilterPicker: some View {
        AnimatedSegmentedPillBar(
            items: TimeFilter.allCases,
            selection: $selectedFilter,
            title: { $0.rawValue },
            compact: true
        )
    }
    
    private var readingWrappedButton: some View {
        NavigationLink {
            ReadingWrappedView()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles.rectangle.stack")
                Text("Reading Wrapped")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.callout.weight(.medium))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(BookStrideTheme.forestGreen)
            .cornerRadius(20)
            .shadow(color: BookStrideTheme.forestGreen.opacity(0.22), radius: 5, x: 0, y: 2)
        }
        .buttonStyle(TactileCardButtonStyle())
        .bookStrideInteractiveHover(lift: -1.5)
        .fixedSize(horizontal: true, vertical: false)
    }
    
    private var readingWrappedShowcaseCard: some View {
        let deepForest = Color(red: 26/255, green: 52/255, blue: 39/255)
        let warmGold = Color(red: 224/255, green: 184/255, blue: 118/255)
        
        return NavigationLink {
            ReadingWrappedView()
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 48, height: 48)
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.title3.weight(.semibold))
                        .foregroundColor(warmGold)
                }
                
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reading Wrapped Share Cards")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundColor(Color(red: 248/255, green: 247/255, blue: 242/255))
                    Text("Generate and share 9:16 story & 1:1 post cards for any month or year")
                        .font(.caption)
                        .foregroundColor(Color(red: 205/255, green: 215/255, blue: 208/255))
                }
                
                Spacer()
                
                HStack(spacing: 5) {
                    Text("Create")
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                }
                .foregroundColor(warmGold)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.10))
                .clipShape(Capsule())
            }
            .padding(18)
            .background(
                LinearGradient(
                    colors: [deepForest, Color(red: 36/255, green: 72/255, blue: 53/255)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(warmGold.opacity(0.28), lineWidth: 1)
            )
            .shadow(color: deepForest.opacity(0.24), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(TactileCardButtonStyle())
        .bookStrideInteractiveHover(lift: -2, highlightColor: warmGold)
    }
    
    private var sessionLogsButton: some View {
        NavigationLink {
            SessionHistoryView()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.rectangle")
                Text("Session Logs")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.callout.weight(.medium))
            .foregroundColor(BookStrideTheme.forestGreen)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .BookStrideSurface(.standard, cornerRadius: 20)
        }
        .buttonStyle(TactileCardButtonStyle())
        .bookStrideInteractiveHover(lift: -1.5)
        .fixedSize(horizontal: true, vertical: false)
    }
}

//
//  DailyProgressCard.swift
//  BookStride
//
//  Prominent dashboard card showing daily goal ring, streak, and sessions count.
//

import SwiftUI

public struct DailyProgressCard: View {
    public var todaySeconds: Int
    public var goalSeconds: Int
    public var sessionCountToday: Int
    public var currentStreakDays: Int
    public var dailyPagesToday: Int
    public var dailyPagesGoal: Int?
    public var freezesAvailable: Int
    public var isTodayRestDay: Bool
    
    @AppStorage(Formatters.preferredDurationStyleKey) private var durationStyleRaw: String = "full"
    
    public init(
        todaySeconds: Int,
        goalSeconds: Int = 1800,
        sessionCountToday: Int = 0,
        currentStreakDays: Int = 0,
        dailyPagesToday: Int = 0,
        dailyPagesGoal: Int? = nil,
        freezesAvailable: Int = 0,
        isTodayRestDay: Bool = false
    ) {
        self.todaySeconds = todaySeconds
        self.goalSeconds = max(60, goalSeconds)
        self.sessionCountToday = sessionCountToday
        self.currentStreakDays = currentStreakDays
        self.dailyPagesToday = max(0, dailyPagesToday)
        self.dailyPagesGoal = dailyPagesGoal
        self.freezesAvailable = max(0, freezesAvailable)
        self.isTodayRestDay = isTodayRestDay
    }
    
    private var progress: Double {
        Double(todaySeconds) / Double(goalSeconds)
    }
    
    private var remainingMinutes: Int {
        let diff = goalSeconds - todaySeconds
        return max(0, Int(ceil(Double(diff) / 60.0)))
    }
    
    private var isGoalMet: Bool {
        todaySeconds >= goalSeconds
    }
    
    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 28) {
                appleReadingDial
                metricsColumn
                Spacer()
            }
            VStack(alignment: .leading, spacing: 20) {
                appleReadingDial
                    .frame(maxWidth: .infinity, alignment: .center)
                metricsColumn
            }
        }
        .padding(24)
        .BookStrideCardStyle(cornerRadius: LayoutConstants.cardCornerRadius)
    }
    
    private var appleReadingDial: some View {
        let clampedProgress = CGFloat(min(max(progress, 0.0), 1.0))
        let amberHighlight = BookStrideTheme.streakAmber
        let dialGradient = AngularGradient(
            gradient: Gradient(stops: [
                .init(color: BookStrideTheme.forestGreen, location: 0.0),
                .init(color: BookStrideTheme.forestGreenLight, location: 0.55),
                .init(color: amberHighlight, location: 0.92),
                .init(color: BookStrideTheme.forestGreen, location: 1.0)
            ]),
            center: .center,
            startAngle: .degrees(-90),
            endAngle: .degrees(270)
        )
        
        return ZStack {
            // Subtle tactile dial disc
            Circle()
                .fill(BookStrideTheme.insetSurface.opacity(0.75))
                .padding(14)
            
            // Recessed dial track
            Circle()
                .stroke(BookStrideTheme.warmBeige.opacity(0.32), style: StrokeStyle(lineWidth: 15, lineCap: .round))
            
            // Dual-tone accent + highlight progress arc
            Circle()
                .trim(from: 0.0, to: clampedProgress)
                .stroke(
                    dialGradient,
                    style: StrokeStyle(lineWidth: 15, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: amberHighlight.opacity(isGoalMet ? 0.35 : 0.16), radius: 6, x: 0, y: 2)
                .animation(BookStrideMotion.gentle, value: progress)
            
            VStack(spacing: 3) {
                Text(Formatters.formatPreferredDuration(seconds: todaySeconds, overrideRawStyle: durationStyleRaw))
                    .font(.system(.title3, design: .serif, weight: .bold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                    .bookStrideNumericTransition(value: todaySeconds)
                
                Text("of \(goalSeconds / 60)m goal")
                    .font(.caption2)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            .padding(.horizontal, 18)
        }
        .padding(8)
        .frame(width: 148, height: 148)
    }
    
    private var metricsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Goal message
            VStack(alignment: .leading, spacing: 4) {
                if isGoalMet {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(BookStrideTheme.forestGreen)
                        Text("Daily Goal Completed")
                            .font(.headline.weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                    Text("Excellent reading discipline today.")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                } else if isTodayRestDay {
                    HStack(spacing: 6) {
                        Image(systemName: "leaf.fill")
                            .foregroundColor(BookStrideTheme.forestGreen)
                        Text("Planned Rest Day")
                            .font(.headline.weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                    Text("Your streak is protected today—read if you feel like it.")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                } else {
                    Text("\(remainingMinutes) min remaining")
                        .font(.headline.weight(.semibold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .bookStrideNumericTransition(value: remainingMinutes)
                    Text("Keep your reading momentum going.")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
            }
            
            Divider()
            
            // Compact inset stat strip (Streak, Freeze Shield, Sessions, Pages)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 118, maximum: 220), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                statChip(
                    icon: "flame.fill",
                    iconColor: BookStrideTheme.streakAmber,
                    value: "\(currentStreakDays) \(currentStreakDays == 1 ? "day" : "days")",
                    label: freezesAvailable > 0 ? "Streak • \(freezesAvailable) freeze" : "Streak"
                )
                
                statChip(
                    icon: "clock.arrow.circlepath",
                    iconColor: BookStrideTheme.forestGreen,
                    value: "\(sessionCountToday) \(sessionCountToday == 1 ? "session" : "sessions")",
                    label: "Today"
                )
                
                if let pagesTarget = dailyPagesGoal, pagesTarget > 0 {
                    statChip(
                        icon: dailyPagesToday >= pagesTarget ? "book.closed.fill" : "book.pages",
                        iconColor: BookStrideTheme.forestGreen,
                        value: "\(dailyPagesToday) / \(pagesTarget)",
                        label: "Pages",
                        highlightValue: dailyPagesToday >= pagesTarget
                    )
                }
            }
        }
    }
    
    private func statChip(
        icon: String,
        iconColor: Color,
        value: String,
        label: String,
        highlightValue: Bool = false
    ) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundColor(iconColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.caption.weight(.bold))
                    .foregroundColor(highlightValue ? BookStrideTheme.forestGreen : BookStrideTheme.deepCharcoal)
                    .lineLimit(1)
                    .bookStrideNumericTransition(value: value)
                Text(label)
                    .font(.caption2)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .BookStrideSurface(.inset, cornerRadius: 10)
    }
}

public struct YearlyReadingChallengeCard: View {
    public let progress: YearlyChallengeProgress
    
    public init(progress: YearlyChallengeProgress) {
        self.progress = progress
    }
    
    private var paceLabel: String {
        if progress.finishedBooksCount >= progress.targetBooks {
            return "Goal Achieved!"
        } else if progress.paceDelta > 0 {
            return "\(progress.paceDelta) \(progress.paceDelta == 1 ? "book" : "books") ahead of pace"
        } else if progress.paceDelta < 0 {
            let behind = abs(progress.paceDelta)
            return "\(behind) \(behind == 1 ? "book" : "books") behind pace"
        } else {
            return "Right on pace"
        }
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "trophy.fill")
                        .font(.callout)
                        .foregroundColor(BookStrideTheme.streakAmber)
                    Text("\(String(progress.year)) Reading Challenge")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                }
                
                Spacer()
                
                Text("\(progress.finishedBooksCount) / \(progress.targetBooks) books")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(BookStrideTheme.forestGreen)
            }
            
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(BookStrideTheme.warmBeige.opacity(0.4))
                        .frame(height: 8)
                    
                    Capsule()
                        .fill(BookStrideTheme.forestGreen)
                        .frame(
                            width: progress.finishedBooksCount > 0
                                ? max(8, geo.size.width * CGFloat(progress.progressFraction))
                                : 0,
                            height: 8
                        )
                        .animation(BookStrideMotion.gentle, value: progress.progressFraction)
                }
            }
            .frame(height: 8)
            
            HStack {
                Text(paceLabel)
                    .font(.caption.weight(.medium))
                    .foregroundColor(progress.paceDelta >= 0 ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                
                Spacer()
                
                Text(Formatters.formatPercentage(progress.progressFraction))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
        }
        .padding(18)
        .BookStrideCardStyle()
    }
}


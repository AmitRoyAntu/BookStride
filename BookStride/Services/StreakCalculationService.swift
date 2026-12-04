//
//  StreakCalculationService.swift
//  BookStride
//
//  Accurate streak calculation respecting daily goals and in-progress days.
//

import Foundation

public struct StreakConfiguration: Equatable {
    public let restWeekdays: Set<Int>
    public let autoFreezeEnabled: Bool
    public let freezeEarnInterval: Int
    public let maxBankedFreezes: Int
    
    public static let strict = StreakConfiguration(
        restWeekdays: [],
        autoFreezeEnabled: false
    )
    
    public init(
        restWeekdays: Set<Int> = [],
        autoFreezeEnabled: Bool = true,
        freezeEarnInterval: Int = 5,
        maxBankedFreezes: Int = 2
    ) {
        self.restWeekdays = restWeekdays
        self.autoFreezeEnabled = autoFreezeEnabled
        self.freezeEarnInterval = max(1, freezeEarnInterval)
        self.maxBankedFreezes = max(0, maxBankedFreezes)
    }
}

public struct StreakInfo: Equatable {
    public let currentStreak: Int
    public let longestStreak: Int
    public let isTodayCompleted: Bool
    public let todayActiveSeconds: Int
    public let dailyGoalSeconds: Int
    public let freezesAvailable: Int
    public let freezesUsed: Int
    public let isTodayRestDay: Bool
    
    public init(
        currentStreak: Int = 0,
        longestStreak: Int = 0,
        isTodayCompleted: Bool = false,
        todayActiveSeconds: Int = 0,
        dailyGoalSeconds: Int = 1800,
        freezesAvailable: Int = 0,
        freezesUsed: Int = 0,
        isTodayRestDay: Bool = false
    ) {
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.isTodayCompleted = isTodayCompleted
        self.todayActiveSeconds = todayActiveSeconds
        self.dailyGoalSeconds = dailyGoalSeconds
        self.freezesAvailable = freezesAvailable
        self.freezesUsed = freezesUsed
        self.isTodayRestDay = isTodayRestDay
    }
}

public enum StreakCalculationService {
    
    /// Calculates streak information given daily active reading seconds and daily goal.
    /// `dailyTotals` dictionary is safely normalized to start of day in the provided calendar.
    public static func calculateStreak(
        dailyTotals: [Date: Int],
        dailyGoalMinutes: Int,
        today: Date = Date(),
        calendar: Calendar = DateUtilities.defaultCalendar,
        configuration: StreakConfiguration = .strict
    ) -> StreakInfo {
        let goalSeconds = max(60, dailyGoalMinutes * 60)
        let normalizedToday = DateUtilities.startOfDay(for: today, calendar: calendar)
        let todayWeekday = calendar.component(.weekday, from: normalizedToday)
        let isTodayRestDay = configuration.restWeekdays.contains(todayWeekday)
        
        // Defensively normalize all dailyTotals keys to startOfDay
        var normalizedTotals: [Date: Int] = [:]
        for (day, total) in dailyTotals {
            let normDay = DateUtilities.startOfDay(for: day, calendar: calendar)
            normalizedTotals[normDay, default: 0] += total
        }
        
        let todaySeconds = normalizedTotals[normalizedToday] ?? 0
        let todayCompleted = todaySeconds >= goalSeconds
        
        // Build set of days that met or exceeded the daily goal
        var qualifyingDays = Set<Date>()
        for (day, total) in normalizedTotals where total >= goalSeconds {
            qualifyingDays.insert(day)
        }
        
        // Fast path when there are no qualifying days at all
        guard let earliestQualifyingDay = qualifyingDays.min() else {
            return StreakInfo(
                currentStreak: 0,
                longestStreak: 0,
                isTodayCompleted: todayCompleted,
                todayActiveSeconds: todaySeconds,
                dailyGoalSeconds: goalSeconds,
                freezesAvailable: 0,
                freezesUsed: 0,
                isTodayRestDay: isTodayRestDay
            )
        }
        
        // Walk chronologically from earliest qualifying day through yesterday
        let yesterday = DateUtilities.dateByAdding(days: -1, to: normalizedToday, calendar: calendar)
        var runningStreak = 0
        var longestStreak = 0
        var earnedProgress = 0
        var bankedFreezes = 0
        var freezesUsed = 0
        
        var cursor = min(earliestQualifyingDay, normalizedToday)
        while cursor <= yesterday {
            let weekday = calendar.component(.weekday, from: cursor)
            if qualifyingDays.contains(cursor) {
                runningStreak += 1
                longestStreak = max(longestStreak, runningStreak)
                
                if configuration.autoFreezeEnabled && configuration.maxBankedFreezes > 0 {
                    earnedProgress += 1
                    if earnedProgress >= configuration.freezeEarnInterval {
                        bankedFreezes = min(configuration.maxBankedFreezes, bankedFreezes + 1)
                        earnedProgress = 0
                    }
                }
            } else if runningStreak > 0 && configuration.restWeekdays.contains(weekday) {
                // Planned rest day: preserves active streak without incrementing
            } else if runningStreak > 0 && configuration.autoFreezeEnabled && bankedFreezes > 0 {
                // Earned streak freeze bridges one unplanned missed day
                bankedFreezes -= 1
                freezesUsed += 1
            } else {
                runningStreak = 0
                earnedProgress = 0
            }
            cursor = DateUtilities.dateByAdding(days: 1, to: cursor, calendar: calendar)
        }
        
        // Evaluate today
        let currentStreak: Int
        if todayCompleted {
            currentStreak = runningStreak + 1
            longestStreak = max(longestStreak, currentStreak)
            if configuration.autoFreezeEnabled && configuration.maxBankedFreezes > 0 {
                earnedProgress += 1
                if earnedProgress >= configuration.freezeEarnInterval {
                    bankedFreezes = min(configuration.maxBankedFreezes, bankedFreezes + 1)
                }
            }
        } else {
            // Today is underway (or is a planned rest day): yesterday's active streak remains preserved
            currentStreak = runningStreak
        }
        
        longestStreak = max(longestStreak, currentStreak)
        
        return StreakInfo(
            currentStreak: currentStreak,
            longestStreak: longestStreak,
            isTodayCompleted: todayCompleted,
            todayActiveSeconds: todaySeconds,
            dailyGoalSeconds: goalSeconds,
            freezesAvailable: bankedFreezes,
            freezesUsed: freezesUsed,
            isTodayRestDay: isTodayRestDay
        )
    }
}


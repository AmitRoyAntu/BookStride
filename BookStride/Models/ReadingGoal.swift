//
//  ReadingGoal.swift
//  BookStride
//
//  SwiftData persistent model representing configured reading goals.
//

import Foundation
import SwiftData

@Model
public final class ReadingGoal {
    public var id: UUID = UUID()
    public var dailyMinutes: Int = 30
    public var dailyPages: Int?
    public var yearlyBookTarget: Int?
    public var restWeekdaysRaw: String?
    public var autoStreakFreezeEnabled: Bool?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    
    public init(
        id: UUID = UUID(),
        dailyMinutes: Int = 30,
        dailyPages: Int? = nil,
        yearlyBookTarget: Int? = nil,
        restWeekdays: Set<Int> = [],
        autoStreakFreezeEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.dailyMinutes = dailyMinutes
        self.dailyPages = dailyPages
        self.yearlyBookTarget = yearlyBookTarget
        self.restWeekdaysRaw = Self.encodeWeekdays(restWeekdays)
        self.autoStreakFreezeEnabled = autoStreakFreezeEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    
    public var dailyGoalSeconds: Int {
        dailyMinutes * 60
    }
    
    /// Calendar weekdays (`1` = Sunday ... `7` = Saturday) configured as planned rest days.
    public var restWeekdays: Set<Int> {
        get { Self.decodeWeekdays(from: restWeekdaysRaw) }
        set { restWeekdaysRaw = Self.encodeWeekdays(newValue) }
    }
    
    public var isAutoStreakFreezeEnabled: Bool {
        get { autoStreakFreezeEnabled ?? true }
        set { autoStreakFreezeEnabled = newValue }
    }
    
    public static func decodeWeekdays(from raw: String?) -> Set<Int> {
        guard let raw, !raw.isEmpty else { return [] }
        return Set(raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { (1...7).contains($0) })
    }
    
    public static func encodeWeekdays(_ days: Set<Int>) -> String? {
        let valid = days.filter { (1...7).contains($0) }.sorted()
        return valid.isEmpty ? nil : valid.map(String.init).joined(separator: ",")
    }
}


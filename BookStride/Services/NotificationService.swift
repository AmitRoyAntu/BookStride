//
//  NotificationService.swift
//  BookStride
//
//  Notification scheduling for daily reading habits with strict opt-in consent.
//

import Foundation
import UserNotifications
#if canImport(AudioToolbox)
import AudioToolbox
#endif
#if canImport(AppKit)
import AppKit
#endif

public final class NotificationService: ObservableObject {
    public static let shared = NotificationService()
    public static let reminderIdentifier = "bookstride.daily.reading.reminder"
    public static let sprintReminderIdentifier = "bookstride.focus.sprint.complete"
    
    @Published public private(set) var isAuthorized: Bool = false
    @Published public private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    
    public init() {
        Task {
            await checkStatus()
        }
    }
    
    @MainActor
    public func checkStatus() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        self.authorizationStatus = settings.authorizationStatus
        self.isAuthorized = (settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
    }
    
    @MainActor
    public func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await checkStatus()
            return granted
        } catch {
            await checkStatus()
            return false
        }
    }
    
    public func scheduleDailyReminder(hour: Int, minute: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.reminderIdentifier])
        
        let content = UNMutableNotificationContent()
        content.title = "Time for your reading ritual"
        content.body = "A few quiet pages with BookStride keep your streak flowing."
        content.sound = .default
        
        var dateComponents = DateComponents()
        dateComponents.hour = hour
        dateComponents.minute = minute
        
        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: true)
        let request = UNNotificationRequest(identifier: Self.reminderIdentifier, content: content, trigger: trigger)
        
        center.add(request) { error in
            if let error = error {
                print("Failed to schedule reading reminder: \(error.localizedDescription)")
            }
        }
    }
    
    public func cancelDailyReminder() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.reminderIdentifier])
    }
    
    public func hasPendingDailyReminder() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        return pending.contains { $0.identifier == Self.reminderIdentifier }
    }
    
    // MARK: - Focus Sprint Chime & Background Alert
    
    /// Plays a subtle system chime when a Focus Sprint target finishes (zero stored audio assets).
    public func playSprintCompletionChime() {
        #if canImport(AudioToolbox) && !os(macOS)
        AudioServicesPlaySystemSound(1005)
        #elseif canImport(AppKit)
        NSSound(named: NSSound.Name("Glass"))?.play()
        #endif
    }
    
    public func scheduleSprintCompletionNotification(afterSeconds: Int, targetMinutes: Int, bookTitle: String?) {
        guard afterSeconds > 0 else {
            cancelSprintCompletionNotification()
            return
        }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.sprintReminderIdentifier])
        
        let content = UNMutableNotificationContent()
        content.title = "\(targetMinutes)-Minute Reading Sprint Complete"
        if let title = bookTitle, !title.isEmpty {
            content.body = "Nice focus session with \(title). Keep reading or log your ending page."
        } else {
            content.body = "Your quiet reading sprint is complete."
        }
        content.sound = .default
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(afterSeconds), repeats: false)
        let request = UNNotificationRequest(identifier: Self.sprintReminderIdentifier, content: content, trigger: trigger)
        center.add(request, withCompletionHandler: nil)
    }
    
    public func cancelSprintCompletionNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.sprintReminderIdentifier])
    }
}


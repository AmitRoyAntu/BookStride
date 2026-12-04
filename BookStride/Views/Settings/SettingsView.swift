//
//  SettingsView.swift
//  BookStride
//
//  Application settings, reading goals, notification habits, data export/import, and about BookStride.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

public struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var notificationService = NotificationService.shared
    @ObservedObject private var themeManager = StudioThemeManager.shared
    
    @Query private var goals: [ReadingGoal]
    @Query private var allBooks: [Book]
    @Query private var allSessions: [ReadingSession]
    @Query private var allJournalEntries: [JournalEntry]
    
    // Goals state
    @State private var dailyMinutes: Int = 30
    @State private var dailyPages: Int = 20
    @State private var hasDailyPagesGoal: Bool = false
    @State private var yearlyBooks: Int = 25
    @State private var hasYearlyBooksGoal: Bool = true
    @State private var restWeekdays: Set<Int> = []
    @State private var autoStreakFreezeEnabled: Bool = true
    
    // Display Preferences
    @AppStorage(Formatters.preferredDurationStyleKey) private var preferredDurationStyle: String = "full"
    
    // Notifications state
    @AppStorage("BookStride_enableDailyReminder") private var enableDailyReminder: Bool = false
    @AppStorage("BookStride_reminderHour") private var storedReminderHour: Int = 20
    @AppStorage("BookStride_reminderMinute") private var storedReminderMinute: Int = 0
    @State private var reminderTime: Date = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var showingPermissionDeniedAlert: Bool = false
    @State private var latestAutoBackupDate: Date? = nil
    @State private var showingRestoreAutoBackupConfirmation: Bool = false
    
    // Backup & Export
    @State private var showingJSONExportDialog: Bool = false
    @State private var showingCSVExportDialog: Bool = false
    @State private var exportedURLs: [URL] = []
    @State private var showingDocumentPicker: Bool = false
    @State private var showingShareSheet: Bool = false
    @State private var showingFileImporter: Bool = false
    @State private var importErrorMessage: String?
    @State private var importSuccessMessage: String?
    @State private var showingAlert: Bool = false
    
    // Demo data
    @State private var showingClearConfirmation: Bool = false
    @State private var showingSampleDataPopulatedNotice: Bool = false
    
    public init() {}
    
    private var activeGoal: ReadingGoal {
        if let first = goals.first {
            return first
        } else {
            let g = ReadingGoal()
            modelContext.insert(g)
            try? modelContext.save()
            return g
        }
    }
    
    private var alertTitle: String {
        importErrorMessage != nil ? "Data Management Notice" : "Data Management"
    }
    
    private var alertMessageText: String {
        importErrorMessage ?? importSuccessMessage ?? ""
    }
    
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                readingGoalsSection
                displayPreferencesSection
                howStreaksWorkSection
                notificationsSection
                dataManagementSection
                demoDataSection
                aboutAppSection
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .BookStrideBackground()
        .navigationTitle("Settings")
        .onAppear {
            loadGoalValues()
            loadReminderState()
            refreshAutoBackupStatus()
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessageText)
        }
        .sheet(isPresented: $showingDocumentPicker) {
            #if canImport(UIKit)
            DocumentExportPickerSheet(urls: exportedURLs) { success in
                if success {
                    importSuccessMessage = "Files saved successfully to the selected folder."
                    importErrorMessage = nil
                    showingAlert = true
                }
            }
            #endif
        }
        .sheet(isPresented: $showingShareSheet) {
            #if canImport(UIKit)
            ActivityViewSheet(activityItems: exportedURLs)
            #endif
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
    }
    
    // MARK: - Helper Card Container
    
    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(.subheadline, design: .serif, weight: .bold))
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .padding(.horizontal, 4)
            
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(LayoutConstants.cardInnerPadding)
            .BookStrideCardStyle()
        }
    }
    
    // MARK: - Sections
    
    @ViewBuilder
    private var readingGoalsSection: some View {
        settingsCard(title: "Reading Goals") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily Reading Time Goal")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("\(dailyMinutes) minutes")
                        .font(.headline.weight(.semibold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                }
                Spacer()
                Stepper("", value: $dailyMinutes, in: 5...300, step: 5)
                    .labelsHidden()
                    .onChange(of: dailyMinutes) { _, newVal in
                        saveGoals()
                    }
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            Toggle(isOn: $hasDailyPagesGoal) {
                Text("Daily Pages Goal")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
            }
            .onChange(of: hasDailyPagesGoal) { _, _ in saveGoals() }
            
            if hasDailyPagesGoal {
                HStack {
                    Text("Target: \(dailyPages) pages")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Spacer()
                    Stepper("", value: $dailyPages, in: 5...200, step: 5)
                        .labelsHidden()
                        .onChange(of: dailyPages) { _, _ in saveGoals() }
                }
                .padding(.leading, 8)
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            Toggle(isOn: $hasYearlyBooksGoal) {
                Text("Yearly Book Target")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
            }
            .onChange(of: hasYearlyBooksGoal) { _, _ in saveGoals() }
            
            if hasYearlyBooksGoal {
                HStack {
                    Text("Target: \(yearlyBooks) books / year")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Spacer()
                    Stepper("", value: $yearlyBooks, in: 1...100, step: 1)
                        .labelsHidden()
                        .onChange(of: yearlyBooks) { _, _ in saveGoals() }
                }
                .padding(.leading, 8)
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Planned Rest Days (Preserve Streak)")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                
                Text("Tap days you normally take off so your reading streak pauses instead of resetting.")
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                
                HStack(spacing: 6) {
                    ForEach(1...7, id: \.self) { weekday in
                        let isRest = restWeekdays.contains(weekday)
                        Button {
                            if isRest {
                                restWeekdays.remove(weekday)
                            } else {
                                restWeekdays.insert(weekday)
                            }
                            saveGoals()
                        } label: {
                            Text(shortWeekdaySymbol(weekday))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(isRest ? .white : BookStrideTheme.deepCharcoal)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(isRest ? BookStrideTheme.forestGreen : BookStrideTheme.warmIvory)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(BookStrideTheme.borderLight, lineWidth: isRest ? 0 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            Toggle(isOn: $autoStreakFreezeEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic Streak Freeze")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("Earn 1 freeze pass every 5 consecutive reading days (max 2).")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
            }
            .onChange(of: autoStreakFreezeEnabled) { _, _ in saveGoals() }
        }
    }
    
    @ViewBuilder
    private var displayPreferencesSection: some View {
        settingsCard(title: "Studio Appearance & Display") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Studio Palette")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                        Text(themeManager.currentTheme.subtitle)
                            .font(.caption)
                            .foregroundColor(BookStrideTheme.mutedSlate)
                    }
                    Spacer()
                }
                
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 190, maximum: 320), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(BookStrideStudioTheme.allCases) { theme in
                        studioThemeSwatchButton(for: theme)
                    }
                }
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            HStack {
                Text("Time Format")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Spacer()
                Picker("", selection: $preferredDurationStyle) {
                    Text("Full Units (1 hr 25 mins)").tag("full")
                    Text("Short Units (1h 25m)").tag("short")
                    Text("Compact Decimals (1.4 hrs)").tag("compact")
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
        }
    }
    
    private func studioThemeSwatchButton(for theme: BookStrideStudioTheme) -> some View {
        let isSelected = (themeManager.currentTheme == theme)
        let swatch = BookStrideTheme.swatchColors(for: theme, colorScheme: colorScheme)
        
        return Button {
            withAnimation(BookStrideMotion.snappy) {
                themeManager.select(theme)
            }
        } label: {
            HStack(spacing: 12) {
                // Miniature studio palette preview tile
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(swatch.canvas)
                        .frame(width: 44, height: 34)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(swatch.card)
                                .padding(4)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(BookStrideTheme.borderLight, lineWidth: 1)
                        )
                    
                    HStack(spacing: 3) {
                        Circle()
                            .fill(swatch.accent)
                            .frame(width: 9, height: 9)
                        Circle()
                            .fill(swatch.highlight)
                            .frame(width: 9, height: 9)
                    }
                    .padding(5)
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .lineLimit(1)
                    
                    Text(isSelected ? "Active" : "Tap to apply")
                        .font(.caption2)
                        .foregroundColor(isSelected ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                }
                
                Spacer(minLength: 4)
                
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.subheadline)
                    .foregroundColor(isSelected ? BookStrideTheme.forestGreen : BookStrideTheme.borderLight)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? BookStrideTheme.forestGreen.opacity(0.09) : BookStrideTheme.insetSurface.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? BookStrideTheme.forestGreen : BookStrideTheme.borderLight, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.975))
        .bookStrideInteractiveHover(lift: -2, scale: 1.005, highlightColor: swatch.accent)
        .accessibilityLabel("\(theme.displayName) theme")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    
    @ViewBuilder
    private var howStreaksWorkSection: some View {
        settingsCard(title: "How Streaks Work") {
            VStack(alignment: .leading, spacing: 8) {
                Label("Transparent Habit Counting", systemImage: "info.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                
                Text("• A calendar day qualifies for your streak once your active reading reaches your daily goal (\(dailyMinutes) min).\n• While today is underway, an active streak from yesterday is never prematurely broken.\n• Planned rest days preserve your streak automatically, and Streak Freezes (earned every 5 qualifying days) protect 1 unplanned missed day.\n• Paused intervals are strictly deducted, and sessions crossing midnight credit minutes to their respective days.")
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .lineSpacing(4)
            }
        }
    }
    
    @ViewBuilder
    private var notificationsSection: some View {
        settingsCard(title: "Notifications & Habit Reminders") {
            Toggle(isOn: $enableDailyReminder) {
                Text("Daily Reading Reminder")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
            }
            .onChange(of: enableDailyReminder) { _, isEnabled in
                handleReminderToggle(isEnabled)
            }
            
            if enableDailyReminder {
                Divider()
                    .overlay(BookStrideTheme.borderLight)
                
                HStack {
                    Text("Reminder Time")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Spacer()
                    DatePicker("", selection: $reminderTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .onChange(of: reminderTime) { _, newTime in
                            scheduleReminder(at: newTime)
                        }
                }
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            HStack {
                Text("Permission Status:")
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                Spacer()
                Text(notificationService.isAuthorized ? "Authorized" : "Not Enabled")
                    .font(.caption.weight(.medium))
                    .foregroundColor(notificationService.isAuthorized ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
            }
        }
        .alert("Notification Permission Denied", isPresented: $showingPermissionDeniedAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Please enable notifications for BookStride in System Settings to receive daily reading reminders.")
        }
    }
    
    @ViewBuilder
    private var dataManagementSection: some View {
        settingsCard(title: "Data Management & Backup") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Local Data Scope")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Text("\(allBooks.count) Books • \(allSessions.count) Sessions • \(allJournalEntries.count) Journal Notes")
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            .padding(.bottom, 2)
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            Button {
                prepareJSONBackupExport()
            } label: {
                HStack {
                    Image(systemName: "archivebox.fill")
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .frame(width: 20)
                    Text("Export Full Backup (JSON)")
                        .font(.subheadline)
                    Spacer()
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            Button {
                prepareCSVSpreadsheetsExport()
            } label: {
                HStack {
                    Image(systemName: "tablecells.fill")
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .frame(width: 20)
                    Text("Export Spreadsheets (CSV)")
                        .font(.subheadline)
                    Spacer()
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            Button {
                showingFileImporter = true
            } label: {
                HStack {
                    Image(systemName: "square.and.arrow.down")
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .frame(width: 20)
                    Text("Import Backup (JSON)")
                        .font(.subheadline)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automatic Local Backups")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                        if let backupDate = latestAutoBackupDate {
                            Text("Last saved: \(Formatters.formatDate(backupDate, style: .dateTime))")
                                .font(.caption)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        } else {
                            Text("Saved automatically in Documents/Backups when books exist")
                                .font(.caption)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                    }
                    Spacer()
                    if latestAutoBackupDate != nil {
                        Button("Restore Latest") {
                            showingRestoreAutoBackupConfirmation = true
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                    }
                }
                
                HStack {
                    Text("Offline-first:")
                        .font(.caption.weight(.medium))
                        .foregroundColor(BookStrideTheme.mutedSlate)
                    Spacer()
                    Text("All data is stored locally on this device")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            storageOptimizerRow
        }
        .confirmationDialog("Restore Latest Auto-Backup?", isPresented: $showingRestoreAutoBackupConfirmation, titleVisibility: .visible) {
            Button("Restore Latest Backup") {
                restoreLatestAutoBackup()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will merge and update books, reading sessions, goals, and journal entries from your most recent automatic backup.")
        }
        .confirmationDialog("Export Full Backup", isPresented: $showingJSONExportDialog, titleVisibility: .visible) {
            Button("Save to Files (iCloud / Local)") {
                presentFileSaveForExportedURLs()
            }
            Button("Share via AirDrop or Apps...") {
                presentShareForExportedURLs()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save your complete BookStride library (including compressed cover artwork), reading history, and journal notes to a JSON file to share with another device.")
        }
        .confirmationDialog("Export Spreadsheets", isPresented: $showingCSVExportDialog, titleVisibility: .visible) {
            Button("Save to Files (iCloud / Local)") {
                presentFileSaveForExportedURLs()
            }
            Button("Share via AirDrop or Apps...") {
                presentShareForExportedURLs()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Export books, reading sessions, and journal entries as RFC 4180 CSV spreadsheets.")
        }
    }
    
    @ViewBuilder
    private var demoDataSection: some View {
        settingsCard(title: "Evaluation & Demo Data") {
            Button {
                SampleDataService.populateSampleData(in: modelContext)
                IncomingShareProcessor.refreshBookCache(in: modelContext)
                IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
                showingSampleDataPopulatedNotice = true
            } label: {
                HStack {
                    Image(systemName: "wand.and.stars")
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .frame(width: 20)
                    Text("Populate Realistic Sample Data")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(BookStrideTheme.forestGreen)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alert("Sample Data Added", isPresented: $showingSampleDataPopulatedNotice) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Sample books, reading sessions spanning streaks, and journal notes have been loaded.")
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            Button(role: .destructive) {
                showingClearConfirmation = true
            } label: {
                HStack {
                    Image(systemName: "trash")
                        .frame(width: 20)
                    Text("Clear All Data")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                }
                .foregroundColor(.red)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alert("Clear All App Data?", isPresented: $showingClearConfirmation) {
                Button("Erase Everything", role: .destructive) {
                    clearAllLibraryData()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will permanently delete all books, reading sessions, and journal entries. This cannot be undone.")
            }
        }
    }
    
    @ViewBuilder
    private var aboutAppSection: some View {
        settingsCard(title: "About BookStride") {
            HStack {
                Text("App Name")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Spacer()
                Text("BookStride")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            HStack {
                Text("Tagline")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Spacer()
                Text("Your reading journey, one day at a time.")
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            HStack {
                Text("Descriptor")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Spacer()
                Text("Reading Tracker & Journal")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            HStack {
                Text("Version")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Spacer()
                Text("1.0.0 (Native SwiftUI)")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            HStack {
                Text("Companion App")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Spacer()
                Text("Designed for Apple Books")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
        }
    }
    
    // MARK: - Handlers
    
    private func loadGoalValues() {
        let g = activeGoal
        dailyMinutes = g.dailyMinutes
        if let dp = g.dailyPages {
            dailyPages = dp
            hasDailyPagesGoal = true
        } else {
            hasDailyPagesGoal = false
        }
        if let yb = g.yearlyBookTarget {
            yearlyBooks = yb
            hasYearlyBooksGoal = true
        } else {
            hasYearlyBooksGoal = false
        }
        restWeekdays = g.restWeekdays
        autoStreakFreezeEnabled = g.isAutoStreakFreezeEnabled
    }
    
    private func saveGoals() {
        let g = activeGoal
        g.dailyMinutes = dailyMinutes
        g.dailyPages = hasDailyPagesGoal ? dailyPages : nil
        g.yearlyBookTarget = hasYearlyBooksGoal ? yearlyBooks : nil
        g.restWeekdays = restWeekdays
        g.isAutoStreakFreezeEnabled = autoStreakFreezeEnabled
        g.updatedAt = Date()
        try? modelContext.save()
        IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
    }
    
    private func shortWeekdaySymbol(_ weekday: Int) -> String {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        let index = max(0, min(symbols.count - 1, weekday - 1))
        return symbols[index]
    }
    
    @ViewBuilder
    private var storageOptimizerRow: some View {
        let footprint = CoverImageOptimizer.calculateStorageFootprint(
            coverSizes: allBooks.compactMap { $0.coverImageData?.count },
            backupsDirectory: DataExportService.localBackupsDirectory
        )
        
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("iPad Storage Footprint")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("Covers: \(CoverImageOptimizer.formatByteCount(footprint.coverBytes)) (\(footprint.totalCovers)) • Backups: \(CoverImageOptimizer.formatByteCount(footprint.backupBytes))")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                Spacer()
                Button(footprint.oversizedCovers > 0 ? "Compact (\(footprint.oversizedCovers))" : "Compacted") {
                    compactLibraryCovers()
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(footprint.oversizedCovers > 0 ? .white : BookStrideTheme.forestGreen)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(footprint.oversizedCovers > 0 ? BookStrideTheme.forestGreen : BookStrideTheme.forestGreen.opacity(0.10))
                .clipShape(Capsule())
                .buttonStyle(.plain)
                .disabled(footprint.oversizedCovers == 0)
            }
        }
    }
    
    private func compactLibraryCovers() {
        var bytesSaved: Int64 = 0
        var compactedCount = 0
        for book in allBooks {
            guard let original = book.coverImageData else { continue }
            let compressed = CoverImageOptimizer.compressCoverData(original)
            if compressed.count < original.count {
                bytesSaved += Int64(original.count - compressed.count)
                book.coverImageData = compressed
                book.updatedAt = Date()
                compactedCount += 1
            }
        }
        if compactedCount > 0 {
            try? modelContext.save()
        }
        importErrorMessage = nil
        importSuccessMessage = compactedCount > 0
            ? "Compacted \(compactedCount) book \(compactedCount == 1 ? "cover" : "covers"), freeing \(CoverImageOptimizer.formatByteCount(bytesSaved)) of local storage."
            : "All book covers are already optimized for minimal storage."
        showingAlert = true
    }
    
    private func loadReminderState() {
        if let storedDate = Calendar.current.date(bySettingHour: storedReminderHour, minute: storedReminderMinute, second: 0, of: Date()) {
            reminderTime = storedDate
        }
        Task {
            await notificationService.checkStatus()
            let hasPending = await notificationService.hasPendingDailyReminder()
            await MainActor.run {
                if hasPending && !enableDailyReminder {
                    enableDailyReminder = true
                } else if enableDailyReminder && !notificationService.isAuthorized {
                    enableDailyReminder = false
                }
            }
        }
    }
    
    private func refreshAutoBackupStatus() {
        let latestURL = DataExportService.localBackupsDirectory.appendingPathComponent("BookStride_Latest_Backup.json")
        if FileManager.default.fileExists(atPath: latestURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: latestURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            latestAutoBackupDate = modDate
        } else {
            latestAutoBackupDate = nil
        }
    }
    
    private func restoreLatestAutoBackup() {
        let latestURL = DataExportService.localBackupsDirectory.appendingPathComponent("BookStride_Latest_Backup.json")
        do {
            let data = try Data(contentsOf: latestURL)
            try importBackupData(data)
        } catch {
            importErrorMessage = "Failed to restore automatic backup: \(error.localizedDescription)"
            showingAlert = true
        }
    }
    
    private func handleReminderToggle(_ isEnabled: Bool) {
        if isEnabled {
            Task {
                let granted = await notificationService.requestAuthorization()
                if granted {
                    await MainActor.run {
                        scheduleReminder(at: reminderTime)
                    }
                } else {
                    await MainActor.run {
                        enableDailyReminder = false
                        showingPermissionDeniedAlert = true
                    }
                }
            }
        } else {
            notificationService.cancelDailyReminder()
        }
    }
    
    private func scheduleReminder(at date: Date) {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: date)
        let minute = cal.component(.minute, from: date)
        storedReminderHour = hour
        storedReminderMinute = minute
        notificationService.scheduleDailyReminder(hour: hour, minute: minute)
    }
    
    private func exportData() {
        prepareJSONBackupExport()
    }
    
    private func presentFileSaveForExportedURLs() {
        #if canImport(UIKit)
        showingDocumentPicker = true
        #elseif canImport(AppKit)
        MacFileExportPresenter.saveFiles(exportedURLs) { success in
            if success {
                importSuccessMessage = "Files saved successfully to the selected location."
                importErrorMessage = nil
                showingAlert = true
            }
        }
        #endif
    }
    
    private func presentShareForExportedURLs() {
        #if canImport(UIKit)
        showingShareSheet = true
        #elseif canImport(AppKit)
        MacFileExportPresenter.shareItems(exportedURLs)
        #endif
    }
    
    private func makeExportBookDTOs(includeCovers: Bool) -> [BookDTO] {
        allBooks.map { b in
            BookDTO(
                id: b.id,
                title: b.title,
                author: b.author,
                coverColorHex: b.coverColorHex,
                coverIcon: b.coverIcon,
                coverImageData: includeCovers ? DataExportService.normalizedBackupCoverData(b.coverImageData) : nil,
                totalPages: b.totalPages,
                currentPage: b.currentPage,
                status: b.statusRawValue,
                startDate: b.startDate,
                finishDate: b.finishDate,
                rating: b.rating,
                bookDescription: b.bookDescription,
                appleBooksURL: b.appleBooksURL,
                importedFileName: b.importedFileName,
                sourceFormat: b.sourceFormatRawValue,
                queueOrder: b.queueOrder,
                tagsRawValue: b.tagsRawValue,
                createdAt: b.createdAt,
                updatedAt: b.updatedAt
            )
        }
    }
    
    private func prepareJSONBackupExport() {
        let bookDTOs = makeExportBookDTOs(includeCovers: true)
        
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
                notes: s.notes,
                createdAt: s.createdAt,
                updatedAt: s.updatedAt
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
        
        let goalDTO = ReadingGoalDTO(
            dailyMinutes: dailyMinutes,
            dailyPages: hasDailyPagesGoal ? dailyPages : nil,
            yearlyBookTarget: hasYearlyBooksGoal ? yearlyBooks : nil,
            restWeekdaysRaw: ReadingGoal.encodeWeekdays(restWeekdays),
            autoStreakFreezeEnabled: autoStreakFreezeEnabled
        )
        
        let package = BookStrideBackupPackage(
            schemaVersion: DataExportService.currentSchemaVersion,
            appVersion: "1.0.0",
            exportedAt: Date(),
            books: bookDTOs,
            sessions: sessionDTOs,
            goals: goalDTO,
            journalEntries: journalDTOs
        )
        
        do {
            let fileURL = try DataExportService.writeToTemporaryExportFile(package)
            self.exportedURLs = [fileURL]
            self.showingJSONExportDialog = true
        } catch {
            importErrorMessage = "Failed to export backup: \(error.localizedDescription)"
            showingAlert = true
        }
    }
    
    private func prepareCSVSpreadsheetsExport() {
        let bookDTOs = makeExportBookDTOs(includeCovers: false)
        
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
                notes: s.notes,
                createdAt: s.createdAt,
                updatedAt: s.updatedAt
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
        
        do {
            let urls = try DataExportService.writeCSVExportFiles(
                bookDTOs: bookDTOs,
                sessionDTOs: sessionDTOs,
                journalDTOs: journalDTOs
            )
            self.exportedURLs = urls
            self.showingCSVExportDialog = true
        } catch {
            importErrorMessage = "Failed to export CSV: \(error.localizedDescription)"
            showingAlert = true
        }
    }
    
    @MainActor
    private func clearAllLibraryData() {
        do {
            let sessions = try modelContext.fetch(FetchDescriptor<ReadingSession>())
            for s in sessions {
                modelContext.delete(s)
            }
            
            let entries = try modelContext.fetch(FetchDescriptor<JournalEntry>())
            for e in entries {
                modelContext.delete(e)
            }
            
            let books = try modelContext.fetch(FetchDescriptor<Book>())
            for b in books {
                modelContext.delete(b)
            }
            
            try modelContext.save()
            
            // Sync empty session and book cache to widget & Shortcuts
            IncomingShareProcessor.refreshBookCache(in: modelContext)
            IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
            
            importSuccessMessage = "All library books, sessions, and journal notes have been cleared."
            importErrorMessage = nil
            showingAlert = true
        } catch {
            SampleDataService.clearAllData(in: modelContext)
            ReadingTimerService.shared.updateWidgetSnapshot()
            importErrorMessage = "Failed to clear data: \(error.localizedDescription)"
            showingAlert = true
        }
    }
    
    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            
            let isSecurityScoped = url.startAccessingSecurityScopedResource()
            defer {
                if isSecurityScoped {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            
            var fileData: Data?
            var coordinatorError: NSError?
            var fileReadError: Error?
            
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinatorError) { coordinatedURL in
                do {
                    fileData = try Data(contentsOf: coordinatedURL)
                } catch {
                    fileReadError = error
                }
            }
            
            if let err = coordinatorError {
                importErrorMessage = "Access error: \(err.localizedDescription)"
                showingAlert = true
                return
            }
            if let err = fileReadError {
                importErrorMessage = "File read error: \(err.localizedDescription)"
                showingAlert = true
                return
            }
            guard let data = fileData else {
                importErrorMessage = "The selected file could not be read."
                showingAlert = true
                return
            }
            
            do {
                try importBackupData(data)
            } catch {
                importErrorMessage = error.localizedDescription
                showingAlert = true
            }
            
        case .failure(let error):
            importErrorMessage = error.localizedDescription
            showingAlert = true
        }
    }
    
    private func importBackupData(_ data: Data) throws {
        let package = try DataExportService.parseAndValidateJSON(data)
                
                // Import into SwiftData with duplicate avoidance by ID
                var bookMap: [UUID: Book] = [:]
                let existingBooks = try modelContext.fetch(FetchDescriptor<Book>())
                for b in existingBooks {
                    bookMap[b.id] = b
                }
                
                for bDTO in package.books {
                    if let existing = bookMap[bDTO.id] {
                        existing.title = bDTO.title
                        existing.author = bDTO.author
                        existing.coverColorHex = bDTO.coverColorHex
                        existing.coverIcon = bDTO.coverIcon
                        if let coverData = bDTO.coverImageData {
                            existing.coverImageData = CoverImageOptimizer.compressCoverData(coverData)
                        }
                        existing.totalPages = bDTO.totalPages
                        existing.currentPage = bDTO.currentPage
                        existing.statusRawValue = bDTO.status
                        existing.startDate = bDTO.startDate
                        existing.finishDate = bDTO.finishDate
                        existing.rating = bDTO.rating
                        existing.bookDescription = bDTO.bookDescription
                        existing.appleBooksURL = bDTO.appleBooksURL
                        existing.importedFileName = bDTO.importedFileName
                        existing.sourceFormatRawValue = bDTO.sourceFormat
                        existing.queueOrder = bDTO.queueOrder
                        existing.tagsRawValue = bDTO.tagsRawValue
                        existing.updatedAt = bDTO.updatedAt
                    } else {
                        let newBook = Book(
                            id: bDTO.id,
                            title: bDTO.title,
                            author: bDTO.author,
                            coverImageData: CoverImageOptimizer.compressOptionalCoverData(bDTO.coverImageData),
                            coverColorHex: bDTO.coverColorHex,
                            coverIcon: bDTO.coverIcon,
                            totalPages: bDTO.totalPages,
                            currentPage: bDTO.currentPage,
                            status: ReadingStatus(rawValue: bDTO.status) ?? .currentlyReading,
                            startDate: bDTO.startDate,
                            finishDate: bDTO.finishDate,
                            rating: bDTO.rating,
                            bookDescription: bDTO.bookDescription,
                            appleBooksURL: bDTO.appleBooksURL,
                            importedFileName: bDTO.importedFileName,
                            sourceFormat: BookSourceFormat(rawValue: bDTO.sourceFormat ?? "Manual") ?? .manual,
                            queueOrder: bDTO.queueOrder,
                            tags: BookTag.decodeList(from: bDTO.tagsRawValue),
                            createdAt: bDTO.createdAt,
                            updatedAt: bDTO.updatedAt
                        )
                        modelContext.insert(newBook)
                        bookMap[newBook.id] = newBook
                    }
                }
                
                // Import Sessions
                var sessionMap: [UUID: ReadingSession] = [:]
                let existingSessions = try modelContext.fetch(FetchDescriptor<ReadingSession>())
                for s in existingSessions {
                    sessionMap[s.id] = s
                }
                
                for sDTO in package.sessions {
                    let book = sDTO.bookId != nil ? bookMap[sDTO.bookId!] : nil
                    if let existing = sessionMap[sDTO.id] {
                        existing.book = book
                        existing.startedAt = sDTO.startedAt
                        existing.endedAt = sDTO.endedAt
                        existing.statusRawValue = sDTO.status
                        existing.accumulatedActiveSeconds = sDTO.accumulatedActiveSeconds
                        existing.pausedDurationSeconds = sDTO.pausedDurationSeconds
                        existing.startPage = sDTO.startPage
                        existing.endPage = sDTO.endPage
                        existing.notes = sDTO.notes
                        existing.updatedAt = sDTO.updatedAt
                    } else {
                        let newSession = ReadingSession(
                            id: sDTO.id,
                            book: book,
                            startedAt: sDTO.startedAt,
                            endedAt: sDTO.endedAt,
                            status: SessionStatus(rawValue: sDTO.status) ?? .completed,
                            accumulatedActiveSeconds: sDTO.accumulatedActiveSeconds,
                            pausedDurationSeconds: sDTO.pausedDurationSeconds,
                            startPage: sDTO.startPage,
                            endPage: sDTO.endPage,
                            notes: sDTO.notes,
                            createdAt: sDTO.createdAt,
                            updatedAt: sDTO.updatedAt
                        )
                        modelContext.insert(newSession)
                        sessionMap[newSession.id] = newSession
                    }
                }
                
                // Import Journal Entries
                var journalMap: [UUID: JournalEntry] = [:]
                let existingJournals = try modelContext.fetch(FetchDescriptor<JournalEntry>())
                for j in existingJournals {
                    journalMap[j.id] = j
                }
                
                for jDTO in package.journalEntries {
                    let book = jDTO.bookId != nil ? bookMap[jDTO.bookId!] : nil
                    if let existing = journalMap[jDTO.id] {
                        existing.book = book
                        existing.content = jDTO.content
                        existing.entryTypeRawValue = jDTO.entryType
                        existing.pageNumber = jDTO.pageNumber
                        existing.isFavorite = jDTO.isFavorite
                        existing.updatedAt = jDTO.updatedAt
                    } else {
                        let newEntry = JournalEntry(
                            id: jDTO.id,
                            book: book,
                            content: jDTO.content,
                            entryType: JournalEntryType(rawValue: jDTO.entryType) ?? .note,
                            pageNumber: jDTO.pageNumber,
                            isFavorite: jDTO.isFavorite,
                            createdAt: jDTO.createdAt,
                            updatedAt: jDTO.updatedAt
                        )
                        modelContext.insert(newEntry)
                        journalMap[newEntry.id] = newEntry
                    }
                }
                
                // Import Goals
                if let gDTO = package.goals {
                    activeGoal.dailyMinutes = gDTO.dailyMinutes
                    activeGoal.dailyPages = gDTO.dailyPages
                    activeGoal.yearlyBookTarget = gDTO.yearlyBookTarget
                    if let rw = gDTO.restWeekdaysRaw {
                        activeGoal.restWeekdaysRaw = rw
                    }
                    if let freeze = gDTO.autoStreakFreezeEnabled {
                        activeGoal.autoStreakFreezeEnabled = freeze
                    }
                }
                
                try modelContext.save()
                loadGoalValues()
                
                // Sync updated reading progress and book cache to Widget & Shortcuts
                IncomingShareProcessor.refreshBookCache(in: modelContext)
                IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
                
                importSuccessMessage = "Successfully imported \(package.books.count) books, \(package.sessions.count) sessions, and \(package.journalEntries.count) journal notes."
                importErrorMessage = nil
                showingAlert = true
    }
}

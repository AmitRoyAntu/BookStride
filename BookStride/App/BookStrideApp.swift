//
//  BookStrideApp.swift
//  BookStride
//
//  Application entry point and SwiftData schema container initialization.
//

import SwiftUI
import SwiftData
#if os(macOS)
import AppKit
#endif

@main
struct BookStrideApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var themeManager = StudioThemeManager.shared
    
    let container: ModelContainer
    
    init() {
        do {
            let schema = Schema([
                Book.self,
                ReadingSession.self,
                ReadingGoal.self,
                JournalEntry.self,
                BookPageAnnotation.self
            ])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            container = try ModelContainer(for: schema, configurations: [config])
            Self.ensureDocumentsDirectoryInitialized()
        } catch {
            fatalError("Failed to initialize SwiftData container: \(error.localizedDescription)")
        }
    }
    
    var body: some Scene {
        WindowGroup {
            AppNavigationSplitView()
                .BookStrideBackground()
                .preferredColorScheme(themeManager.appearanceMode.colorScheme)
                #if os(macOS)
                .frame(minWidth: 960, minHeight: 640)
                .onAppear {
                    applyMacOSAppearance(themeManager.appearanceMode)
                }
                .onChange(of: themeManager.appearanceMode) { _, newMode in
                    applyMacOSAppearance(newMode)
                }
                #endif
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        ReadingTimerService.shared.restoreActiveSession()
                        IncomingShareProcessor.processPendingShares(modelContext: container.mainContext)
                        IncomingShareProcessor.reconcileExternalUpdates(modelContext: container.mainContext)
                        if let pendingAction = ExternalSyncQueue.consumePendingLaunchAction() {
                            if pendingAction == "start" {
                                if ReadingTimerService.shared.activeState == nil {
                                    ReadingTimerService.shared.shouldTriggerBookPicker = true
                                } else {
                                    ReadingTimerService.shared.shouldOpenTimerModal = true
                                }
                            } else if pendingAction == "timer" {
                                ReadingTimerService.shared.shouldOpenTimerModal = true
                            }
                        }
                        performAutoBackup()
                        SharedBackupFolderService.shared.checkForNewerRemoteBackupAsync()
                    case .background, .inactive:
                        ReadingTimerService.shared.recalculateElapsed()
                        if newPhase == .background {
                            performAutoBackup()
                        }
                    @unknown default:
                        break
                    }
                }
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
        .modelContainer(container)
        .commands {
            CommandGroup(replacing: .sidebar) {
                Button("Toggle Navigation Bar") {
                    let current = UserDefaults.standard.bool(forKey: "BookStride_isSidebarCollapsed")
                    UserDefaults.standard.set(!current, forKey: "BookStride_isSidebarCollapsed")
                }
                .keyboardShortcut("\\", modifiers: [.command])
            }
            CommandMenu("Reading Timer") {
                Button("Start Reading Session...") {
                    if ReadingTimerService.shared.activeState == nil {
                        ReadingTimerService.shared.shouldTriggerBookPicker = true
                    } else {
                        ReadingTimerService.shared.shouldOpenTimerModal = true
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])
                
                Button("Pause / Resume Session") {
                    if ReadingTimerService.shared.isPaused {
                        ReadingTimerService.shared.resumeSession()
                    } else if ReadingTimerService.shared.isRunning {
                        ReadingTimerService.shared.pauseSession()
                    }
                }
                .keyboardShortcut("p", modifiers: [.command])
            }
        }
    }
    
    private func handleIncomingURL(_ url: URL) {
        IncomingShareProcessor.processPendingShares(modelContext: container.mainContext)
        IncomingShareProcessor.reconcileExternalUpdates(modelContext: container.mainContext)
        IncomingShareProcessor.processDirectURL(url, in: container.mainContext)
        guard url.scheme == "bookstride" else { return }
        switch url.host {
        case "timer", "session":
            ReadingTimerService.shared.shouldOpenTimerModal = true
        case "start":
            if ReadingTimerService.shared.activeState == nil {
                ReadingTimerService.shared.shouldTriggerBookPicker = true
            } else {
                ReadingTimerService.shared.shouldOpenTimerModal = true
            }
        case "incoming":
            // Direct share handoff received and processed into SwiftData
            break
        default:
            ReadingTimerService.shared.shouldOpenTimerModal = true
        }
    }
    
    @MainActor
    private func performAutoBackup() {
        SwiftDataBackupCoordinator.performAutoBackup(in: container.mainContext)
    }
    
    #if os(macOS)
    @MainActor
    private func applyMacOSAppearance(_ mode: BookStrideAppearanceMode) {
        switch mode {
        case .system:
            NSApplication.shared.appearance = nil
        case .light:
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }
    #endif
    
    private static func ensureDocumentsDirectoryInitialized() {
        let fileManager = FileManager.default
        guard let docsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        
        let readmeURL = docsURL.appendingPathComponent("About BookStride Backups.txt")
        if !fileManager.fileExists(atPath: readmeURL.path) {
            let readme = """
            BookStride Documents & Backups
            ==============================
            This folder stores your offline BookStride reading journal, backups, and exports.
            
            All data is saved locally on this iPad.
            You can copy the files in the 'Backups' subfolder to iCloud Drive or your computer at any time.
            """
            try? readme.write(to: readmeURL, atomically: true, encoding: .utf8)
        }
        
        let backupsDir = docsURL.appendingPathComponent("Backups", isDirectory: true)
        if !fileManager.fileExists(atPath: backupsDir.path) {
            try? fileManager.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        }
    }
}


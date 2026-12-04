//
//  ActiveSessionView.swift
//  BookStride
//
//  Dedicated full-focus screen for an active reading session.
//

import SwiftUI
import SwiftData
#if canImport(UIKit)
import UIKit
#endif

public struct ActiveSessionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var timerService: ReadingTimerService
    
    public var associatedBook: Book?
    public var onFinish: (Int?, String?) -> Void
    
    @State private var showingFinishConfirmation: Bool = false
    @State private var showingCancelConfirmation: Bool = false
    @State private var showingScanQuoteSheet: Bool = false
    @State private var showingQuickNoteSheet: Bool = false
    @State private var endPageString: String = ""
    @State private var sessionNotes: String = ""
    @State private var showingPageValidationError: Bool = false
    @State private var pageValidationError: String = ""
    @State private var sessionTargetMinutes: Int? = nil
    @State private var keepScreenAwake: Bool = false
    @State private var didCelebrateTarget: Bool = false
    
    private let targetPresets = [15, 25, 45, 60]
    
    public init(
        timerService: ReadingTimerService,
        associatedBook: Book? = nil,
        onFinish: @escaping (Int?, String?) -> Void
    ) {
        self.timerService = timerService
        self.associatedBook = associatedBook
        self.onFinish = onFinish
    }
    
    public var body: some View {
        NavigationStack {
            ZStack {
                BookStrideTheme.warmIvory
                    .ignoresSafeArea()
                
                VStack(spacing: 32) {
                    // Book Header
                    if let book = associatedBook {
                        HStack(spacing: 16) {
                            BookCoverThumbnail(
                                imageData: book.coverImageData,
                                title: book.title,
                                author: book.author,
                                colorHex: book.coverColorHex,
                                iconName: book.coverIcon,
                                width: 70,
                                height: 105,
                                cornerRadius: 6
                            )
                            
                            VStack(alignment: .leading, spacing: 6) {
                                Text(book.title)
                                    .font(.system(.title3, design: .serif, weight: .bold))
                                    .foregroundColor(BookStrideTheme.deepCharcoal)
                                    .lineLimit(2)
                                
                                if !book.author.isEmpty {
                                    Text(book.author)
                                        .font(.subheadline)
                                        .foregroundColor(BookStrideTheme.mutedSlate)
                                }
                                
                                Text(Formatters.formatPages(current: book.currentPage, total: book.totalPages))
                                    .font(.caption)
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                            Spacer()
                        }
                        .padding(20)
                        .BookStrideCardStyle()
                        .padding(.horizontal, 24)
                    }
                    
                    Spacer()
                    
                    // Large Timer Display & Optional Session Target
                    VStack(spacing: 12) {
                        Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                            .font(.system(size: 72, weight: .light, design: .monospaced))
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                        
                        HStack(spacing: 8) {
                            Circle()
                                .fill(timerService.isPaused ? Color.orange : BookStrideTheme.forestGreen)
                                .frame(width: 8, height: 8)
                            
                            Text(timerService.isPaused ? "Session Paused" : "Actively Reading")
                                .font(.caption.weight(.medium))
                                .textCase(.uppercase)
                                .foregroundColor(BookStrideTheme.mutedSlate)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(BookStrideTheme.cardLight)
                        )
                        
                        // Optional Session Target Picker & Countdown Progress
                        VStack(spacing: 8) {
                            HStack(spacing: 6) {
                                targetPresetPill(label: "Open", minutes: nil)
                                ForEach(targetPresets, id: \.self) { mins in
                                    targetPresetPill(label: "\(mins)m", minutes: mins)
                                }
                            }
                            
                            if let targetMins = sessionTargetMinutes {
                                let targetSecs = targetMins * 60
                                let progress = min(1.0, Double(timerService.currentElapsedSeconds) / Double(max(1, targetSecs)))
                                let remaining = max(0, targetSecs - timerService.currentElapsedSeconds)
                                
                                VStack(spacing: 4) {
                                    ProgressView(value: progress)
                                        .tint(remaining == 0 ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                                        .frame(maxWidth: 240)
                                    
                                    if remaining == 0 {
                                        Label("Target of \(targetMins)m reached — keep reading or finish anytime", systemImage: "checkmark.circle.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(BookStrideTheme.forestGreen)
                                    } else {
                                        Text("\(Formatters.formatDuration(seconds: remaining, style: .timer)) remaining in \(targetMins)m focus")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(BookStrideTheme.mutedSlate)
                                    }
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                    
                    // Quick Actions: Open Apple Books & Keep Screen Awake
                    HStack(spacing: 12) {
                        Button {
                            AppleBooksService.openBook(urlString: associatedBook?.appleBooksURL, fallbackToApp: true)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "book.pages")
                                Text(associatedBook?.hasAppleBooksLink == true ? "Open Book in Apple Books" : "Open Apple Books")
                            }
                            .font(.callout.weight(.medium))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(
                                Capsule()
                                    .stroke(BookStrideTheme.forestGreen.opacity(0.4), lineWidth: 1)
                            )
                        }
                        
                        #if canImport(UIKit) && !targetEnvironment(macCatalyst)
                        Button {
                            keepScreenAwake.toggle()
                            updateIdleTimer()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: keepScreenAwake ? "sun.max.fill" : "moon.zzz")
                                Text(keepScreenAwake ? "Screen Awake" : "Auto-Lock")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundColor(keepScreenAwake ? .white : BookStrideTheme.mutedSlate)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                Capsule()
                                    .fill(keepScreenAwake ? BookStrideTheme.forestGreen : BookStrideTheme.cardLight)
                            )
                            .overlay(
                                Capsule()
                                    .stroke(BookStrideTheme.borderLight, lineWidth: keepScreenAwake ? 0 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                        #endif
                    }
                    
                    Spacer()
                    
                    // Primary Controls (Pause/Resume, Finish)
                    HStack(spacing: 24) {
                        // Pause / Resume Button
                        Button {
                            if timerService.isPaused {
                                timerService.resumeSession()
                            } else {
                                timerService.pauseSession()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: timerService.isPaused ? "play.fill" : "pause.fill")
                                Text(timerService.isPaused ? "Resume" : "Pause")
                            }
                            .font(.headline)
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(BookStrideTheme.cardLight)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(BookStrideTheme.borderLight, lineWidth: 1)
                            )
                            .cornerRadius(14)
                        }
                        
                        // Finish Button
                        Button {
                            timerService.pauseSession()
                            if let curr = associatedBook?.currentPage {
                                endPageString = "\(curr)"
                            }
                            showingFinishConfirmation = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                Text("Finish Session")
                            }
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(BookStrideTheme.forestGreen)
                            .cornerRadius(14)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("Reading Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard", role: .destructive) {
                        showingCancelConfirmation = true
                    }
                    .foregroundColor(.red)
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    HStack(spacing: 16) {
                        Button {
                            showingQuickNoteSheet = true
                        } label: {
                            Label("Add Note", systemImage: "square.and.pencil")
                                .foregroundColor(BookStrideTheme.forestGreen)
                        }
                        
                        Button {
                            showingScanQuoteSheet = true
                        } label: {
                            Label("Scan Quote", systemImage: "camera.viewfinder")
                                .foregroundColor(BookStrideTheme.forestGreen)
                        }
                        
                        Button("Minimize") {
                            dismiss()
                        }
                        .foregroundColor(BookStrideTheme.forestGreen)
                    }
                }
            }
            .confirmationDialog(
                "Discard Reading Session?",
                isPresented: $showingCancelConfirmation,
                titleVisibility: .visible
            ) {
                Button("Discard Session", role: .destructive) {
                    timerService.cancelSession()
                    dismiss()
                }
                Button("Keep Reading", role: .cancel) {}
            } message: {
                Text("This will cancel the active timer and will not save reading time.")
            }
            .sheet(isPresented: $showingFinishConfirmation) {
                NavigationStack {
                    Form {
                        Section(header: Text("Session Summary")) {
                            HStack {
                                Text("Time Read:")
                                    .foregroundColor(BookStrideTheme.deepCharcoal)
                                Spacer()
                                Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .full))
                                    .fontWeight(.semibold)
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                        }
                        
                        if associatedBook != nil {
                            Section(header: Text("Progress Update")) {
                                HStack {
                                    Text("Ending Page:")
                                        .foregroundColor(BookStrideTheme.deepCharcoal)
                                    Spacer()
                                    TextField("Page number", text: $endPageString)
                                        .textFieldStyle(.roundedBorder)
                                        .keyboardType(.numberPad)
                                        .multilineTextAlignment(.trailing)
                                        .frame(width: 100)
                                }
                            }
                        }
                        
                        Section(header: Text("Session Notes (Optional)")) {
                            TextField("Any thoughts, favorite lines, or takeaways?", text: $sessionNotes, axis: .vertical)
                                .lineLimit(3...6)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .formStyle(.grouped)
                    .navigationTitle("Finish Reading")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Back") {
                                showingFinishConfirmation = false
                            }
                        }
                        
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                if let end = Int(endPageString.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                    if let start = timerService.activeState?.startPage, end < start {
                                        pageValidationError = "Ending page (\(end)) cannot be less than starting page (\(start))."
                                        showingPageValidationError = true
                                        return
                                    }
                                    if let total = associatedBook?.totalPages, end > total {
                                        pageValidationError = "Ending page (\(end)) cannot exceed total book pages (\(total))."
                                        showingPageValidationError = true
                                        return
                                    }
                                }
                                
                                showingFinishConfirmation = false
                                let page = Int(endPageString.trimmingCharacters(in: .whitespacesAndNewlines))
                                onFinish(page, sessionNotes.isEmpty ? nil : sessionNotes)
                                dismiss()
                            }
                            .fontWeight(.semibold)
                            .foregroundColor(BookStrideTheme.forestGreen)
                        }
                    }
                    .alert("Page Validation", isPresented: $showingPageValidationError) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text(pageValidationError)
                    }
                    .frame(minWidth: 460, idealWidth: 500, minHeight: 340, idealHeight: 400)
                }
            }
            .frame(minWidth: 500, idealWidth: 560, minHeight: 520, idealHeight: 620)
            .sheet(isPresented: $showingScanQuoteSheet) {
                ScanQuoteSheet(preselectedBook: associatedBook)
            }
            .sheet(isPresented: $showingQuickNoteSheet) {
                AddEditJournalEntrySheet(associatedBook: associatedBook, defaultEntryType: .note)
            }
            .onChange(of: timerService.currentElapsedSeconds) { _, newSeconds in
                if let targetMins = sessionTargetMinutes,
                   !didCelebrateTarget,
                   newSeconds >= targetMins * 60 {
                    didCelebrateTarget = true
                    #if canImport(UIKit) && !targetEnvironment(macCatalyst)
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.success)
                    #endif
                }
            }
            .onChange(of: timerService.isPaused) { _, _ in
                updateIdleTimer()
            }
            .onDisappear {
                #if canImport(UIKit) && !targetEnvironment(macCatalyst)
                UIApplication.shared.isIdleTimerDisabled = false
                #endif
            }
        }
    }
    
    private func targetPresetPill(label: String, minutes: Int?) -> some View {
        let isSelected = sessionTargetMinutes == minutes
        return Button {
            sessionTargetMinutes = minutes
            didCelebrateTarget = false
        } label: {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundColor(isSelected ? .white : BookStrideTheme.mutedSlate)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isSelected ? BookStrideTheme.forestGreen : BookStrideTheme.cardLight)
                .cornerRadius(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(BookStrideTheme.borderLight, lineWidth: isSelected ? 0 : 1)
                )
        }
        .buttonStyle(.plain)
    }
    
    private func updateIdleTimer() {
        #if canImport(UIKit) && !targetEnvironment(macCatalyst)
        UIApplication.shared.isIdleTimerDisabled = (keepScreenAwake && timerService.isRunning)
        #endif
    }
}


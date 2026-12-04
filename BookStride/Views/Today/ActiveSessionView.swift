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
    @Query private var goals: [ReadingGoal]
    @Query(sort: \ReadingSession.startedAt, order: .reverse)
    private var allSessions: [ReadingSession]
    
    public var associatedBook: Book?
    public var onFinish: (Int?, String?) -> Void
    
    @State private var showingFinishConfirmation: Bool = false
    @State private var showingCancelConfirmation: Bool = false
    @State private var showingScanQuoteSheet: Bool = false
    @State private var showingQuickNoteSheet: Bool = false
    @State private var endPageString: String = ""
    @State private var livePageValue: Int = 0
    @State private var sessionNotes: String = ""
    @State private var showingPageValidationError: Bool = false
    @State private var pageValidationError: String = ""
    @State private var sessionTargetMinutes: Int? = nil
    @State private var keepScreenAwake: Bool = false
    @State private var isZenMode: Bool = false
    @State private var zenBreathPulse: Bool = false
    @State private var sprintChimeEnabled: Bool = true
    @State private var didCelebrateTarget: Bool = false
    
    private let targetPresets = [15, 25, 45, 60]
    
    private var bookAccentColor: Color {
        guard let hex = associatedBook?.coverColorHex else {
            return BookStrideTheme.forestGreen
        }
        return BookStrideTheme.bookCoverColors[hex] ?? BookStrideTheme.forestGreen
    }
    
    private var dailyGoalSeconds: Int {
        max(60, (goals.first?.dailyMinutes ?? 30) * 60)
    }
    
    private var todayTotalSecondsIncludingActive: Int {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        var completedToday = 0
        for s in allSessions where s.status == .completed {
            let activeSec = s.activeDurationSeconds
            guard activeSec > 0 else { continue }
            let end = s.endedAt ?? s.startedAt.addingTimeInterval(Double(activeSec))
            let allocations = DateUtilities.splitSessionAcrossDays(
                startedAt: s.startedAt,
                endedAt: end,
                activeSeconds: activeSec,
                calendar: cal
            )
            for alloc in allocations where alloc.date == startOfToday {
                completedToday += alloc.activeSeconds
            }
        }
        return completedToday + timerService.currentElapsedSeconds
    }
    
    private var focusRingProgress: Double {
        if let targetMins = sessionTargetMinutes {
            let targetSeconds = Double(max(60, targetMins * 60))
            return Double(timerService.currentElapsedSeconds) / targetSeconds
        }
        return Double(todayTotalSecondsIncludingActive) / Double(dailyGoalSeconds)
    }
    
    private var dailyGoalRemainingMinutes: Int {
        let diff = dailyGoalSeconds - todayTotalSecondsIncludingActive
        return max(0, Int(ceil(Double(diff) / 60.0)))
    }
    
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
            GeometryReader { geo in
                ZStack {
                    if isZenMode {
                        quietZenHUDView
                            .transition(.opacity)
                    } else if geo.size.width < 430 {
                        compactSplitCompanionView
                    } else {
                        standardTimerView
                    }
                }
            }
            .animation(.easeInOut(duration: 0.35), value: isZenMode)
            .navigationTitle(isZenMode ? "" : "Reading Session")
            .navigationBarTitleDisplayMode(.inline)
            #if os(iOS)
            .toolbar(isZenMode ? .hidden : .visible, for: .navigationBar)
            #endif
            .toolbar {
                if !isZenMode {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Discard", role: .destructive) {
                            showingCancelConfirmation = true
                        }
                        .foregroundColor(.red)
                    }
                    
                    ToolbarItem(placement: .confirmationAction) {
                        HStack(spacing: 12) {
                            Button {
                                withAnimation { isZenMode.toggle() }
                            } label: {
                                Label("Zen HUD", systemImage: "moon.stars")
                                    .labelStyle(.iconOnly)
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                            .accessibilityLabel("Zen HUD")
                            
                            Button {
                                showingQuickNoteSheet = true
                            } label: {
                                Label("Add Note", systemImage: "square.and.pencil")
                                    .labelStyle(.iconOnly)
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                            .accessibilityLabel("Add Note")
                            
                            Button {
                                showingScanQuoteSheet = true
                            } label: {
                                Label("Scan Quote", systemImage: "camera.viewfinder")
                                    .labelStyle(.iconOnly)
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                            .accessibilityLabel("Scan Quote")
                            
                            Button("Minimize") {
                                dismiss()
                            }
                            .foregroundColor(BookStrideTheme.forestGreen)
                        }
                    }
                }
            }
            .onAppear {
                livePageValue = associatedBook?.currentPage ?? timerService.activeState?.startPage ?? 0
                endPageString = "\(livePageValue)"
                syncSprintNotification()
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
                            Section(header: Text("Quick Ending Page (Tap or Slide)")) {
                                HStack {
                                    Text("Ending Page:")
                                        .foregroundColor(BookStrideTheme.deepCharcoal)
                                    Spacer()
                                    Text("\(livePageValue)")
                                        .font(.title3.monospacedDigit().weight(.bold))
                                        .foregroundColor(BookStrideTheme.forestGreen)
                                    if let total = associatedBook?.totalPages {
                                        Text("/ \(total)")
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundColor(BookStrideTheme.mutedSlate)
                                    }
                                }
                                
                                QuickPageStepperControl(
                                    page: $livePageValue,
                                    minPage: timerService.activeState?.startPage ?? 0,
                                    maxPage: associatedBook?.totalPages,
                                    compact: false
                                ) { newVal in
                                    endPageString = "\(newVal)"
                                }
                                .padding(.vertical, 4)
                                
                                HStack {
                                    Text("Exact Page:")
                                        .font(.caption)
                                        .foregroundColor(BookStrideTheme.mutedSlate)
                                    Spacer()
                                    TextField("Page number", text: $endPageString)
                                        .textFieldStyle(.roundedBorder)
                                        .keyboardType(.numberPad)
                                        .multilineTextAlignment(.trailing)
                                        .frame(width: 100)
                                        .onChange(of: endPageString) { _, text in
                                            if let parsed = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), parsed >= 0 {
                                                livePageValue = parsed
                                            }
                                        }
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
                    #if os(macOS)
                    .frame(minWidth: 460, idealWidth: 500, minHeight: 340, idealHeight: 400)
                    #endif
                }
            }
            #if os(macOS)
            .frame(minWidth: 500, idealWidth: 560, minHeight: 520, idealHeight: 620)
            #endif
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
                    if sprintChimeEnabled {
                        NotificationService.shared.playSprintCompletionChime()
                    }
                    #if canImport(UIKit) && !targetEnvironment(macCatalyst)
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.success)
                    #endif
                }
            }
            .onChange(of: timerService.isPaused) { _, _ in
                updateIdleTimer()
                syncSprintNotification()
            }
            .onChange(of: sessionTargetMinutes) { _, _ in
                syncSprintNotification()
            }
            .onDisappear {
                NotificationService.shared.cancelSprintCompletionNotification()
                #if canImport(UIKit) && !targetEnvironment(macCatalyst)
                UIApplication.shared.isIdleTimerDisabled = false
                #endif
            }
        }
    }
    
    // MARK: - Subviews (Standard, Quiet Zen HUD & Compact Split-View Companion)
    
    private var standardTimerView: some View {
        ZStack {
            Color.clear
                .BookStrideBackground()
            
            // Ambient cover-tinted radial aura
            RadialGradient(
                colors: [
                    (timerService.isPaused ? BookStrideTheme.streakAmber : bookAccentColor).opacity(zenBreathPulse ? 0.16 : 0.08),
                    Color.clear
                ],
                center: .center,
                startRadius: 20,
                endRadius: 340
            )
            .ignoresSafeArea()
            
            VStack(spacing: 0) {
                ScrollView(showsIndicators: true) {
                    VStack(spacing: 20) {
                        if let book = associatedBook {
                            HStack(spacing: 16) {
                                BookCoverThumbnail(
                                    imageData: book.coverImageData,
                                    title: book.title,
                                    author: book.author,
                                    colorHex: book.coverColorHex,
                                    iconName: book.coverIcon,
                                    width: 60,
                                    height: 90,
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
                                    
                                    Text(Formatters.formatPages(current: livePageValue, total: book.totalPages))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundColor(BookStrideTheme.forestGreen)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .BookStrideSurface(.inset, cornerRadius: 10)
                                        .bookStrideNumericTransition(value: livePageValue)
                                }
                                Spacer()
                            }
                            .padding(16)
                            .background(
                                LinearGradient(
                                    colors: [bookAccentColor.opacity(0.08), Color.clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            )
                            .BookStrideSurface(.hero, cornerRadius: 16)
                            .padding(.horizontal, 24)
                        }
                        
                        VStack(spacing: 14) {
                            CircularProgressRing(
                                progress: focusRingProgress,
                                lineWidth: 12,
                                strokeColor: timerService.isPaused ? BookStrideTheme.streakAmber : bookAccentColor,
                                trackColor: BookStrideTheme.warmBeige.opacity(0.28),
                                useGradient: !timerService.isPaused,
                                showsGlow: true
                            ) {
                                VStack(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                                            .frame(width: 7, height: 7)
                                        Text(timerService.isPaused ? "PAUSED" : "READING")
                                            .font(.caption2.weight(.semibold))
                                            .tracking(1.6)
                                            .foregroundColor(BookStrideTheme.mutedSlate)
                                    }
                                    
                                    Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                                        .font(.system(size: 48, weight: .light, design: .monospaced))
                                        .foregroundColor(BookStrideTheme.deepCharcoal)
                                        .minimumScaleFactor(0.7)
                                        .lineLimit(1)
                                        .bookStrideNumericTransition(value: timerService.currentElapsedSeconds)
                                    
                                    if dailyGoalRemainingMinutes == 0 {
                                        Label("Daily goal met!", systemImage: "checkmark.seal.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(BookStrideTheme.forestGreen)
                                    } else {
                                        Text("\(dailyGoalRemainingMinutes)m to daily goal")
                                            .font(.caption2.weight(.medium))
                                            .foregroundColor(BookStrideTheme.mutedSlate)
                                            .bookStrideNumericTransition(value: dailyGoalRemainingMinutes)
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                            .frame(width: 232, height: 232)
                            
                            sprintTargetControls
                        }
                        
                        if associatedBook != nil {
                            VStack(spacing: 6) {
                                Text("Quick Page Bump • p. \(livePageValue)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundColor(BookStrideTheme.mutedSlate)
                                    .bookStrideNumericTransition(value: livePageValue)
                                QuickPageStepperControl(
                                    page: $livePageValue,
                                    minPage: timerService.activeState?.startPage ?? 0,
                                    maxPage: associatedBook?.totalPages,
                                    compact: true
                                ) { newVal in
                                    endPageString = "\(newVal)"
                                }
                            }
                            .padding(.horizontal, 24)
                        }
                        
                        // Quick Actions: Open Apple Books & Keep Screen Awake
                        HStack(spacing: 10) {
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
                                .background(Capsule().stroke(BookStrideTheme.forestGreen.opacity(0.4), lineWidth: 1))
                            }
                            .buttonStyle(TactileCardButtonStyle())
                            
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
                                .background(Capsule().fill(keepScreenAwake ? BookStrideTheme.forestGreen : BookStrideTheme.cardLight))
                                .overlay(Capsule().stroke(BookStrideTheme.borderLight, lineWidth: keepScreenAwake ? 0 : 1))
                            }
                            .buttonStyle(TactileCardButtonStyle())
                            #endif
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
                
                Divider()
                    .overlay(BookStrideTheme.borderLight)
                
                sessionPrimaryControls
                    .padding(.top, 14)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                zenBreathPulse = true
            }
        }
    }
    
    private var quietZenHUDView: some View {
        let twilightBg = Color(red: 20/255, green: 22/255, blue: 25/255)
        let copperGlow = Color(red: 196/255, green: 130/255, blue: 58/255)
        
        return VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    withAnimation { isZenMode = false }
                } label: {
                    Label("Exit Zen", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            
            ScrollView(showsIndicators: false) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (timerService.isPaused ? copperGlow : BookStrideTheme.forestGreen).opacity(zenBreathPulse ? 0.34 : 0.14),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 30,
                                endRadius: 150
                            )
                        )
                        .frame(width: 280, height: 280)
                        .scaleEffect(zenBreathPulse ? 1.06 : 0.94)
                    
                    VStack(spacing: 12) {
                        if let title = associatedBook?.title {
                            Text(title)
                                .font(.system(.headline, design: .serif))
                                .foregroundColor(.white.opacity(0.78))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .padding(.horizontal, 36)
                        }
                        
                        Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                            .font(.system(size: 68, weight: .ultraLight, design: .monospaced))
                            .foregroundColor(.white.opacity(0.95))
                            .bookStrideNumericTransition(value: timerService.currentElapsedSeconds)
                        
                        Text(timerService.isPaused ? "PAUSED" : "QUIET FOCUS")
                            .font(.caption2.weight(.semibold))
                            .tracking(2.5)
                            .foregroundColor(.white.opacity(0.5))
                        
                        if let targetMins = sessionTargetMinutes {
                            let remaining = max(0, targetMins * 60 - timerService.currentElapsedSeconds)
                            Text(remaining == 0 ? "\(targetMins)m sprint done" : "\(Formatters.formatDuration(seconds: remaining, style: .timer)) left")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(copperGlow.opacity(0.9))
                                .padding(.top, 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
            
            HStack(spacing: 14) {
                if associatedBook != nil {
                    Button {
                        let maxP = associatedBook?.totalPages ?? Int.max
                        livePageValue = min(maxP, livePageValue + 5)
                        endPageString = "\(livePageValue)"
                    } label: {
                        Text("+5p (p.\(livePageValue))")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundColor(.white.opacity(0.85))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                }
                
                Button {
                    if timerService.isPaused {
                        timerService.resumeSession()
                    } else {
                        timerService.pauseSession()
                    }
                } label: {
                    Label(timerService.isPaused ? "Resume" : "Pause", systemImage: timerService.isPaused ? "play.fill" : "pause.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
                
                Button {
                    timerService.pauseSession()
                    isZenMode = false
                    endPageString = "\(livePageValue)"
                    showingFinishConfirmation = true
                } label: {
                    Label("Finish", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(BookStrideTheme.forestGreen))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(twilightBg.ignoresSafeArea())
        .onAppear {
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) {
                zenBreathPulse = true
            }
        }
    }
    
    /// Compact vertical layout automatically shown in iPad Slide Over or narrow Split View next to Apple Books.
    private var compactSplitCompanionView: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: true) {
                VStack(spacing: 18) {
                    if let book = associatedBook {
                        VStack(spacing: 4) {
                            Text(book.title)
                                .font(.system(.headline, design: .serif, weight: .bold))
                                .foregroundColor(BookStrideTheme.deepCharcoal)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                            Text("Page \(livePageValue)\(book.totalPages != nil ? " of \(book.totalPages!)" : "")")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(BookStrideTheme.forestGreen)
                        }
                        .padding(.horizontal, 16)
                    }
                    
                    Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                        .font(.system(size: 52, weight: .light, design: .monospaced))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .bookStrideNumericTransition(value: timerService.currentElapsedSeconds)
                    
                    sprintTargetControls
                    
                    if associatedBook != nil {
                        QuickPageStepperControl(
                            page: $livePageValue,
                            minPage: timerService.activeState?.startPage ?? 0,
                            maxPage: associatedBook?.totalPages,
                            compact: true
                        ) { newVal in
                            endPageString = "\(newVal)"
                        }
                        .padding(.horizontal, 16)
                    }
                    
                    Button {
                        AppleBooksService.openBook(urlString: associatedBook?.appleBooksURL, fallbackToApp: true)
                    } label: {
                        Label("Open Apple Books", systemImage: "book.pages")
                            .font(.callout.weight(.medium))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12).stroke(BookStrideTheme.forestGreen.opacity(0.4), lineWidth: 1))
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.vertical, 18)
            }
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
            
            sessionPrimaryControls
                .padding(.top, 14)
        }
        .background(BookStrideTheme.warmIvory.ignoresSafeArea())
    }
    
    private var sprintTargetControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                targetPresetPill(label: "Open", minutes: nil)
                ForEach(targetPresets, id: \.self) { mins in
                    targetPresetPill(label: "\(mins)m", minutes: mins)
                }
                
                if sessionTargetMinutes != nil {
                    Button {
                        sprintChimeEnabled.toggle()
                    } label: {
                        Image(systemName: sprintChimeEnabled ? "bell.fill" : "bell.slash")
                            .font(.caption)
                            .foregroundColor(sprintChimeEnabled ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                            .padding(6)
                            .background(Circle().fill(BookStrideTheme.cardLight))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Toggle sprint completion chime")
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
                            .multilineTextAlignment(.center)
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
    
    private var sessionPrimaryControls: some View {
        HStack(spacing: 16) {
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
                .BookStrideSurface(.standard, cornerRadius: 14)
            }
            .buttonStyle(TactileCardButtonStyle())
            
            Button {
                timerService.pauseSession()
                endPageString = "\(livePageValue)"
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
                .shadow(color: BookStrideTheme.forestGreen.opacity(0.25), radius: 8, x: 0, y: 3)
            }
            .buttonStyle(TactileCardButtonStyle())
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }
    
    private func syncSprintNotification() {
        guard let targetMins = sessionTargetMinutes,
              timerService.isRunning else {
            NotificationService.shared.cancelSprintCompletionNotification()
            return
        }
        let remaining = (targetMins * 60) - timerService.currentElapsedSeconds
        if remaining > 0 {
            NotificationService.shared.scheduleSprintCompletionNotification(
                afterSeconds: remaining,
                targetMinutes: targetMins,
                bookTitle: associatedBook?.title
            )
        } else {
            NotificationService.shared.cancelSprintCompletionNotification()
        }
    }
    
    private func targetPresetPill(label: String, minutes: Int?) -> some View {
        let isSelected = sessionTargetMinutes == minutes
        return Button {
            withAnimation(BookStrideMotion.snappy) {
                sessionTargetMinutes = minutes
                didCelebrateTarget = false
            }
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
        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))
    }
    
    private func updateIdleTimer() {
        #if canImport(UIKit) && !targetEnvironment(macCatalyst)
        UIApplication.shared.isIdleTimerDisabled = (keepScreenAwake && timerService.isRunning)
        #endif
    }
}


import SwiftUI
import SwiftData
import Combine
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
public final class ReaderPresentationCoordinator: ObservableObject {
    public static let shared = ReaderPresentationCoordinator()
    @Published public var activeBook: Book?

    private init() {}

    public func open(_ book: Book) {
        activeBook = book
    }

    public func close() {
        activeBook = nil
    }
}

public extension View {
    @ViewBuilder
    func presentBookReader(item bookBinding: Binding<Book?>) -> some View {
        #if os(iOS)
        self.fullScreenCover(item: bookBinding) { book in
            BookReaderContainerView(book: book)
        }
        #else
        self.onChange(of: bookBinding.wrappedValue?.id) { _, _ in
            if let target = bookBinding.wrappedValue {
                ReaderPresentationCoordinator.shared.open(target)
                bookBinding.wrappedValue = nil
            }
        }
        #endif
    }

    @ViewBuilder
    func presentBookReader(isPresented: Binding<Bool>, book: Book) -> some View {
        #if os(iOS)
        self.fullScreenCover(isPresented: isPresented) {
            BookReaderContainerView(book: book)
        }
        #else
        self.onChange(of: isPresented.wrappedValue) { _, shouldOpen in
            if shouldOpen {
                ReaderPresentationCoordinator.shared.open(book)
                isPresented.wrappedValue = false
            }
        }
        #endif
    }
}

public struct BookReaderContainerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    public let book: Book

    private var timerService: ReadingTimerService { ReadingTimerService.shared }
    @ObservedObject private var fileBookmarkService = BookFileBookmarkService.shared

    @AppStorage(ReaderPreferenceKeys.paperTheme) private var paperThemeRaw: String = ReaderPaperTheme.ivory.rawValue
    @AppStorage(ReaderPreferenceKeys.pdfLayoutMode) private var pdfLayoutRaw: String = PDFPageLayoutMode.singleSwipe.rawValue
    @AppStorage(ReaderPreferenceKeys.pdfRendererPreference) private var pdfRendererRaw: String = PDFRendererPreference.automatic.rawValue
    @AppStorage(ReaderPreferenceKeys.enhanceScanContrast) private var enhanceScanContrast: Bool = false
    @AppStorage(ReaderPreferenceKeys.trimScanMargins) private var trimScanMargins: Bool = false
    @AppStorage(ReaderPreferenceKeys.landscapeSpreadEnabled) private var landscapeSpreadEnabled: Bool = true
    @AppStorage(ReaderPreferenceKeys.autoHideToolbars) private var autoHideToolbars: Bool = true
    @AppStorage(ReaderPreferenceKeys.pencilOnlyDrawing) private var pencilOnlyDrawing: Bool = false
    @AppStorage(ReaderPreferenceKeys.epubFontSize) private var epubFontSize: Double = 19.0
    @AppStorage(ReaderPreferenceKeys.epubLineHeight) private var epubLineHeight: Double = 1.65
    @AppStorage(ReaderPreferenceKeys.keepScreenAwake) private var keepScreenAwake: Bool = true

    @State private var openedHandle: ScopedBookFileHandle?
    @State private var isLoadingFile: Bool = true
    @State private var loadErrorMessage: String?
    @State private var detectedJPEG2000: Bool = false

    @State private var currentPageNumber: Int = 1
    @State private var scrubberPageValue: Double = 1
    @State private var isScrubbing: Bool = false

    @State private var totalPDFPages: Int = 0
    @State private var pdfOutline: [PDFOutlineNode] = []
    @State private var navigationRequest: ReaderPageJumpRequest?

    @State private var epubArchiveData: Data?
    @State private var epubChapters: [EPUBChapterItem] = []
    @State private var currentChapterIndex: Int = 0
    @State private var currentChapterHTML: String = ""

    @State private var isChromeVisible: Bool = true
    @State private var chromeAutoHideTask: Task<Void, Never>?
    @State private var showingOutlineSheet: Bool = false
    @State private var showingDisplayPopover: Bool = false
    @State private var showingGoToPagePopover: Bool = false
    @State private var showingMarginNotePopover: Bool = false
    @State private var marginNoteDraft: String = ""
    @State private var goToPageInput: String = ""
    @State private var pdfZoomScale: CGFloat = 1.0

    // Quote Capture & Live Text Selection
    @State private var pageSnapshotProvider: (() async -> PDFPageSnapshot?)?
    @State private var isCapturingQuoteSnapshot: Bool = false
    @State private var quoteCapturePayload: ReaderQuoteCapturePayload?
    @State private var liveTextSelection: (page: Int, text: String)?

    // Non-destructive Markup & Annotations
    @State private var pageAnnotationsByPage: [Int: BookPageAnnotation] = [:]
    @State private var isMarkupMode: Bool = false
    @State private var activeMarkupTool: ReaderMarkupTool = .highlighter
    @State private var activeMarkupColor: ReaderMarkupColor = .sunbeam

    @State private var showingRelinkImporter: Bool = false
    @State private var showingFolderLinkImporter: Bool = false
    @State private var showingOtherBookTimerAlert: Bool = false
    @State private var otherTimerBookTitle: String = ""
    @State private var isUntimedReadingMode: Bool = false
    @State private var isAutoPausedForInactivity: Bool = false
    @State private var lastInteractionDate: Date = Date()
    @State private var sessionClosedAlready: Bool = false
    #if os(macOS)
    @State private var isMacFullScreen: Bool = false
    @FocusState private var isMacReaderFocused: Bool
    #endif

    private let inactivityCheckTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    public init(book: Book) {
        self.book = book
    }

    private var theme: ReaderPaperTheme {
        ReaderPaperTheme(rawValue: paperThemeRaw) ?? .ivory
    }

    private var pdfLayoutMode: PDFPageLayoutMode {
        PDFPageLayoutMode(rawValue: pdfLayoutRaw) ?? .singleSwipe
    }

    private var pdfRendererPreference: PDFRendererPreference {
        PDFRendererPreference(rawValue: pdfRendererRaw) ?? .automatic
    }

    private var shouldUsePDFium: Bool {
        switch pdfRendererPreference {
        case .automatic:
            return detectedJPEG2000
        case .applePDFKit:
            return false
        case .pdfium:
            return true
        }
    }

    private var activeFormat: BookSourceFormat {
        openedHandle?.format ?? book.sourceFormat
    }

    private var isTrackingThisBook: Bool {
        !isUntimedReadingMode && timerService.activeState?.bookId == book.id
    }

    private var effectiveTotalPages: Int? {
        if activeFormat == .pdf && totalPDFPages > 0 {
            return totalPDFPages
        }
        if let stored = book.totalPages, stored > 0 {
            return stored
        }
        if activeFormat == .epub && !epubChapters.isEmpty {
            return epubChapters.count
        }
        return nil
    }

    private var progressFraction: Double {
        guard let total = effectiveTotalPages, total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(currentPageNumber) / Double(total)))
    }

    private var canvasBackgroundColor: Color {
        switch theme {
        case .ivory:
            return Color(red: 0.984, green: 0.976, blue: 0.961)
        case .sepia:
            return Color(red: 0.955, green: 0.915, blue: 0.835)
        case .twilight:
            return Color(red: 0.08, green: 0.09, blue: 0.11)
        }
    }

    public var body: some View {
        ZStack {
            canvasBackgroundColor
                .ignoresSafeArea()

            if isLoadingFile {
                loadingStateView
            } else if let errorMessage = loadErrorMessage {
                missingFileRecoveryView(errorMessage: errorMessage)
            } else if let handle = openedHandle {
                readerDocumentCanvas(for: handle)
            }

            if isMarkupMode && activeFormat == .pdf && shouldUsePDFium {
                VStack {
                    Spacer()
                    markupFloatingToolbar
                        .padding(.bottom, 18)
                        .padding(.horizontal, 16)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if isChromeVisible {
                VStack(spacing: 0) {
                    topReaderToolbar
                    Spacer()
                    if openedHandle != nil && loadErrorMessage == nil {
                        bottomScrubberBar
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if openedHandle != nil {
                collapsedHUDPill
            }

            if let liveSelection = liveTextSelection, !isMarkupMode {
                VStack {
                    Spacer()
                    liveTextSaveQuoteBanner(page: liveSelection.page, text: liveSelection.text)
                        .padding(.bottom, isChromeVisible ? 98 : 26)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if isAutoPausedForInactivity {
                VStack {
                    Spacer()
                    inactivityBanner
                        .padding(.bottom, isChromeVisible ? 110 : 32)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .preferredColorScheme(theme.isDark ? .dark : nil)
        #if os(macOS)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focused($isMacReaderFocused)
        .focusEffectDisabled()
        .onKeyPress { press in
            handleMacKeyPress(press)
        }
        .onAppear {
            syncMacFullScreenState()
            DispatchQueue.main.async {
                isMacReaderFocused = true
            }
        }
        .onChange(of: hasActiveOverlayOrPopover) { _, hasOverlay in
            if !hasOverlay {
                DispatchQueue.main.async {
                    isMacReaderFocused = true
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            syncMacFullScreenState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            syncMacFullScreenState()
        }
        #endif
        .task {
            await prepareReaderSession()
        }
        .onAppear {
            updateIdleTimer(disabled: keepScreenAwake)
        }
        .onChange(of: keepScreenAwake) { _, newValue in
            updateIdleTimer(disabled: newValue)
        }
        .onChange(of: currentPageNumber) { _, newPage in
            handleLivePageChange(newPage)
        }
        .onReceive(inactivityCheckTimer) { now in
            checkInactivity(now: now)
        }
        .onDisappear {
            chromeAutoHideTask?.cancel()
            updateIdleTimer(disabled: false)
            if !sessionClosedAlready {
                persistAndFinalizeSessionIfNeeded()
            }
        }
        .onChange(of: isChromeVisible) { _, visible in
            if visible {
                scheduleChromeAutoHide()
            } else {
                chromeAutoHideTask?.cancel()
            }
        }
        .onChange(of: hasActiveOverlayOrPopover) { _, hasOverlay in
            if hasOverlay {
                chromeAutoHideTask?.cancel()
            } else if isChromeVisible {
                scheduleChromeAutoHide()
            }
        }
        .onChange(of: isScrubbing) { _, scrubbing in
            if scrubbing {
                chromeAutoHideTask?.cancel()
            } else if isChromeVisible {
                scheduleChromeAutoHide()
            }
        }
        .sheet(item: $quoteCapturePayload) { payload in
            ScanQuoteSheet(
                preselectedBook: book,
                initialImage: payload.image,
                initialExtractedText: payload.initialText,
                initialPageNumber: payload.pageNumber
            )
        }
        .sheet(isPresented: $showingOutlineSheet) {
            ReaderNavigationDrawerView(
                book: book,
                format: activeFormat,
                pdfOutline: pdfOutline,
                epubChapters: epubChapters,
                currentChapterIndex: currentChapterIndex,
                currentPage: currentPageNumber,
                isDarkTheme: theme.isDark,
                pageNotes: pageNotesMap,
                annotatedPages: Set(pageAnnotationsByPage.filter { $0.value.hasVisibleMarkup }.keys),
                onSelectPage: { page in
                    showingOutlineSheet = false
                    jumpToPage(page)
                },
                onSelectEPUBChapter: { index in
                    showingOutlineSheet = false
                    openEPUBChapter(at: index)
                },
                onToggleBookmark: { page in
                    book.toggleBookmark(forPage: page)
                    book.updatedAt = Date()
                    try? modelContext.save()
                },
                onUpdatePageNote: { page, updatedNote in
                    saveMarginNote(updatedNote, forPage: page, autoBookmarkIfNonEmpty: false)
                }
            )
        }
        .fileImporter(
            isPresented: $showingRelinkImporter,
            allowedContentTypes: [.pdf, .epub],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let pickedURL = urls.first {
                relinkSelectedBookFile(url: pickedURL)
            }
        }
        .fileImporter(
            isPresented: $showingFolderLinkImporter,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let folderURL = urls.first {
                linkSharedBooksFolderAndRetry(folderURL)
            }
        }
        .alert("Another Reading Timer is Running", isPresented: $showingOtherBookTimerAlert) {
            Button("Switch Timer to This Book") {
                switchActiveTimerToCurrentBook()
            }
            Button("Read Without Timing", role: .cancel) {
                isUntimedReadingMode = true
            }
        } message: {
            Text("A timer is active for \"\(otherTimerBookTitle)\". Would you like to save that session and start timing \"\(book.title)\" instead?")
        }
    }

    // MARK: - Document Canvas

    @ViewBuilder
    private func readerDocumentCanvas(for handle: ScopedBookFileHandle) -> some View {
        switch handle.format {
        case .pdf:
            if shouldUsePDFium {
                PDFiumReaderView(
                    documentURL: handle.fileURL,
                    currentPage: $currentPageNumber,
                    navigationRequest: $navigationRequest,
                    zoomScale: $pdfZoomScale,
                    layoutMode: pdfLayoutMode,
                    theme: theme,
                    isChromeVisible: isChromeVisible && !isMarkupMode,
                    enhanceScanContrast: enhanceScanContrast,
                    trimScanMargins: trimScanMargins,
                    landscapeSpreadEnabled: landscapeSpreadEnabled,
                    isMarkupMode: isMarkupMode,
                    activeMarkupTool: activeMarkupTool,
                    activeMarkupColor: activeMarkupColor,
                    pencilOnlyDrawing: pencilOnlyDrawing,
                    pageHighlights: pageHighlightsMap,
                    pageDrawings: pageDrawingsMap,
                    onDocumentLoaded: { pageCount, outlineNodes in
                        handlePDFDocumentLoaded(pageCount: pageCount, outlineNodes: outlineNodes)
                    },
                    onUserInteraction: {
                        registerUserActivity()
                    },
                    onScrollOrPageTurnInteraction: {
                        autoHideChromeOnScrollOrTurn()
                    },
                    onHighlightsChanged: { pageNumber, highlights in
                        saveHighlights(highlights, forPage: pageNumber)
                    },
                    onDrawingChanged: { pageNumber, drawingData in
                        saveDrawing(drawingData, forPage: pageNumber)
                    },
                    onLiveTextSelectionChanged: { pageNum, selectedText in
                        if let pageNum, let selectedText, !selectedText.isEmpty {
                            liveTextSelection = (pageNum, selectedText)
                        } else {
                            liveTextSelection = nil
                        }
                    },
                    onRegisterSnapshotProvider: { provider in
                        pageSnapshotProvider = provider
                    },
                    onToggleChrome: {
                        withAnimation(BookStrideMotion.snappy) {
                            isChromeVisible.toggle()
                        }
                    }
                )
                .ignoresSafeArea()
            } else {
                ThemedPDFReaderView(
                    documentURL: handle.fileURL,
                    currentPage: $currentPageNumber,
                    navigationRequest: $navigationRequest,
                    layoutMode: pdfLayoutMode,
                    theme: theme,
                    landscapeSpreadEnabled: landscapeSpreadEnabled,
                    onDocumentLoaded: { pageCount, outlineNodes in
                        handlePDFDocumentLoaded(pageCount: pageCount, outlineNodes: outlineNodes)
                    },
                    onUserInteraction: {
                        registerUserActivity()
                    },
                    onScrollOrPageTurnInteraction: {
                        autoHideChromeOnScrollOrTurn()
                    },
                    onRegisterSnapshotProvider: { provider in
                        pageSnapshotProvider = provider
                    },
                    onToggleChrome: {
                        withAnimation(BookStrideMotion.snappy) {
                            isChromeVisible.toggle()
                        }
                    }
                )
                .ignoresSafeArea()
            }
        case .epub, .manual:
            EPUBReaderWebView(
                chapterKey: "\(book.id.uuidString)_\(currentChapterIndex)",
                htmlContent: currentChapterHTML,
                theme: theme,
                fontSize: epubFontSize,
                lineHeight: epubLineHeight,
                onTapContent: {
                    withAnimation(BookStrideMotion.snappy) {
                        isChromeVisible.toggle()
                    }
                },
                onUserInteraction: {
                    registerUserActivity()
                }
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Top & Bottom Chrome

    private var topReaderToolbar: some View {
        HStack(spacing: 12) {
            Button {
                finishAndClose()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                    Text("Done")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(activeFormat.displayName)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                    if let total = effectiveTotalPages, total > 0 {
                        Text("• Page \(currentPageNumber) of \(total)")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(theme.isDark ? .white.opacity(0.7) : BookStrideTheme.mutedSlate)
                    }
                }
            }

            Spacer(minLength: 8)

            timerStatusPill

            // Quote Capture (OCR / Selected Text -> Journal Quote Card)
            if activeFormat == .pdf && pageSnapshotProvider != nil {
                Button {
                    registerUserActivity()
                    captureCurrentPageQuote()
                } label: {
                    Group {
                        if isCapturingQuoteSnapshot {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "quote.opening")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(
                                    liveTextSelection != nil
                                    ? BookStrideTheme.forestGreen
                                    : (theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                                )
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .stroke(BookStrideTheme.forestGreen, lineWidth: liveTextSelection != nil ? 1.5 : 0)
                    )
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                .disabled(isCapturingQuoteSnapshot)
                .help("Capture Quote from Page \(currentPageNumber)")
                .accessibilityLabel("Capture Quote from Page")
            }

            // Highlight / Pencil Markup Toggle (Scanned PDFium pages)
            if activeFormat == .pdf && shouldUsePDFium {
                Button {
                    registerUserActivity()
                    withAnimation(BookStrideMotion.snappy) {
                        isMarkupMode = true
                        isChromeVisible = false
                    }
                } label: {
                    let hasMarkupOnPage = (pageAnnotationsByPage[currentPageNumber]?.hasVisibleMarkup == true)
                    Image(systemName: hasMarkupOnPage ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(
                            hasMarkupOnPage
                            ? BookStrideTheme.forestGreen
                            : (theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                        )
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial)
                        .clipShape(Circle())
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                .help("Highlight & Pencil Markup")
                .accessibilityLabel("Toggle Highlight and Pencil Markup")
            }

            // Quick Margin Note Popover
            Button {
                registerUserActivity()
                marginNoteDraft = pageAnnotationsByPage[currentPageNumber]?.trimmedNote ?? ""
                showingMarginNotePopover = true
            } label: {
                let hasNote = (pageAnnotationsByPage[currentPageNumber]?.trimmedNote != nil)
                Image(systemName: hasNote ? "note.text.badge.plus" : "note.text")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(
                        hasNote
                        ? BookStrideTheme.streakAmber
                        : (theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    )
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
            .popover(isPresented: $showingMarginNotePopover, arrowEdge: .top) {
                marginNotePopoverView
            }
            .help("Add Margin Note for Page \(currentPageNumber)")
            .accessibilityLabel("Page Margin Note")

            // Bookmark Toggle
            Button {
                registerUserActivity()
                withAnimation(BookStrideMotion.snappy) {
                    book.toggleBookmark(forPage: currentPageNumber)
                    book.updatedAt = Date()
                    try? modelContext.save()
                }
            } label: {
                let isMarked = book.isPageBookmarked(currentPageNumber)
                Image(systemName: isMarked ? "bookmark.fill" : "bookmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(isMarked ? BookStrideTheme.streakAmber : (theme.isDark ? .white : BookStrideTheme.deepCharcoal))
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
            .help(book.isPageBookmarked(currentPageNumber) ? "Remove Bookmark" : "Bookmark Page \(currentPageNumber)")
            .accessibilityLabel("Toggle Page Bookmark")

            // Contents & Bookmarks
            Button {
                registerUserActivity()
                showingOutlineSheet = true
            } label: {
                Image(systemName: "list.bullet.indent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
            .help("Contents & Bookmarks")
            .accessibilityLabel("Contents and Bookmarks")

            // Appearance & Layout
            Button {
                registerUserActivity()
                showingDisplayPopover.toggle()
            } label: {
                Image(systemName: "textformat.size")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
            .popover(isPresented: $showingDisplayPopover, arrowEdge: .top) {
                displaySettingsPopover
            }
            .help("Reader Appearance & Scroll Mode")
            .accessibilityLabel("Reader Settings")

            #if os(macOS)
            if activeFormat == .pdf && shouldUsePDFium {
                macZoomToolbarCluster
            }

            Button {
                registerUserActivity()
                withAnimation(BookStrideMotion.snappy) {
                    isChromeVisible = false
                }
            } label: {
                Image(systemName: "eye.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
            .help("Hide Toolbars (H)")

            Button {
                registerUserActivity()
                toggleMacFullScreen()
            } label: {
                Image(systemName: isMacFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(isMacFullScreen ? BookStrideTheme.forestGreen : (theme.isDark ? .white : BookStrideTheme.deepCharcoal))
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
            .help(isMacFullScreen ? "Exit Full Screen (F)" : "Enter Full Screen (F)")
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.35)
        }
    }

    private var timerStatusPill: some View {
        ReaderTimerStatusPill(
            bookId: book.id,
            isUntimedReadingMode: isUntimedReadingMode,
            isDarkTheme: theme.isDark,
            onToggle: {
                registerUserActivity()
                if timerService.isPaused {
                    isAutoPausedForInactivity = false
                    timerService.resumeSession()
                } else {
                    timerService.pauseSession()
                }
            }
        )
    }

    private var bottomScrubberBar: some View {
        VStack(spacing: 8) {
            if activeFormat == .epub && !epubChapters.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        openEPUBChapter(at: max(0, currentChapterIndex - 1))
                    } label: {
                        Label("Prev", systemImage: "chevron.left")
                            .font(.caption.weight(.semibold))
                    }
                    .disabled(currentChapterIndex <= 0)
                    .buttonStyle(.plain)

                    VStack(spacing: 2) {
                        Text(epubChapters[currentChapterIndex].title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text("Chapter \(currentChapterIndex + 1) of \(epubChapters.count) • Est. Page \(currentPageNumber)")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(theme.isDark ? .white.opacity(0.7) : BookStrideTheme.mutedSlate)
                    }
                    .frame(maxWidth: .infinity)

                    Button {
                        openEPUBChapter(at: min(epubChapters.count - 1, currentChapterIndex + 1))
                    } label: {
                        HStack(spacing: 4) {
                            Text("Next")
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .disabled(currentChapterIndex >= epubChapters.count - 1)
                    .buttonStyle(.plain)
                }
            } else if let total = effectiveTotalPages, total > 1 {
                HStack(spacing: 12) {
                    Button {
                        jumpToPage(max(1, currentPageNumber - 1))
                    } label: {
                        Image(systemName: "chevron.left.circle.fill")
                            .font(.title3)
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                    .disabled(currentPageNumber <= 1)
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))

                    Slider(
                        value: $scrubberPageValue,
                        in: 1...Double(total),
                        step: 1,
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            registerUserActivity()
                            if !editing {
                                jumpToPage(Int(scrubberPageValue.rounded()))
                            }
                        }
                    )
                    .tint(BookStrideTheme.forestGreen)

                    Button {
                        jumpToPage(min(total, currentPageNumber + 1))
                    } label: {
                        Image(systemName: "chevron.right.circle.fill")
                            .font(.title3)
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                    .disabled(currentPageNumber >= total)
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                }

                HStack {
                    let displayPage = isScrubbing ? Int(scrubberPageValue.rounded()) : currentPageNumber
                    Button {
                        registerUserActivity()
                        goToPageInput = "\(displayPage)"
                        showingGoToPagePopover = true
                    } label: {
                        HStack(spacing: 4) {
                            Text("Page \(displayPage) of \(total)")
                                .font(.caption.monospacedDigit().weight(.medium))
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 10, weight: .semibold))
                                .opacity(0.65)
                        }
                        .foregroundColor(theme.isDark ? .white.opacity(0.88) : BookStrideTheme.deepCharcoal)
                    }
                    .buttonStyle(.plain)
                    .help("Jump to a specific page")
                    .popover(isPresented: $showingGoToPagePopover, arrowEdge: .bottom) {
                        goToPagePopover(totalPages: total)
                    }

                    Spacer()
                    Text("\(Int((Double(displayPage) / Double(total) * 100).rounded()))% complete")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(BookStrideTheme.forestGreen)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider().opacity(0.35)
        }
    }

    private var collapsedHUDPill: some View {
        VStack {
            HStack {
                Spacer()
                HStack(spacing: 10) {
                    #if os(macOS)
                    Button {
                        finishAndClose()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                            .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    }
                    .buttonStyle(.plain)
                    .help("Exit Reader")
                    .accessibilityLabel("Exit Reader")

                    Divider().frame(height: 12)
                    #endif

                    ReaderCollapsedHUDTimerText(
                        bookId: book.id,
                        isUntimedReadingMode: isUntimedReadingMode
                    )

                    Text("p. \(currentPageNumber)")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(BookStrideTheme.mutedSlate)

                    #if os(macOS)
                    Button {
                        registerUserActivity()
                        toggleMacFullScreen()
                    } label: {
                        Image(systemName: isMacFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(isMacFullScreen ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                    }
                    .buttonStyle(.plain)
                    .help(isMacFullScreen ? "Exit Full Screen (F)" : "Enter Full Screen (F)")
                    .accessibilityLabel(isMacFullScreen ? "Exit Full Screen" : "Enter Full Screen")
                    #endif

                    Button {
                        withAnimation(BookStrideMotion.snappy) {
                            isChromeVisible = true
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption.weight(.bold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                    .buttonStyle(.plain)
                    .help("Show Reader Controls (H)")
                    .accessibilityLabel("Show Reader Controls")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .shadow(color: Color.black.opacity(0.14), radius: 6, y: 2)
                .padding(.top, 12)
                .padding(.trailing, 16)
            }
            Spacer()
        }
    }

    private var inactivityBanner: some View {
        Button {
            registerUserActivity()
            isAutoPausedForInactivity = false
            timerService.resumeSession()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "pause.circle.fill")
                    .foregroundColor(BookStrideTheme.streakAmber)
                Text("Timer paused after 5m idle • Tap to Resume")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial)
            .clipShape(Capsule())
            .shadow(color: Color.black.opacity(0.16), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Appearance Popover

    private var displaySettingsPopover: some View {
        let primaryTextColor = theme.isDark ? Color.white : BookStrideTheme.deepCharcoal
        let secondaryTextColor = theme.isDark ? Color.white.opacity(0.68) : BookStrideTheme.mutedSlate

        return VStack(alignment: .leading, spacing: 16) {
            Text("Reader Appearance")
                .font(.headline)
                .foregroundColor(primaryTextColor)

            VStack(alignment: .leading, spacing: 8) {
                Text("Paper Theme")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(secondaryTextColor)

                HStack(spacing: 10) {
                    ForEach(ReaderPaperTheme.allCases) { option in
                        Button {
                            paperThemeRaw = option.rawValue
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(swatchColor(for: option))
                                    .frame(height: 36)
                                    .frame(maxWidth: .infinity)
                                    .overlay(
                                        Image(systemName: option.iconName)
                                            .font(.caption)
                                            .foregroundColor(option.isDark ? .white : BookStrideTheme.deepCharcoal)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(
                                                theme == option ? BookStrideTheme.forestGreen : BookStrideTheme.borderLight,
                                                lineWidth: theme == option ? 2.5 : 1
                                            )
                                    )
                                Text(option.displayName)
                                    .font(.caption2.weight(theme == option ? .semibold : .regular))
                                    .foregroundColor(primaryTextColor)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if activeFormat == .pdf {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PDF Page Navigation")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(secondaryTextColor)

                    Picker("Layout", selection: $pdfLayoutRaw) {
                        ForEach(PDFPageLayoutMode.allCases) { mode in
                            Label(mode.displayName, systemImage: mode.iconName)
                                .tag(mode.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: .infinity)

                    if pdfLayoutMode == .singleSwipe {
                        Toggle(isOn: $landscapeSpreadEnabled) {
                            Label("Two-Page Spread (Landscape)", systemImage: "book.pages")
                                .font(.caption.weight(.medium))
                                .foregroundColor(primaryTextColor)
                        }
                        .tint(BookStrideTheme.forestGreen)
                        .padding(.top, 2)
                    }

                    if shouldUsePDFium {
                        HStack(spacing: 10) {
                            Text("Page Zoom")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(secondaryTextColor)
                            Spacer()
                            HStack(spacing: 6) {
                                Button {
                                    adjustPDFZoom(by: -0.2)
                                } label: {
                                    Image(systemName: "minus.magnifyingglass")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 28, height: 24)
                                }
                                .buttonStyle(.bordered)
                                .disabled(pdfZoomScale <= 1.01)

                                Button {
                                    withAnimation(BookStrideMotion.snappy) {
                                        pdfZoomScale = 1.0
                                    }
                                    registerUserActivity()
                                } label: {
                                    Text("\(Int((pdfZoomScale * 100).rounded()))%")
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .frame(minWidth: 44)
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(primaryTextColor)
                                .help("Reset Zoom (100%)")

                                Button {
                                    adjustPDFZoom(by: 0.2)
                                } label: {
                                    Image(systemName: "plus.magnifyingglass")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 28, height: 24)
                                }
                                .buttonStyle(.bordered)
                                .disabled(pdfZoomScale >= 2.55)
                            }
                        }
                        .padding(.top, 4)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Scan Clarity & Framing")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(secondaryTextColor)
                                .padding(.top, 4)

                            Toggle(isOn: $enhanceScanContrast) {
                                Label("Crisp Scan Ink", systemImage: "wand.and.stars")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(primaryTextColor)
                            }
                            .tint(BookStrideTheme.forestGreen)

                            Toggle(isOn: $trimScanMargins) {
                                Label("Trim White Margins", systemImage: "crop")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(primaryTextColor)
                            }
                            .tint(BookStrideTheme.forestGreen)
                        }
                    }

                    Text("PDF Rendering Engine")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(secondaryTextColor)
                        .padding(.top, 4)

                    Picker("Engine", selection: $pdfRendererRaw) {
                        ForEach(PDFRendererPreference.allCases) { option in
                            Text(option.shortDisplayName).tag(option.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: .infinity)

                    if detectedJPEG2000 && pdfRendererPreference == .automatic {
                        Label("Using PDFium automatically for scanned JP2 pages", systemImage: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Font Size")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(secondaryTextColor)
                        Spacer()
                        Text("\(Int(epubFontSize)) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(primaryTextColor)
                        Stepper("", value: $epubFontSize, in: 14...32, step: 1)
                            .labelsHidden()
                    }

                    HStack {
                        Text("Line Spacing")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(secondaryTextColor)
                        Spacer()
                        Text(String(format: "%.2fx", epubLineHeight))
                            .font(.caption.monospacedDigit())
                            .foregroundColor(primaryTextColor)
                        Stepper("", value: $epubLineHeight, in: 1.25...2.2, step: 0.1)
                            .labelsHidden()
                    }
                }
            }

            Divider()

            Toggle(isOn: $autoHideToolbars) {
                Label("Auto-Hide Toolbars", systemImage: "eye.slash")
                    .font(.subheadline)
                    .foregroundColor(primaryTextColor)
            }
            .tint(BookStrideTheme.forestGreen)

            Toggle(isOn: $keepScreenAwake) {
                Label("Keep Screen Awake", systemImage: "sun.max")
                    .font(.subheadline)
                    .foregroundColor(primaryTextColor)
            }
            .tint(BookStrideTheme.forestGreen)
        }
        .padding(18)
        .frame(minWidth: 280, idealWidth: 340, maxWidth: 348, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func goToPagePopover(totalPages: Int) -> some View {
        let primaryTextColor = theme.isDark ? Color.white : BookStrideTheme.deepCharcoal
        let parsedPage = Int(goToPageInput.trimmingCharacters(in: .whitespacesAndNewlines))

        return VStack(alignment: .leading, spacing: 10) {
            Text("Jump to Page")
                .font(.headline)
                .foregroundColor(primaryTextColor)

            HStack(spacing: 8) {
                TextField("1–\(totalPages)", text: $goToPageInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .onSubmit {
                        if let page = parsedPage {
                            showingGoToPagePopover = false
                            jumpToPage(page)
                        }
                    }

                Button("Go") {
                    if let page = parsedPage {
                        showingGoToPagePopover = false
                        jumpToPage(page)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(BookStrideTheme.forestGreen)
                .disabled(parsedPage == nil)
            }

            Text("Enter a page between 1 and \(totalPages).")
                .font(.caption2)
                .foregroundColor(theme.isDark ? Color.white.opacity(0.65) : BookStrideTheme.mutedSlate)
        }
        .padding(14)
        .frame(width: 220, alignment: .leading)
    }

    private func adjustPDFZoom(by delta: CGFloat) {
        registerUserActivity()
        withAnimation(BookStrideMotion.snappy) {
            pdfZoomScale = min(2.6, max(1.0, ((pdfZoomScale + delta) * 10).rounded() / 10))
        }
    }

    #if os(macOS)
    private var macZoomToolbarCluster: some View {
        HStack(spacing: 2) {
            Button {
                adjustPDFZoom(by: -0.2)
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(pdfZoomScale <= 1.01)
            .help("Zoom Out (-)")

            Button {
                registerUserActivity()
                withAnimation(BookStrideMotion.snappy) {
                    pdfZoomScale = 1.0
                }
            } label: {
                Text("\(Int((pdfZoomScale * 100).rounded()))%")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    .frame(minWidth: 38)
                    .frame(height: 28)
            }
            .buttonStyle(.plain)
            .help("Reset Zoom (0)")

            Button {
                adjustPDFZoom(by: 0.2)
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(pdfZoomScale >= 2.55)
            .help("Zoom In (+)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
    }

    private func macTargetWindow() -> NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible)
    }

    private func syncMacFullScreenState() {
        isMacFullScreen = macTargetWindow()?.styleMask.contains(.fullScreen) == true
    }

    private func toggleMacFullScreen() {
        guard let win = macTargetWindow() else { return }
        win.toggleFullScreen(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            syncMacFullScreenState()
        }
    }

    private func stepPDFPageFromKeyboard(delta: Int) {
        let maxPage = max(1, effectiveTotalPages ?? currentPageNumber)
        if pdfLayoutMode == .singleSwipe && landscapeSpreadEnabled {
            let spreads = ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: maxPage)
            let rep = ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPageNumber, pageCount: maxPage)
            let idx = spreads.firstIndex(where: { $0.first == rep }) ?? 0
            let nextIdx = min(max(0, idx + delta), max(0, spreads.count - 1))
            let target = spreads[nextIdx][0]
            if target != currentPageNumber {
                jumpToPage(target)
            }
        } else {
            let target = min(max(1, currentPageNumber + delta), maxPage)
            if target != currentPageNumber {
                jumpToPage(target)
            }
        }
    }

    private func handleMacKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard !hasActiveOverlayOrPopover && !isLoadingFile else {
            return .ignored
        }

        if press.key == .leftArrow || press.key == .pageUp {
            if activeFormat == .pdf {
                stepPDFPageFromKeyboard(delta: -1)
                return .handled
            } else if activeFormat == .epub, currentChapterIndex > 0 {
                openEPUBChapter(at: currentChapterIndex - 1)
                return .handled
            }
        } else if press.key == .rightArrow || press.key == .pageDown || press.key == .space {
            if activeFormat == .pdf {
                stepPDFPageFromKeyboard(delta: 1)
                return .handled
            } else if activeFormat == .epub, currentChapterIndex < epubChapters.count - 1 {
                openEPUBChapter(at: currentChapterIndex + 1)
                return .handled
            }
        } else if press.key == .escape {
            if !isChromeVisible {
                withAnimation(BookStrideMotion.snappy) {
                    isChromeVisible = true
                }
                return .handled
            } else if shouldUsePDFium && pdfZoomScale > 1.02 {
                withAnimation(BookStrideMotion.snappy) {
                    pdfZoomScale = 1.0
                }
                return .handled
            } else if isMacFullScreen {
                toggleMacFullScreen()
                return .handled
            } else {
                finishAndClose()
                return .handled
            }
        } else if press.characters.lowercased() == "f" {
            toggleMacFullScreen()
            return .handled
        } else if press.characters.lowercased() == "h" {
            registerUserActivity()
            withAnimation(BookStrideMotion.snappy) {
                isChromeVisible.toggle()
            }
            return .handled
        } else if activeFormat == .pdf && shouldUsePDFium {
            if press.characters == "=" || press.characters == "+" {
                adjustPDFZoom(by: 0.2)
                return .handled
            } else if press.characters == "-" {
                adjustPDFZoom(by: -0.2)
                return .handled
            } else if press.characters == "0" {
                withAnimation(BookStrideMotion.snappy) {
                    pdfZoomScale = 1.0
                }
                return .handled
            }
        }

        return .ignored
    }
    #endif

    private func swatchColor(for option: ReaderPaperTheme) -> Color {
        switch option {
        case .ivory: return Color(red: 0.984, green: 0.976, blue: 0.961)
        case .sepia: return Color(red: 0.955, green: 0.915, blue: 0.835)
        case .twilight: return Color(red: 0.13, green: 0.14, blue: 0.18)
        }
    }

    // MARK: - Loading & Missing File Recovery

    private var loadingStateView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Opening \"\(book.title)\"...")
                .font(.headline)
                .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
            if let fileName = book.importedFileName {
                Text(fileName)
                    .font(.caption)
                    .foregroundColor(theme.isDark ? .white.opacity(0.65) : BookStrideTheme.mutedSlate)
            }
        }
        .padding(32)
    }

    private func missingFileRecoveryView(errorMessage: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.questionmark.fill")
                .font(.system(size: 44))
                .foregroundColor(BookStrideTheme.forestGreen)

            Text("Locate Book File on This Device")
                .font(.system(.title3, design: .serif, weight: .bold))
                .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)

            Text(errorMessage)
                .font(.subheadline)
                .foregroundColor(theme.isDark ? .white.opacity(0.75) : BookStrideTheme.mutedSlate)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 12) {
                Button {
                    showingRelinkImporter = true
                } label: {
                    Label("Locate PDF / EPUB", systemImage: "doc.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(BookStrideTheme.forestGreen)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(TactileCardButtonStyle())

                if !fileBookmarkService.isBooksFolderLinked {
                    Button {
                        showingFolderLinkImporter = true
                    } label: {
                        Label("Link Books Folder", systemImage: "folder.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(BookStrideTheme.forestGreen.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(TactileCardButtonStyle())
                }
            }
        }
        .padding(32)
    }

    // MARK: - Reader Setup, Tracking & Saving

    private func prepareReaderSession() async {
        currentPageNumber = max(1, book.currentPage ?? 1)
        scrubberPageValue = Double(currentPageNumber)
        lastInteractionDate = Date()
        loadAnnotationsForCurrentBook()

        startOrAttachReadingTimer()
        await openBookDocument()
    }

    private func openBookDocument() async {
        isLoadingFile = true
        loadErrorMessage = nil

        do {
            let handle = try await fileBookmarkService.openBookFileAsync(
                bookId: book.id,
                importedFileName: book.importedFileName,
                fallbackFormat: book.sourceFormat
            )
            self.openedHandle = handle

            if handle.format == .pdf {
                let fileURL = handle.fileURL
                let hasJP2 = await Task.detached(priority: .userInitiated) {
                    ReaderTrackingHelper.pdfContainsJPEG2000Streams(at: fileURL)
                }.value
                self.detectedJPEG2000 = hasJP2
            } else if handle.format == .epub {
                let fileURL = handle.fileURL
                let archiveData = try await Task.detached(priority: .userInitiated) {
                    try BookFileBookmarkService.coordinatedReadFileData(from: fileURL)
                }.value
                let chapters = BookImportService.parseEPUBChapters(from: archiveData)
                guard !chapters.isEmpty else {
                    self.loadErrorMessage = "No readable XHTML chapters were found inside this EPUB archive (it may be DRM-protected)."
                    self.isLoadingFile = false
                    return
                }
                self.epubArchiveData = archiveData
                self.epubChapters = chapters
                let startChapterIdx = ReaderTrackingHelper.epubChapterIndex(
                    forOneBasedPage: book.currentPage,
                    chapterCount: chapters.count,
                    totalBookPages: book.totalPages
                )
                loadEPUBChapterContent(at: startChapterIdx, syncBookPage: false)
            }

            isLoadingFile = false
            scheduleChromeAutoHide()
        } catch {
            loadErrorMessage = error.localizedDescription
            isLoadingFile = false
        }
    }

    private func handlePDFDocumentLoaded(pageCount: Int, outlineNodes: [PDFOutlineNode]) {
        totalPDFPages = pageCount
        pdfOutline = outlineNodes
        if let resolved = ReaderTrackingHelper.resolvedTotalPages(
            existingTotal: book.totalPages,
            discoveredPDFPageCount: pageCount
        ), book.totalPages != resolved {
            book.totalPages = resolved
            book.updatedAt = Date()
            try? modelContext.save()
        }
        let clamped = min(max(1, currentPageNumber), max(1, pageCount))
        currentPageNumber = clamped
        scrubberPageValue = Double(clamped)
    }

    private func startOrAttachReadingTimer() {
        if let active = timerService.activeState {
            if active.bookId == book.id {
                if active.isPaused {
                    timerService.resumeSession()
                }
            } else {
                otherTimerBookTitle = active.bookTitle
                showingOtherBookTimerAlert = true
            }
        } else {
            startFreshTimerForCurrentBook()
        }
    }

    private func startFreshTimerForCurrentBook() {
        let started = timerService.startSession(
            bookId: book.id,
            bookTitle: book.title,
            bookAuthor: book.author,
            coverColorHex: book.coverColorHex,
            startPage: currentPageNumber
        )
        if started && book.status == .wantToRead {
            book.status = .currentlyReading
            if book.startDate == nil {
                book.startDate = Date()
            }
            book.updatedAt = Date()
            try? modelContext.save()
        }
    }

    private func switchActiveTimerToCurrentBook() {
        if let snapshot = timerService.finishSession(notes: nil) {
            persistCompletedSessionSnapshot(snapshot)
        }
        isUntimedReadingMode = false
        startFreshTimerForCurrentBook()
    }

    private func registerUserActivity() {
        lastInteractionDate = Date()
        if isAutoPausedForInactivity {
            isAutoPausedForInactivity = false
            if isTrackingThisBook && timerService.isPaused {
                timerService.resumeSession()
            }
        }
    }

    private func checkInactivity(now: Date) {
        guard isTrackingThisBook,
              timerService.isRunning,
              !timerService.isPaused else {
            return
        }
        if ReaderTrackingHelper.shouldPauseForInactivity(lastInteraction: lastInteractionDate, now: now) {
            timerService.pauseSession(now: now)
            isAutoPausedForInactivity = true
        }
    }

    private func handleLivePageChange(_ newPage: Int) {
        if !isScrubbing {
            scrubberPageValue = Double(newPage)
        }
        if book.currentPage != newPage {
            book.currentPage = newPage
            book.updatedAt = Date()
            try? modelContext.save()
        }
    }

    private func jumpToPage(_ targetPage: Int) {
        registerUserActivity()
        if activeFormat == .epub && !epubChapters.isEmpty {
            let idx = ReaderTrackingHelper.epubChapterIndex(
                forOneBasedPage: targetPage,
                chapterCount: epubChapters.count,
                totalBookPages: book.totalPages
            )
            openEPUBChapter(at: idx)
            return
        }

        let maxAllowed = max(1, effectiveTotalPages ?? targetPage)
        let clamped = max(1, min(maxAllowed, targetPage))
        currentPageNumber = clamped
        scrubberPageValue = Double(clamped)
        navigationRequest = ReaderPageJumpRequest(page: clamped)
    }

    private func openEPUBChapter(at index: Int) {
        registerUserActivity()
        loadEPUBChapterContent(at: index, syncBookPage: true)
    }

    private func loadEPUBChapterContent(at index: Int, syncBookPage: Bool) {
        guard let archiveData = epubArchiveData,
              !epubChapters.isEmpty else {
            return
        }
        let clampedIndex = max(0, min(epubChapters.count - 1, index))
        currentChapterIndex = clampedIndex
        let chapter = epubChapters[clampedIndex]
        if let html = BookImportService.extractEPUBChapterHTML(
            entryPath: chapter.entryPath,
            from: archiveData
        ) {
            currentChapterHTML = html
        } else {
            currentChapterHTML = "<p>Unable to extract chapter content.</p>"
        }

        if syncBookPage {
            let estimated = ReaderTrackingHelper.epubPageEstimate(
                chapterIndex: clampedIndex,
                chapterCount: epubChapters.count,
                totalBookPages: book.totalPages
            )
            currentPageNumber = estimated
            scrubberPageValue = Double(estimated)
        }
    }

    private func relinkSelectedBookFile(url: URL) {
        do {
            try fileBookmarkService.saveFileURL(url, for: book.id)
            book.importedFileName = url.lastPathComponent
            if url.pathExtension.lowercased() == "pdf" {
                book.sourceFormat = .pdf
                book.coverIcon = BookSourceFormat.pdf.iconName
            } else if url.pathExtension.lowercased() == "epub" {
                book.sourceFormat = .epub
                book.coverIcon = BookSourceFormat.epub.iconName
            }
            book.updatedAt = Date()
            try? modelContext.save()
            Task {
                await openBookDocument()
            }
        } catch {
            loadErrorMessage = "Could not link \"\(url.lastPathComponent)\": \(error.localizedDescription)"
        }
    }

    private func linkSharedBooksFolderAndRetry(_ folderURL: URL) {
        do {
            try fileBookmarkService.linkBooksFolder(url: folderURL)
            Task {
                await openBookDocument()
            }
        } catch {
            loadErrorMessage = "Could not link folder \"\(folderURL.lastPathComponent)\": \(error.localizedDescription)"
        }
    }

    private func finishAndClose() {
        persistAndFinalizeSessionIfNeeded()
        ReaderPresentationCoordinator.shared.close()
        dismiss()
    }

    private func persistAndFinalizeSessionIfNeeded() {
        guard !sessionClosedAlready else { return }
        sessionClosedAlready = true

        book.currentPage = currentPageNumber
        book.updatedAt = Date()

        if isTrackingThisBook, timerService.activeState?.bookId == book.id {
            timerService.recalculateElapsed()
            let elapsed = timerService.currentElapsedSeconds
            if elapsed >= 10,
               let snapshot = timerService.finishSession(endPage: currentPageNumber, notes: nil) {
                persistCompletedSessionSnapshot(snapshot, knownBook: book)
            } else {
                timerService.cancelSession()
                saveBookProgressAndSync()
            }
        } else {
            saveBookProgressAndSync()
        }
    }

    private func saveBookProgressAndSync() {
        if let total = effectiveTotalPages, total > 0, currentPageNumber >= total {
            book.status = .finished
            if book.finishDate == nil {
                book.finishDate = Date()
            }
        }
        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
        IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
        SwiftDataBackupCoordinator.performAutoBackup(in: modelContext)
    }

    private func persistCompletedSessionSnapshot(
        _ snapshot: CompletedSessionSnapshot,
        knownBook: Book? = nil
    ) {
        let resolvedBook: Book?
        if let knownBook {
            resolvedBook = knownBook
        } else if let targetId = snapshot.bookId {
            let descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.id == targetId })
            resolvedBook = try? modelContext.fetch(descriptor).first
        } else {
            resolvedBook = nil
        }

        let session = ReadingSession(
            id: snapshot.id,
            book: resolvedBook,
            startedAt: snapshot.startedAt,
            endedAt: snapshot.endedAt,
            status: .completed,
            accumulatedActiveSeconds: snapshot.accumulatedActiveSeconds,
            lastResumedAt: nil,
            lastPausedAt: nil,
            pausedDurationSeconds: snapshot.pausedDurationSeconds,
            startPage: snapshot.startPage,
            endPage: snapshot.endPage,
            notes: snapshot.notes
        )
        modelContext.insert(session)

        if let sessionBook = resolvedBook, let end = snapshot.endPage, end > 0 {
            sessionBook.currentPage = end
            if let total = sessionBook.totalPages, total > 0, end >= total {
                sessionBook.status = .finished
                if sessionBook.finishDate == nil {
                    sessionBook.finishDate = Date()
                }
            } else if sessionBook.status == .wantToRead {
                sessionBook.status = .currentlyReading
                if sessionBook.startDate == nil {
                    sessionBook.startDate = Date()
                }
            }
            sessionBook.updatedAt = Date()
        }

        try? modelContext.save()
        IncomingShareProcessor.refreshBookCache(in: modelContext)
        IncomingShareProcessor.syncTodayProgressSnapshot(in: modelContext)
        SwiftDataBackupCoordinator.performAutoBackup(in: modelContext)
    }

    private func updateIdleTimer(disabled: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }

    // MARK: - Auto-Hide Toolbars, Quote Capture & Margin Annotations

    private var hasActiveOverlayOrPopover: Bool {
        showingOutlineSheet ||
        showingDisplayPopover ||
        showingGoToPagePopover ||
        showingMarginNotePopover ||
        showingOtherBookTimerAlert ||
        quoteCapturePayload != nil ||
        isMarkupMode ||
        showingRelinkImporter ||
        showingFolderLinkImporter
    }

    private func scheduleChromeAutoHide() {
        chromeAutoHideTask?.cancel()
        guard ReaderAutoHidePolicy.shouldAutoHide(
            autoHideEnabled: autoHideToolbars,
            isChromeVisible: isChromeVisible,
            hasActiveOverlay: hasActiveOverlayOrPopover,
            isScrubbing: isScrubbing
        ) else {
            return
        }

        let delay = ReaderAutoHidePolicy.initialHideDelaySeconds
        chromeAutoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            guard ReaderAutoHidePolicy.shouldAutoHide(
                autoHideEnabled: autoHideToolbars,
                isChromeVisible: isChromeVisible,
                hasActiveOverlay: hasActiveOverlayOrPopover,
                isScrubbing: isScrubbing
            ) else {
                return
            }
            withAnimation(BookStrideMotion.snappy) {
                isChromeVisible = false
            }
        }
    }

    private func autoHideChromeOnScrollOrTurn() {
        guard ReaderAutoHidePolicy.shouldAutoHide(
            autoHideEnabled: autoHideToolbars,
            isChromeVisible: isChromeVisible,
            hasActiveOverlay: hasActiveOverlayOrPopover,
            isScrubbing: isScrubbing
        ) else {
            return
        }
        chromeAutoHideTask?.cancel()
        withAnimation(BookStrideMotion.snappy) {
            isChromeVisible = false
        }
    }

    private func captureCurrentPageQuote() {
        if let active = liveTextSelection {
            quoteCapturePayload = ReaderQuoteCapturePayload(
                pageNumber: active.page,
                image: nil,
                initialText: active.text
            )
            return
        }
        guard let provider = pageSnapshotProvider else { return }
        isCapturingQuoteSnapshot = true
        Task {
            let snapshot = await provider()
            await MainActor.run {
                isCapturingQuoteSnapshot = false
                if let snapshot {
                    quoteCapturePayload = ReaderQuoteCapturePayload(
                        pageNumber: snapshot.pageNumber,
                        image: snapshot.platformImage,
                        initialText: snapshot.embeddedOrSelectedText
                    )
                }
            }
        }
    }

    private func liveTextSaveQuoteBanner(page: Int, text: String) -> some View {
        Button {
            registerUserActivity()
            quoteCapturePayload = ReaderQuoteCapturePayload(
                pageNumber: page,
                image: nil,
                initialText: text
            )
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "quote.opening")
                    .font(.caption.weight(.bold))
                Text("Save Quote (p. \(page))")
                    .font(.caption.weight(.semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(BookStrideTheme.forestGreen)
            .clipShape(Capsule())
            .shadow(color: Color.black.opacity(0.20), radius: 8, y: 3)
        }
        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))
    }

    private var marginNotePopoverView: some View {
        let primaryTextColor = theme.isDark ? Color.white : BookStrideTheme.deepCharcoal
        let secondaryTextColor = theme.isDark ? Color.white.opacity(0.68) : BookStrideTheme.mutedSlate
        let trimmed = marginNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Page \(currentPageNumber) Margin Note", systemImage: "note.text")
                    .font(.headline)
                    .foregroundColor(primaryTextColor)
                Spacer()
            }

            TextField("Jot a quick thought or reminder...", text: $marginNoteDraft, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)

            HStack {
                if pageAnnotationsByPage[currentPageNumber]?.trimmedNote != nil {
                    Button("Clear", role: .destructive) {
                        showingMarginNotePopover = false
                        saveMarginNote(nil, forPage: currentPageNumber, autoBookmarkIfNonEmpty: false)
                    }
                    .font(.caption.weight(.semibold))
                }
                Spacer()
                Button(trimmed.isEmpty ? "Done" : "Save & Bookmark") {
                    showingMarginNotePopover = false
                    saveMarginNote(trimmed.isEmpty ? nil : trimmed, forPage: currentPageNumber, autoBookmarkIfNonEmpty: true)
                }
                .buttonStyle(.borderedProminent)
                .tint(BookStrideTheme.forestGreen)
            }

            Text("Stored inside BookStride — your original PDF stays untouched.")
                .font(.caption2)
                .foregroundColor(secondaryTextColor)
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private var markupFloatingToolbar: some View {
        let primaryText = theme.isDark ? Color.white : BookStrideTheme.deepCharcoal
        let availableTools: [ReaderMarkupTool] = {
            #if canImport(UIKit)
            return [.highlighter, .pen, .highlightBand, .eraser]
            #else
            return [.highlightBand, .eraser]
            #endif
        }()
        let hasMarkupOnPage = (pageAnnotationsByPage[currentPageNumber]?.hasVisibleMarkup == true)

        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(availableTools) { tool in
                    Button {
                        registerUserActivity()
                        activeMarkupTool = tool
                    } label: {
                        Image(systemName: tool.iconName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(activeMarkupTool == tool ? .white : primaryText)
                            .frame(width: 34, height: 32)
                            .background(activeMarkupTool == tool ? BookStrideTheme.forestGreen : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(tool.displayName)
                }

                Divider().frame(height: 20)

                HStack(spacing: 6) {
                    ForEach(ReaderMarkupColor.allCases) { color in
                        let c = color.rgbComponents
                        Button {
                            registerUserActivity()
                            activeMarkupColor = color
                            if activeMarkupTool == .eraser {
                                activeMarkupTool = .highlighter
                            }
                        } label: {
                            Circle()
                                .fill(Color(red: c.r, green: c.g, blue: c.b))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(primaryText, lineWidth: activeMarkupColor == color ? 2 : 0)
                                        .padding(-2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(color.displayName)
                    }
                }

                #if canImport(UIKit)
                Divider().frame(height: 20)

                Button {
                    registerUserActivity()
                    pencilOnlyDrawing.toggle()
                } label: {
                    Image(systemName: pencilOnlyDrawing ? "applepencil.tip" : "hand.draw")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(pencilOnlyDrawing ? BookStrideTheme.forestGreen : primaryText)
                        .frame(width: 30, height: 30)
                        .background(pencilOnlyDrawing ? BookStrideTheme.forestGreen.opacity(0.14) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(pencilOnlyDrawing ? "Apple Pencil Only" : "Finger & Apple Pencil")
                #endif

                Divider().frame(height: 20)

                if hasMarkupOnPage {
                    Button {
                        registerUserActivity()
                        saveHighlights([], forPage: currentPageNumber)
                        saveDrawing(nil, forPage: currentPageNumber)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.red.opacity(0.85))
                            .frame(width: 28, height: 30)
                    }
                    .buttonStyle(.plain)
                    .help("Clear Markup on Page \(currentPageNumber)")
                }

                Button("Done") {
                    registerUserActivity()
                    withAnimation(BookStrideMotion.snappy) {
                        isMarkupMode = false
                        isChromeVisible = true
                    }
                }
                .font(.caption.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(BookStrideTheme.forestGreen)
                .clipShape(Capsule())
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial)
        .clipShape(Capsule())
        .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
    }

    // MARK: - Annotation Persistence Helpers

    private var pageHighlightsMap: [Int: [PDFPageHighlightRect]] {
        var result: [Int: [PDFPageHighlightRect]] = [:]
        for (page, ann) in pageAnnotationsByPage {
            let rects = ann.highlights
            if !rects.isEmpty {
                result[page] = rects
            }
        }
        return result
    }

    private var pageDrawingsMap: [Int: Data] {
        var result: [Int: Data] = [:]
        for (page, ann) in pageAnnotationsByPage {
            if let data = ann.drawingData, !data.isEmpty {
                result[page] = data
            }
        }
        return result
    }

    private var pageNotesMap: [Int: String] {
        var result: [Int: String] = [:]
        for (page, ann) in pageAnnotationsByPage {
            if let note = ann.trimmedNote {
                result[page] = note
            }
        }
        return result
    }

    private func loadAnnotationsForCurrentBook() {
        let targetId = book.id
        let descriptor = FetchDescriptor<BookPageAnnotation>(
            predicate: #Predicate { $0.bookId == targetId }
        )
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        var map: [Int: BookPageAnnotation] = [:]
        for ann in fetched {
            map[ann.pageNumber] = ann
        }
        pageAnnotationsByPage = map
    }

    private func fetchOrCreateAnnotation(forPage page: Int) -> BookPageAnnotation {
        if let existing = pageAnnotationsByPage[page] {
            return existing
        }
        let created = BookPageAnnotation(bookId: book.id, pageNumber: page)
        modelContext.insert(created)
        pageAnnotationsByPage[page] = created
        return created
    }

    private func pruneAnnotationIfEmpty(_ annotation: BookPageAnnotation, forPage page: Int) {
        if annotation.isEffectivelyEmpty {
            modelContext.delete(annotation)
            pageAnnotationsByPage.removeValue(forKey: page)
        }
    }

    private func saveHighlights(_ highlights: [PDFPageHighlightRect], forPage page: Int) {
        let ann = fetchOrCreateAnnotation(forPage: page)
        ann.highlights = highlights
        ann.updatedAt = Date()
        pruneAnnotationIfEmpty(ann, forPage: page)
        try? modelContext.save()
    }

    private func saveDrawing(_ drawingData: Data?, forPage page: Int) {
        let ann = fetchOrCreateAnnotation(forPage: page)
        ann.drawingData = (drawingData?.isEmpty == false) ? drawingData : nil
        ann.updatedAt = Date()
        pruneAnnotationIfEmpty(ann, forPage: page)
        try? modelContext.save()
    }

    private func saveMarginNote(_ note: String?, forPage page: Int, autoBookmarkIfNonEmpty: Bool) {
        let normalized = BookPageAnnotationCoding.normalizedNote(note)
        let ann = fetchOrCreateAnnotation(forPage: page)
        ann.bookmarkNote = normalized
        ann.updatedAt = Date()
        pruneAnnotationIfEmpty(ann, forPage: page)

        if autoBookmarkIfNonEmpty, normalized != nil, !book.isPageBookmarked(page) {
            book.toggleBookmark(forPage: page)
        }
        book.updatedAt = Date()
        try? modelContext.save()
    }
}

private struct ReaderQuoteCapturePayload: Identifiable {
    let id = UUID()
    let pageNumber: Int
    let image: PlatformImage?
    let initialText: String?
}

// MARK: - Contents & Bookmarks Sheet

private struct ReaderNavigationDrawerView: View {
    @Environment(\.dismiss) private var dismiss

    let book: Book
    let format: BookSourceFormat
    let pdfOutline: [PDFOutlineNode]
    let epubChapters: [EPUBChapterItem]
    let currentChapterIndex: Int
    let currentPage: Int
    let isDarkTheme: Bool
    let pageNotes: [Int: String]
    let annotatedPages: Set<Int>
    let onSelectPage: (Int) -> Void
    let onSelectEPUBChapter: (Int) -> Void
    let onToggleBookmark: (Int) -> Void
    let onUpdatePageNote: (Int, String?) -> Void

    @State private var selectedSegment: Int = 0
    @State private var editingNotePage: Int? = nil
    @State private var noteEditorText: String = ""

    private var primaryTextColor: Color {
        isDarkTheme ? .white : BookStrideTheme.deepCharcoal
    }

    private var secondaryTextColor: Color {
        isDarkTheme ? .white.opacity(0.68) : BookStrideTheme.mutedSlate
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $selectedSegment) {
                    Text("Contents").tag(0)
                    let savedCount = Set(book.bookmarkedPages).union(annotatedPages).union(pageNotes.keys).count
                    Text("Bookmarks (\(savedCount))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding()

                if selectedSegment == 0 {
                    contentsList
                } else {
                    bookmarksList
                }
            }
            .navigationTitle(book.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 480, minHeight: 460)
        #endif
    }

    @ViewBuilder
    private var contentsList: some View {
        if format == .epub {
            if epubChapters.isEmpty {
                emptyDrawerState(
                    icon: "list.bullet",
                    title: "No Chapters Indexed",
                    subtitle: "Use the bottom controls to move through the book."
                )
            } else {
                List {
                    ForEach(Array(epubChapters.enumerated()), id: \.element.id) { index, chapter in
                        Button {
                            onSelectEPUBChapter(index)
                        } label: {
                            HStack {
                                Text(chapter.title)
                                    .foregroundColor(index == currentChapterIndex ? BookStrideTheme.forestGreen : primaryTextColor)
                                    .fontWeight(index == currentChapterIndex ? .semibold : .regular)
                                Spacer()
                                if index == currentChapterIndex {
                                    Image(systemName: "book.pages.fill")
                                        .foregroundColor(BookStrideTheme.forestGreen)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } else if pdfOutline.isEmpty {
            emptyDrawerState(
                icon: "doc.text.magnifyingglass",
                title: "No PDF Table of Contents",
                subtitle: "This PDF has no embedded outline. Use the page slider or add 1-tap bookmarks as you read."
            )
        } else {
            List {
                ForEach(pdfOutline) { node in
                    Button {
                        onSelectPage(node.pageNumber)
                    } label: {
                        HStack {
                            Text(node.title)
                                .foregroundColor(node.pageNumber == currentPage ? BookStrideTheme.forestGreen : primaryTextColor)
                                .fontWeight(node.depth == 0 ? .semibold : .regular)
                                .padding(.leading, CGFloat(node.depth * 14))
                            Spacer()
                            Text("p. \(node.pageNumber)")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(secondaryTextColor)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var bookmarksList: some View {
        let allPages = Array(Set(book.bookmarkedPages).union(annotatedPages).union(pageNotes.keys)).sorted()
        if allPages.isEmpty {
            emptyDrawerState(
                icon: "bookmark",
                title: "No Bookmarks or Page Notes Yet",
                subtitle: "Tap the bookmark ribbon or margin note button in the top bar while reading to save pages and quick thoughts."
            )
        } else {
            List {
                ForEach(allPages, id: \.self) { page in
                    let isBookmarked = book.isPageBookmarked(page)
                    let noteText = pageNotes[page]
                    let hasMarkup = annotatedPages.contains(page)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button {
                                onSelectPage(page)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isBookmarked ? "bookmark.fill" : "pencil.tip.crop.circle.fill")
                                        .foregroundColor(isBookmarked ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                                    Text("Page \(page)")
                                        .font(.body.monospacedDigit().weight(.medium))
                                        .foregroundColor(primaryTextColor)
                                    if hasMarkup {
                                        Text("Markup")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(BookStrideTheme.forestGreen.opacity(0.14))
                                            .foregroundColor(BookStrideTheme.forestGreen)
                                            .clipShape(Capsule())
                                    }
                                    Spacer()
                                    if page == currentPage {
                                        Text("Current")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(BookStrideTheme.forestGreen)
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                if editingNotePage == page {
                                    editingNotePage = nil
                                } else {
                                    noteEditorText = noteText ?? ""
                                    editingNotePage = page
                                }
                            } label: {
                                Image(systemName: noteText != nil ? "square.and.pencil" : "note.text.badge.plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(secondaryTextColor)
                            }
                            .buttonStyle(.plain)
                            .help("Edit Margin Note")
                        }

                        if editingNotePage == page {
                            HStack(spacing: 8) {
                                TextField("Margin note for page \(page)...", text: $noteEditorText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                Button("Save") {
                                    onUpdatePageNote(page, noteEditorText)
                                    editingNotePage = nil
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderedProminent)
                                .tint(BookStrideTheme.forestGreen)
                            }
                            .padding(.leading, 26)
                        } else if let noteText {
                            Text(noteText)
                                .font(.caption)
                                .foregroundColor(secondaryTextColor)
                                .lineLimit(2)
                                .padding(.leading, 26)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if isBookmarked {
                            Button(role: .destructive) {
                                onToggleBookmark(page)
                            } label: {
                                Label("Remove", systemImage: "bookmark.slash")
                            }
                        }
                    }
                }
            }
        }
    }

    private func emptyDrawerState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundColor(BookStrideTheme.mutedSlate.opacity(0.6))
            Text(title)
                .font(.headline)
                .foregroundColor(primaryTextColor)
            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(secondaryTextColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer()
        }
    }
}

private struct ReaderTimerStatusPill: View {
    @ObservedObject private var timerService = ReadingTimerService.shared

    let bookId: UUID
    let isUntimedReadingMode: Bool
    let isDarkTheme: Bool
    let onToggle: () -> Void

    private var isTrackingBook: Bool {
        !isUntimedReadingMode && timerService.activeState?.bookId == bookId
    }

    var body: some View {
        if isTrackingBook {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                        .frame(width: 7, height: 7)
                    Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundColor(isDarkTheme ? .white : BookStrideTheme.deepCharcoal)
                    Image(systemName: timerService.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(BookStrideTheme.forestGreen.opacity(0.14))
                .clipShape(Capsule())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.95))
            .help(timerService.isPaused ? "Resume Timer" : "Pause Timer")
        } else {
            Text("Untimed")
                .font(.caption2.weight(.semibold))
                .foregroundColor(isDarkTheme ? .white.opacity(0.65) : BookStrideTheme.mutedSlate)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
        }
    }
}

private struct ReaderCollapsedHUDTimerText: View {
    @ObservedObject private var timerService = ReadingTimerService.shared

    let bookId: UUID
    let isUntimedReadingMode: Bool

    var body: some View {
        if !isUntimedReadingMode && timerService.activeState?.bookId == bookId {
            HStack(spacing: 4) {
                Circle()
                    .fill(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                    .frame(width: 6, height: 6)
                Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                    .font(.caption2.monospacedDigit().weight(.semibold))
            }
        }
    }
}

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
    @AppStorage(ReaderPreferenceKeys.showZenCornerPill) private var showZenCornerPill: Bool = false
    @AppStorage(ReaderPreferenceKeys.hideStatusBarWhileReading) private var hideStatusBarWhileReading: Bool = true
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
    @State private var showingBookMindSheet: Bool = false
    @State private var bookMindTab: BookMindTab = .catchMeUp
    @State private var bookMindLookupTerm: String? = nil
    @State private var showingStudioPopover: Bool = false
    @State private var showingDisplayPopover: Bool = false
    @State private var showingGoToPagePopover: Bool = false
    @State private var showingMarginNotePopover: Bool = false
    @State private var isBookMindSectionExpanded: Bool = true
    @State private var isScanStudioExpanded: Bool = false
    @State private var isFocusControlsExpanded: Bool = false
    @State private var isMarkupSectionExpanded: Bool = true
    @State private var isMarkupToolsSubSectionExpanded: Bool = false
    @State private var isNotesSectionExpanded: Bool = true
    @State private var isMarkdownSubSectionExpanded: Bool = false
    @State private var isNavigateSectionExpanded: Bool = false
    @State private var jumpUndoOriginPage: Int? = nil
    @State private var jumpUndoDismissTask: Task<Void, Never>? = nil
    @State private var markdownExportURL: URL? = nil
    @State private var showingMarkdownShareSheet: Bool = false
    @State private var readerNoticeToast: String? = nil
    @State private var readerNoticeDismissTask: Task<Void, Never>? = nil
    @State private var returningWhisperDays: Int? = nil
    @State private var whisperDismissTask: Task<Void, Never>? = nil
    @State private var pageSaveDebounceTask: Task<Void, Never>? = nil
    @State private var marginNoteDraft: String = ""
    @StateObject private var bookMindController: BookMindController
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
    @State private var sessionActivatedPDFiumForMarkup: Bool = false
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
    @State private var readerViewportSize: CGSize = .zero
    #if os(macOS)
    @State private var isMacFullScreen: Bool = false
    @FocusState private var isMacReaderFocused: Bool
    #endif

    private let inactivityCheckTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    public init(book: Book) {
        self.book = book
        _bookMindController = StateObject(wrappedValue: BookMindController(bookId: book.id))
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

    private var hasVisualPDFAnnotations: Bool {
        pageAnnotationsByPage.values.contains { $0.hasVisibleMarkup }
    }

    private var shouldUsePDFium: Bool {
        if sessionActivatedPDFiumForMarkup || isMarkupMode {
            return true
        }
        switch pdfRendererPreference {
        case .automatic:
            return detectedJPEG2000 || hasVisualPDFAnnotations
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

    private var isTwoPageSpreadActive: Bool {
        activeFormat == .pdf && ReaderTrackingHelper.shouldUseTwoPageSpread(
            viewportSize: readerViewportSize,
            layoutMode: pdfLayoutMode,
            isEnabled: landscapeSpreadEnabled
        )
    }

    private var isAtFirstPDFSpread: Bool {
        if isTwoPageSpreadActive, let total = effectiveTotalPages, total > 0 {
            return ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPageNumber, pageCount: total) <= 1
        }
        return currentPageNumber <= 1
    }

    private var isAtLastPDFSpread: Bool {
        guard let total = effectiveTotalPages, total > 0 else { return true }
        if isTwoPageSpreadActive {
            let spreads = ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: total)
            let rep = ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPageNumber, pageCount: total)
            return spreads.last?.first == rep
        }
        return currentPageNumber >= total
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
                .zIndex(20)
                .transition(.opacity)
            } else if openedHandle != nil && showZenCornerPill {
                collapsedHUDPill
                    .zIndex(20)
                    .transition(.opacity)
            }

            if let undoPage = jumpUndoOriginPage, !isMarkupMode {
                VStack {
                    Spacer()
                    jumpUndoBanner(originPage: undoPage)
                        .padding(.bottom, isChromeVisible ? 104 : 28)
                }
                .zIndex(25)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let gapDays = returningWhisperDays, jumpUndoOriginPage == nil, liveTextSelection == nil, !isMarkupMode {
                VStack {
                    Spacer()
                    returningWhisperBanner(daysAgo: gapDays)
                        .padding(.bottom, isChromeVisible ? 104 : 28)
                }
                .zIndex(24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let liveSelection = liveTextSelection, !isMarkupMode {
                VStack {
                    Spacer()
                    liveTextSaveQuoteBanner(page: liveSelection.page, text: liveSelection.text)
                        .padding(.bottom, isChromeVisible ? (jumpUndoOriginPage != nil ? 150 : 104) : (jumpUndoOriginPage != nil ? 74 : 28))
                }
                .zIndex(25)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let noticeText = readerNoticeToast {
                VStack {
                    Spacer()
                    Text(noticeText)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(BookStrideTheme.forestGreen)
                        .clipShape(Capsule())
                        .shadow(color: Color.black.opacity(0.20), radius: 8, y: 3)
                        .padding(.bottom, isChromeVisible ? 104 : 32)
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
        #if os(iOS)
        .statusBarHidden(!isChromeVisible && !isMarkupMode && hideStatusBarWhileReading)
        #endif
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        readerViewportSize = proxy.size
                    }
                    .onChange(of: proxy.size) { _, newSize in
                        readerViewportSize = newSize
                    }
            }
        )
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
            jumpUndoDismissTask?.cancel()
            readerNoticeDismissTask?.cancel()
            whisperDismissTask?.cancel()
            pageSaveDebounceTask?.cancel()
            PDFiumBookMindImageRenderer.shared.releaseCachedDocument()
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
        #if canImport(UIKit)
        .sheet(isPresented: $showingMarkdownShareSheet) {
            if let url = markdownExportURL {
                ActivityViewSheet(activityItems: [url])
            }
        }
        #endif
        .sheet(isPresented: $showingBookMindSheet) {
            BookMindSheetView(
                bookTitle: book.title,
                currentPage: currentPageNumber,
                isDarkTheme: theme.isDark,
                controller: bookMindController,
                selectedTab: $bookMindTab,
                initialLookupTerm: bookMindLookupTerm,
                onJumpToPage: { page in
                    jumpToPage(page)
                }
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
        let primaryTextColor = theme.isDark ? Color.white : BookStrideTheme.deepCharcoal
        let secondaryTextColor = theme.isDark ? Color.white.opacity(0.68) : BookStrideTheme.mutedSlate
        let isMarked = book.isPageBookmarked(currentPageNumber)
        let hasMarkupOnPage = (pageAnnotationsByPage[currentPageNumber]?.hasVisibleMarkup == true)
        let hasNoteOnPage = (pageAnnotationsByPage[currentPageNumber]?.trimmedNote != nil)
        let hasAnnotationHighlight = hasMarkupOnPage || hasNoteOnPage || liveTextSelection != nil

        return HStack(spacing: 12) {
            // Left Floating Island: Done + Book Title & Page
            HStack(spacing: 10) {
                Button {
                    finishAndClose()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.caption.weight(.bold))
                        Text("Done")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(primaryTextColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))

                Divider()
                    .frame(height: 18)
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: 1) {
                    Text(book.title)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(primaryTextColor)
                        .lineLimit(1)

                    if let total = effectiveTotalPages, total > 0 {
                        Text("p. \(currentPageNumber) / \(total)")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(secondaryTextColor)
                    } else {
                        Text(activeFormat.displayName)
                            .font(.caption2.weight(.medium))
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                }
                .padding(.trailing, 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.12), radius: 8, y: 3)

            Spacer(minLength: 8)

            // Right Floating Island: Direct Pause + Bookmark + Studio Hub + Appearance (+ macOS Full Screen)
            HStack(spacing: 4) {
                timerStatusPill

                Button {
                    registerUserActivity()
                    withAnimation(BookStrideMotion.snappy) {
                        book.toggleBookmark(forPage: currentPageNumber)
                        book.updatedAt = Date()
                        try? modelContext.save()
                        syncBookMindUserMetadata()
                    }
                } label: {
                    Image(systemName: isMarked ? "bookmark.fill" : "bookmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(isMarked ? BookStrideTheme.streakAmber : primaryTextColor)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.001))
                        .contentShape(Circle())
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                .popover(isPresented: $showingMarginNotePopover, arrowEdge: .top) {
                    marginNotePopoverView
                }
                .help(isMarked ? "Remove Bookmark" : "Bookmark Page \(currentPageNumber)")
                .accessibilityLabel("Toggle Page Bookmark")

                Button {
                    registerUserActivity()
                    showingDisplayPopover = false
                    showingStudioPopover.toggle()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "ellipsis.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(hasAnnotationHighlight ? BookStrideTheme.forestGreen : primaryTextColor)
                            .frame(width: 36, height: 36)
                        if hasAnnotationHighlight {
                            Circle()
                                .fill(hasNoteOnPage ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                                .frame(width: 7, height: 7)
                                .offset(x: -5, y: 6)
                        }
                    }
                    .background(Color.primary.opacity(0.001))
                    .contentShape(Circle())
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                .popover(isPresented: $showingStudioPopover, arrowEdge: .top) {
                    studioHubPopover
                }
                .help("Annotate, Capture Quote & Navigate")
                .accessibilityLabel("Reader Studio Menu")

                Button {
                    registerUserActivity()
                    showingStudioPopover = false
                    showingDisplayPopover.toggle()
                } label: {
                    Image(systemName: "textformat.size")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(primaryTextColor)
                        .frame(width: 36, height: 36)
                        .background(Color.primary.opacity(0.001))
                        .contentShape(Circle())
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                .popover(isPresented: $showingDisplayPopover, arrowEdge: .top) {
                    displaySettingsPopover
                }
                .help("Reader Appearance & Settings")
                .accessibilityLabel("Reader Settings")

                #if os(macOS)
                Button {
                    registerUserActivity()
                    toggleMacFullScreen()
                } label: {
                    Image(systemName: isMacFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(isMacFullScreen ? BookStrideTheme.forestGreen : primaryTextColor)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
                .help(isMacFullScreen ? "Exit Full Screen (F)" : "Enter Full Screen (F)")
                #endif
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.12), radius: 8, y: 3)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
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
            },
            onSwitchToUntimed: {
                registerUserActivity()
                if isTrackingThisBook {
                    timerService.pauseSession()
                }
                isUntimedReadingMode = true
            },
            onFinishSession: {
                finishAndClose()
            }
        )
    }

    private var studioHubPopover: some View {
        let primaryTextColor = theme.isDark ? Color.white : BookStrideTheme.deepCharcoal
        let secondaryTextColor = theme.isDark ? Color.white.opacity(0.68) : BookStrideTheme.mutedSlate
        let hasMarkupOnPage = (pageAnnotationsByPage[currentPageNumber]?.hasVisibleMarkup == true)
        let notePreview = pageAnnotationsByPage[currentPageNumber]?.trimmedNote
        let availableTools: [ReaderMarkupTool] = {
            #if canImport(UIKit)
            return [.highlighter, .pen, .highlightBand, .eraser]
            #else
            return [.highlightBand, .eraser]
            #endif
        }()

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Reader Studio")
                        .font(.headline)
                        .foregroundColor(primaryTextColor)
                    Spacer()
                    Text("Page \(currentPageNumber)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(BookStrideTheme.forestGreen.opacity(0.12))
                        .clipShape(Capsule())
                }

                if activeFormat == .pdf {
                    DisclosureGroup(isExpanded: $isBookMindSectionExpanded) {
                        VStack(alignment: .leading, spacing: 6) {
                            studioMenuRow(
                                icon: "brain.head.profile",
                                tint: BookStrideTheme.forestGreen,
                                title: "Where Was I? (Catch Me Up)",
                                subtitle: bookMindController.recap?.lastReadLabel ?? "Recap Pages 1–\(currentPageNumber) (spoiler-free)"
                            ) {
                                presentAfterStudioDismiss {
                                    openBookMind(tab: .catchMeUp)
                                }
                            }

                            studioMenuRow(
                                icon: "person.2.wave.2",
                                tint: primaryTextColor,
                                title: liveTextSelection != nil ? "Who Is Selection?" : "Who Is This? (Cast & Terms)",
                                subtitle: liveTextSelection?.text ?? "Characters & concepts up to p. \(bookMindController.spoilerCeilingPage)"
                            ) {
                                let lookup = liveTextSelection?.text
                                presentAfterStudioDismiss {
                                    openBookMind(tab: .castAndTerms, lookupTerm: lookup)
                                }
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        HStack {
                            Label("Book Mind (Spoiler-Free)", systemImage: "sparkles")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(primaryTextColor)
                            Spacer()
                            Text("≤ p. \(bookMindController.spoilerCeilingPage)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundColor(BookStrideTheme.forestGreen)
                        }
                    }
                    .tint(BookStrideTheme.forestGreen)

                    Divider()
                }

                if activeFormat == .pdf {
                    DisclosureGroup(isExpanded: $isMarkupSectionExpanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            studioMenuRow(
                                icon: hasMarkupOnPage ? "pencil.tip.crop.circle.fill" : "highlighter",
                                tint: hasMarkupOnPage ? BookStrideTheme.forestGreen : primaryTextColor,
                                title: "Open Highlight & Markup",
                                subtitle: hasMarkupOnPage ? "Page \(currentPageNumber) has saved markup" : "Highlighter, pen, boxes & eraser"
                            ) {
                                enterPDFMarkupMode()
                            }

                            DisclosureGroup(isExpanded: $isMarkupToolsSubSectionExpanded) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 6) {
                                        ForEach(availableTools) { tool in
                                            Button {
                                                registerUserActivity()
                                                activeMarkupTool = tool
                                                enterPDFMarkupMode()
                                            } label: {
                                                VStack(spacing: 3) {
                                                    Image(systemName: tool.iconName)
                                                        .font(.caption.weight(.semibold))
                                                    Text(tool.displayName.components(separatedBy: " ").first ?? tool.displayName)
                                                        .font(.system(size: 10, weight: .medium))
                                                        .lineLimit(1)
                                                }
                                                .foregroundColor(activeMarkupTool == tool ? .white : primaryTextColor)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 6)
                                                .background(
                                                    activeMarkupTool == tool
                                                    ? BookStrideTheme.forestGreen
                                                    : Color.primary.opacity(0.06)
                                                )
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }

                                    HStack(spacing: 8) {
                                        Text("Ink")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(secondaryTextColor)
                                        Spacer()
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
                                                            .stroke(primaryTextColor, lineWidth: activeMarkupColor == color ? 2 : 0)
                                                            .padding(-2)
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                            .help(color.displayName)
                                        }
                                    }

                                    if hasMarkupOnPage {
                                        Button(role: .destructive) {
                                            registerUserActivity()
                                            saveHighlights([], forPage: currentPageNumber)
                                            saveDrawing(nil, forPage: currentPageNumber)
                                        } label: {
                                            Label("Clear Markup on Page \(currentPageNumber)", systemImage: "trash")
                                                .font(.caption.weight(.medium))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundColor(.red.opacity(0.85))
                                    }
                                }
                                .padding(.top, 6)
                                .padding(.leading, 4)
                            } label: {
                                Label("Quick Tools & Ink Palette", systemImage: "paintpalette")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(secondaryTextColor)
                            }
                            .tint(BookStrideTheme.forestGreen)
                        }
                        .padding(.top, 6)
                    } label: {
                        Label("Highlight & Markup", systemImage: "highlighter")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(primaryTextColor)
                    }
                    .tint(BookStrideTheme.forestGreen)

                    Divider()
                }

                DisclosureGroup(isExpanded: $isNotesSectionExpanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        if activeFormat == .pdf && pageSnapshotProvider != nil {
                            studioMenuRow(
                                icon: "quote.opening",
                                tint: liveTextSelection != nil ? BookStrideTheme.forestGreen : primaryTextColor,
                                title: liveTextSelection != nil ? "Save Selected Quote" : "Capture Quote from Page",
                                subtitle: liveTextSelection != nil ? "Live Text selection ready" : "Scan & send to Quote Cards",
                                isLoading: isCapturingQuoteSnapshot
                            ) {
                                presentAfterStudioDismiss {
                                    captureCurrentPageQuote()
                                }
                            }
                            .disabled(isCapturingQuoteSnapshot)
                        }

                        studioMenuRow(
                            icon: notePreview != nil ? "note.text.badge.plus" : "note.text",
                            tint: notePreview != nil ? BookStrideTheme.streakAmber : primaryTextColor,
                            title: "Quick Margin Note",
                            subtitle: notePreview ?? "Jot a thought for Page \(currentPageNumber)"
                        ) {
                            marginNoteDraft = notePreview ?? ""
                            presentAfterStudioDismiss {
                                showingMarginNotePopover = true
                            }
                        }

                        DisclosureGroup(isExpanded: $isMarkdownSubSectionExpanded) {
                            VStack(alignment: .leading, spacing: 6) {
                                studioMenuRow(
                                    icon: "doc.text",
                                    tint: BookStrideTheme.forestGreen,
                                    title: "Export Notes & Quotes (.md)",
                                    subtitle: "Markdown for Obsidian, Notion & Notes"
                                ) {
                                    presentAfterStudioDismiss {
                                        exportCurrentBookMarkdownFile()
                                    }
                                }

                                studioMenuRow(
                                    icon: "doc.on.clipboard",
                                    tint: primaryTextColor,
                                    title: "Copy Notes as Markdown",
                                    subtitle: "Copy highlights, quotes & notes"
                                ) {
                                    showingStudioPopover = false
                                    copyCurrentBookMarkdownToClipboard()
                                }
                            }
                            .padding(.top, 6)
                            .padding(.leading, 4)
                        } label: {
                            Label("Markdown Notes & Export", systemImage: "number.square")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(secondaryTextColor)
                        }
                        .tint(BookStrideTheme.forestGreen)
                    }
                    .padding(.top, 6)
                } label: {
                    Label("Quotes, Notes & Markdown", systemImage: "text.quote")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(primaryTextColor)
                }
                .tint(BookStrideTheme.forestGreen)

                Divider()

                DisclosureGroup(isExpanded: $isNavigateSectionExpanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        studioMenuRow(
                            icon: "list.bullet.indent",
                            tint: primaryTextColor,
                            title: "Contents & Bookmarks",
                            subtitle: "Outline, notes & marked pages"
                        ) {
                            presentAfterStudioDismiss {
                                showingOutlineSheet = true
                            }
                        }

                        if let total = effectiveTotalPages, total > 1, activeFormat == .pdf {
                            studioMenuRow(
                                icon: "arrow.up.right.square",
                                tint: primaryTextColor,
                                title: "Jump to Page…",
                                subtitle: "Currently on Page \(currentPageNumber) of \(total)"
                            ) {
                                goToPageInput = "\(currentPageNumber)"
                                presentAfterStudioDismiss {
                                    showingGoToPagePopover = true
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Label("Contents & Navigation", systemImage: "book.pages")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(primaryTextColor)
                }
                .tint(BookStrideTheme.forestGreen)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(minWidth: 296, idealWidth: 320, maxWidth: 336)
        .frame(minHeight: 310, idealHeight: 420, maxHeight: 520)
    }

    private func presentAfterStudioDismiss(_ action: @escaping () -> Void) {
        showingStudioPopover = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            action()
        }
    }

    private func enterPDFMarkupMode() {
        showingStudioPopover = false
        sessionActivatedPDFiumForMarkup = true
        withAnimation(BookStrideMotion.snappy) {
            isMarkupMode = true
            isChromeVisible = false
        }
    }

    private func buildCurrentBookMarkdown() -> String {
        let entryDTOs = book.journalEntries.map {
            JournalEntryDTO(
                id: $0.id,
                bookId: book.id,
                content: $0.content,
                entryType: $0.entryTypeRawValue,
                pageNumber: $0.pageNumber,
                isFavorite: $0.isFavorite,
                createdAt: $0.createdAt,
                updatedAt: $0.updatedAt
            )
        }
        let markedPages = Set(pageAnnotationsByPage.filter { $0.value.hasVisibleMarkup }.keys)
        return DataExportService.exportBookStudyMarkdown(
            bookTitle: book.title,
            bookAuthor: book.author,
            entries: entryDTOs,
            pageNotes: pageNotesMap,
            highlightedPages: markedPages,
            bookmarkedPages: book.bookmarkedPages
        )
    }

    private func exportCurrentBookMarkdownFile() {
        let markdown = buildCurrentBookMarkdown()
        do {
            let fileURL = try DataExportService.writeMarkdownExportFile(content: markdown, filenameBase: book.title)
            #if canImport(UIKit)
            markdownExportURL = fileURL
            showingMarkdownShareSheet = true
            #elseif os(macOS)
            MacFileExportPresenter.saveFiles([fileURL]) { saved in
                if saved {
                    showReaderNotice("Exported Markdown notes (.md)")
                }
            }
            #endif
        } catch {
            showReaderNotice("Markdown export failed")
        }
    }

    private func copyCurrentBookMarkdownToClipboard() {
        let markdown = buildCurrentBookMarkdown()
        #if canImport(UIKit)
        UIPasteboard.general.string = markdown
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
        #endif
        showReaderNotice("Copied Markdown notes to clipboard")
    }

    private func showReaderNotice(_ message: String) {
        readerNoticeDismissTask?.cancel()
        withAnimation(BookStrideMotion.snappy) {
            readerNoticeToast = message
        }
        readerNoticeDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(BookStrideMotion.snappy) {
                readerNoticeToast = nil
            }
        }
    }

    private func studioMenuRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let primaryTextColor = theme.isDark ? Color.white : BookStrideTheme.deepCharcoal
        let secondaryTextColor = theme.isDark ? Color.white.opacity(0.66) : BookStrideTheme.mutedSlate

        return Button {
            registerUserActivity()
            action()
        } label: {
            HStack(spacing: 11) {
                Group {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tint)
                    }
                }
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.11))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(primaryTextColor)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(secondaryTextColor)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(secondaryTextColor.opacity(0.7))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.98))
    }

    private var bottomScrubberBar: some View {
        HStack {
            Spacer(minLength: 0)
            Group {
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
                    VStack(spacing: 6) {
                        HStack(spacing: 10) {
                            Button {
                                stepPDFPage(delta: -1)
                            } label: {
                                Image(systemName: "chevron.left.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                            .disabled(isAtFirstPDFSpread)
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
                                stepPDFPage(delta: 1)
                            } label: {
                                Image(systemName: "chevron.right.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                            .disabled(isAtLastPDFSpread)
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
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: 460)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: Color.black.opacity(theme.isDark ? 0.34 : 0.12), radius: 10, y: 4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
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

                    ReaderCollapsedHUDTimerButton(
                        bookId: book.id,
                        isUntimedReadingMode: isUntimedReadingMode,
                        isDarkTheme: theme.isDark,
                        onTogglePause: {
                            registerUserActivity()
                            if timerService.isPaused {
                                isAutoPausedForInactivity = false
                                timerService.resumeSession()
                            } else {
                                timerService.pauseSession()
                            }
                        }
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
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .clipShape(Capsule())
                .shadow(color: Color.black.opacity(0.14), radius: 6, y: 2)
                .padding(.top, 18)
                .padding(.trailing, 18)
            }
            Spacer()
        }
    }

    private func jumpUndoBanner(originPage: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                jumpUndoDismissTask?.cancel()
                jumpUndoDismissTask = nil
                withAnimation(BookStrideMotion.snappy) {
                    jumpUndoOriginPage = nil
                }
                jumpToPage(originPage, recordUndo: false)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.subheadline)
                        .foregroundColor(BookStrideTheme.forestGreen)
                    Text("Back to p. \(originPage)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                }
            }
            .buttonStyle(.plain)

            Button {
                jumpUndoDismissTask?.cancel()
                jumpUndoDismissTask = nil
                withAnimation(BookStrideMotion.snappy) {
                    jumpUndoOriginPage = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss jump undo")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .clipShape(Capsule())
        .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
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

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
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
                    }

                    Divider()

                    DisclosureGroup(isExpanded: $isScanStudioExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            if shouldUsePDFium {
                                HStack(spacing: 10) {
                                    Text("Page Zoom")
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(primaryTextColor)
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
                                                .frame(minWidth: 42)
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

                            VStack(alignment: .leading, spacing: 6) {
                                Text("PDF Rendering Engine")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(secondaryTextColor)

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
                        }
                        .padding(.top, 8)
                    } label: {
                        Label("Scan Studio & Engine", systemImage: "camera.filters")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(primaryTextColor)
                    }
                    .tint(BookStrideTheme.forestGreen)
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

                DisclosureGroup(isExpanded: $isFocusControlsExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $autoHideToolbars) {
                            Label("Auto-Hide Into Full Screen", systemImage: "eye.slash")
                                .font(.caption.weight(.medium))
                                .foregroundColor(primaryTextColor)
                        }
                        .tint(BookStrideTheme.forestGreen)

                        #if os(iOS)
                        Toggle(isOn: $hideStatusBarWhileReading) {
                            Label("Hide Status Bar While Reading", systemImage: "rectangle.expand.vertical")
                                .font(.caption.weight(.medium))
                                .foregroundColor(primaryTextColor)
                        }
                        .tint(BookStrideTheme.forestGreen)
                        #endif

                        Toggle(isOn: $showZenCornerPill) {
                            Label("Corner Timer Pill While Hidden", systemImage: "timer")
                                .font(.caption.weight(.medium))
                                .foregroundColor(primaryTextColor)
                        }
                        .tint(BookStrideTheme.forestGreen)

                        Toggle(isOn: $keepScreenAwake) {
                            Label("Keep Screen Awake", systemImage: "sun.max")
                                .font(.caption.weight(.medium))
                                .foregroundColor(primaryTextColor)
                        }
                        .tint(BookStrideTheme.forestGreen)

                        Button {
                            showingDisplayPopover = false
                            withAnimation(BookStrideMotion.snappy) {
                                isChromeVisible = false
                            }
                        } label: {
                            Label("Enter Full-Screen Canvas Now", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(BookStrideTheme.forestGreen)
                    }
                    .padding(.top, 8)
                } label: {
                    Label("Focus & Full Screen", systemImage: "sparkles.rectangle.stack")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(primaryTextColor)
                }
                .tint(BookStrideTheme.forestGreen)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .frame(minWidth: 300, idealWidth: 344, maxWidth: 356)
        .frame(minHeight: 340, idealHeight: 440, maxHeight: 540)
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

    private func stepPDFPage(delta: Int) {
        let maxPage = max(1, effectiveTotalPages ?? currentPageNumber)
        if isTwoPageSpreadActive {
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

    #if os(macOS)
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

    private func handleMacKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard !hasActiveOverlayOrPopover && !isLoadingFile else {
            return .ignored
        }

        if press.key == .leftArrow || press.key == .pageUp {
            if activeFormat == .pdf {
                stepPDFPage(delta: -1)
                return .handled
            } else if activeFormat == .epub, currentChapterIndex > 0 {
                openEPUBChapter(at: currentChapterIndex - 1)
                return .handled
            }
        } else if press.key == .rightArrow || press.key == .pageDown || press.key == .space {
            if activeFormat == .pdf {
                stepPDFPage(delta: 1)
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
                configureBookMindForCurrentBook(pageCount: max(1, effectiveTotalPages ?? chapters.count))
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
        configureBookMindForCurrentBook(pageCount: pageCount)
    }

    private func configureBookMindForCurrentBook(pageCount: Int) {
        let docURL = openedHandle?.fileURL
        let scanRenderer: (@Sendable (_ pageNumber: Int) async -> CGImage?)? = docURL.map { url in
            { pageNumber in
                await PDFiumBookMindImageRenderer.shared.renderPageForOCR(url: url, oneBasedPage: pageNumber)
            }
        }
        let quotes: [(page: Int?, text: String)] = book.journalEntries.map { ($0.pageNumber, $0.content) }
        let lastSessionDate = book.lastReadingDate ?? book.sessions.map(\.startedAt).max()
        let markedPages = Set(pageAnnotationsByPage.filter { $0.value.hasVisibleMarkup }.keys)

        bookMindController.configure(
            documentURL: docURL,
            format: activeFormat,
            totalPages: pageCount,
            initialPage: currentPageNumber,
            lastReadDate: lastSessionDate,
            bookmarkedPages: book.bookmarkedPages,
            pageNotes: pageNotesMap,
            highlightedPages: markedPages,
            journalQuotes: quotes,
            scanImageProvider: scanRenderer
        )

        if let gapDays = BookMindPolicy.returningGapDays(
            lastReadDate: lastSessionDate,
            currentPage: currentPageNumber
        ) {
            whisperDismissTask?.cancel()
            withAnimation(BookStrideMotion.snappy) {
                returningWhisperDays = gapDays
            }
            whisperDismissTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                withAnimation(BookStrideMotion.snappy) {
                    returningWhisperDays = nil
                }
            }
        }
    }

    private func syncBookMindUserMetadata() {
        let quotes: [(page: Int?, text: String)] = book.journalEntries.map { ($0.pageNumber, $0.content) }
        let markedPages = Set(pageAnnotationsByPage.filter { $0.value.hasVisibleMarkup }.keys)
        bookMindController.updateUserMetadata(
            bookmarkedPages: book.bookmarkedPages,
            pageNotes: pageNotesMap,
            highlightedPages: markedPages,
            journalQuotes: quotes
        )
    }

    private func openBookMind(tab: BookMindTab, lookupTerm: String? = nil) {
        whisperDismissTask?.cancel()
        returningWhisperDays = nil
        bookMindTab = tab
        bookMindLookupTerm = lookupTerm
        bookMindController.advanceSpoilerCeiling(to: currentPageNumber, immediate: true)
        showingBookMindSheet = true
    }

    private func returningWhisperBanner(daysAgo: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                openBookMind(tab: .catchMeUp)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                    Text("Returning after \(daysAgo)d • Catch Me Up (p. \(currentPageNumber))")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                }
            }
            .buttonStyle(.plain)

            Button {
                whisperDismissTask?.cancel()
                withAnimation(BookStrideMotion.snappy) {
                    returningWhisperDays = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss catch-up whisper")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .clipShape(Capsule())
        .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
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
        bookMindController.advanceSpoilerCeiling(to: newPage)
        if book.currentPage != newPage {
            book.currentPage = newPage
            book.updatedAt = Date()
            pageSaveDebounceTask?.cancel()
            pageSaveDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(850))
                guard !Task.isCancelled else { return }
                try? modelContext.save()
            }
        }
    }

    private func jumpToPage(_ targetPage: Int, recordUndo: Bool = true) {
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

        let originPage = currentPageNumber
        let maxAllowed = max(1, effectiveTotalPages ?? targetPage)
        let clamped = max(1, min(maxAllowed, targetPage))

        if recordUndo && ReaderJumpUndoPolicy.shouldOfferUndo(from: originPage, to: clamped) {
            triggerJumpUndoToast(originPage: originPage)
        }

        currentPageNumber = clamped
        scrubberPageValue = Double(clamped)
        navigationRequest = ReaderPageJumpRequest(page: clamped)
    }

    private func triggerJumpUndoToast(originPage: Int) {
        jumpUndoDismissTask?.cancel()
        withAnimation(BookStrideMotion.snappy) {
            jumpUndoOriginPage = originPage
        }
        jumpUndoDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(ReaderJumpUndoPolicy.toastDurationSeconds))
            guard !Task.isCancelled else { return }
            withAnimation(BookStrideMotion.snappy) {
                jumpUndoOriginPage = nil
            }
        }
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
        showingBookMindSheet ||
        showingStudioPopover ||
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
        HStack(spacing: 8) {
            Button {
                registerUserActivity()
                quoteCapturePayload = ReaderQuoteCapturePayload(
                    pageNumber: page,
                    image: nil,
                    initialText: text
                )
            } label: {
                HStack(spacing: 6) {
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

            if activeFormat == .pdf {
                Button {
                    registerUserActivity()
                    openBookMind(tab: .castAndTerms, lookupTerm: text)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.bold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                        Text("Who Is This?")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.regularMaterial)
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))
            }
        }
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
        syncBookMindUserMetadata()
    }

    private func saveDrawing(_ drawingData: Data?, forPage page: Int) {
        let ann = fetchOrCreateAnnotation(forPage: page)
        ann.drawingData = (drawingData?.isEmpty == false) ? drawingData : nil
        ann.updatedAt = Date()
        pruneAnnotationIfEmpty(ann, forPage: page)
        try? modelContext.save()
        syncBookMindUserMetadata()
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
        syncBookMindUserMetadata()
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
    let onSwitchToUntimed: () -> Void
    let onFinishSession: () -> Void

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
                        .foregroundColor(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minHeight: 34)
                .background((timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen).opacity(0.14))
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(TactileCardButtonStyle(pressedScale: 0.95))
            .contextMenu {
                Button {
                    onToggle()
                } label: {
                    Label(timerService.isPaused ? "Resume Timer" : "Pause Timer", systemImage: timerService.isPaused ? "play.fill" : "pause.fill")
                }

                Button {
                    onSwitchToUntimed()
                } label: {
                    Label("Read Without Timing", systemImage: "clock.badge.xmark")
                }

                Divider()

                Button {
                    onFinishSession()
                } label: {
                    Label("Finish & Save Session", systemImage: "checkmark.circle")
                }
            }
            .help(timerService.isPaused ? "Resume Timer (Long-press for options)" : "Pause Timer (Long-press for options)")
        } else {
            Text("Untimed")
                .font(.caption2.weight(.semibold))
                .foregroundColor(isDarkTheme ? .white.opacity(0.65) : BookStrideTheme.mutedSlate)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
        }
    }
}

private struct ReaderCollapsedHUDTimerButton: View {
    @ObservedObject private var timerService = ReadingTimerService.shared

    let bookId: UUID
    let isUntimedReadingMode: Bool
    let isDarkTheme: Bool
    let onTogglePause: () -> Void

    var body: some View {
        if !isUntimedReadingMode && timerService.activeState?.bookId == bookId {
            Button(action: onTogglePause) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                        .frame(width: 6, height: 6)
                    Text(Formatters.formatDuration(seconds: timerService.currentElapsedSeconds, style: .timer))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundColor(isDarkTheme ? .white : BookStrideTheme.deepCharcoal)
                    Image(systemName: timerService.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(timerService.isPaused ? "Resume Timer" : "Pause Timer")
        }
    }
}

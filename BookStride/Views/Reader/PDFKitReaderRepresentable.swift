import SwiftUI
import PDFKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct ReaderPageJumpRequest: Equatable, Sendable {
    let page: Int
    let nonce: UUID

    init(page: Int, nonce: UUID = UUID()) {
        self.page = page
        self.nonce = nonce
    }
}

struct PDFPageSnapshot {
    let pageNumber: Int
    let platformImage: PlatformImage?
    let embeddedOrSelectedText: String?
}

struct ThemedPDFReaderView: View {
    let documentURL: URL
    @Binding var currentPage: Int
    @Binding var navigationRequest: ReaderPageJumpRequest?
    let layoutMode: PDFPageLayoutMode
    let theme: ReaderPaperTheme
    var landscapeSpreadEnabled: Bool = true
    let onDocumentLoaded: (_ pageCount: Int, _ outline: [PDFOutlineNode]) -> Void
    let onUserInteraction: () -> Void
    var onScrollOrPageTurnInteraction: (() -> Void)? = nil
    var onRegisterSnapshotProvider: ((@escaping () async -> PDFPageSnapshot?) -> Void)? = nil
    let onToggleChrome: () -> Void

    var body: some View {
        GeometryReader { geo in
            let useTwoPageSpread = ReaderTrackingHelper.shouldUseTwoPageSpread(
                viewportSize: geo.size,
                layoutMode: layoutMode,
                isEnabled: landscapeSpreadEnabled
            )
            PDFKitReaderRepresentable(
                documentURL: documentURL,
                currentPage: $currentPage,
                navigationRequest: $navigationRequest,
                layoutMode: layoutMode,
                useTwoPageSpread: useTwoPageSpread,
                theme: theme,
                onDocumentLoaded: onDocumentLoaded,
                onUserInteraction: onUserInteraction,
                onScrollOrPageTurnInteraction: onScrollOrPageTurnInteraction,
                onRegisterSnapshotProvider: onRegisterSnapshotProvider,
                onToggleChrome: onToggleChrome
            )
            .modifier(PDFPaperThemeModifier(theme: theme))
        }
    }
}

private struct PDFPaperThemeModifier: ViewModifier {
    let theme: ReaderPaperTheme

    func body(content: Content) -> some View {
        switch theme {
        case .ivory:
            content
        case .sepia:
            content
                .overlay(
                    Color(red: 0.955, green: 0.895, blue: 0.765)
                        .blendMode(.multiply)
                        .allowsHitTesting(false)
                )
        case .twilight:
            content
                .colorInvert()
                .contrast(0.90)
                .brightness(0.06)
        }
    }
}

#if canImport(UIKit)
struct PDFKitReaderRepresentable: UIViewRepresentable {
    let documentURL: URL
    @Binding var currentPage: Int
    @Binding var navigationRequest: ReaderPageJumpRequest?
    let layoutMode: PDFPageLayoutMode
    let useTwoPageSpread: Bool
    let theme: ReaderPaperTheme
    let onDocumentLoaded: (_ pageCount: Int, _ outline: [PDFOutlineNode]) -> Void
    let onUserInteraction: () -> Void
    let onScrollOrPageTurnInteraction: (() -> Void)?
    let onRegisterSnapshotProvider: ((@escaping () async -> PDFPageSnapshot?) -> Void)?
    let onToggleChrome: () -> Void

    func makeCoordinator() -> PDFKitCoordinator {
        PDFKitCoordinator(
            onPageChanged: { page in
                DispatchQueue.main.async {
                    if self.currentPage != page {
                        self.currentPage = page
                    }
                    self.onUserInteraction()
                    self.onScrollOrPageTurnInteraction?()
                }
            },
            onDocumentLoaded: onDocumentLoaded,
            onUserInteraction: onUserInteraction,
            onToggleChrome: onToggleChrome
        )
    }

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displaysPageBreaks = true
        pdfView.interpolationQuality = .high
        pdfView.pageBreakMargins = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        context.coordinator.attach(to: pdfView)

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(PDFKitCoordinator.handleTap(_:))
        )
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        pdfView.addGestureRecognizer(tap)

        let coord = context.coordinator
        DispatchQueue.main.async {
            self.onRegisterSnapshotProvider?({
                await MainActor.run {
                    coord.captureCurrentPageSnapshot()
                }
            })
        }

        context.coordinator.configure(
            pdfView: pdfView,
            documentURL: documentURL,
            layoutMode: layoutMode,
            useTwoPageSpread: useTwoPageSpread,
            theme: theme,
            initialPage: currentPage
        )
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.configure(
            pdfView: pdfView,
            documentURL: documentURL,
            layoutMode: layoutMode,
            useTwoPageSpread: useTwoPageSpread,
            theme: theme,
            initialPage: currentPage
        )
        if let request = navigationRequest,
           context.coordinator.consumeNavigationRequest(request, on: pdfView) {
            DispatchQueue.main.async {
                if self.navigationRequest?.nonce == request.nonce {
                    self.navigationRequest = nil
                }
            }
        }
    }
}
#elseif canImport(AppKit)
struct PDFKitReaderRepresentable: NSViewRepresentable {
    let documentURL: URL
    @Binding var currentPage: Int
    @Binding var navigationRequest: ReaderPageJumpRequest?
    let layoutMode: PDFPageLayoutMode
    let useTwoPageSpread: Bool
    let theme: ReaderPaperTheme
    let onDocumentLoaded: (_ pageCount: Int, _ outline: [PDFOutlineNode]) -> Void
    let onUserInteraction: () -> Void
    let onScrollOrPageTurnInteraction: (() -> Void)?
    let onRegisterSnapshotProvider: ((@escaping () async -> PDFPageSnapshot?) -> Void)?
    let onToggleChrome: () -> Void

    func makeCoordinator() -> PDFKitCoordinator {
        PDFKitCoordinator(
            onPageChanged: { page in
                DispatchQueue.main.async {
                    if self.currentPage != page {
                        self.currentPage = page
                    }
                    self.onUserInteraction()
                    self.onScrollOrPageTurnInteraction?()
                }
            },
            onDocumentLoaded: onDocumentLoaded,
            onUserInteraction: onUserInteraction,
            onToggleChrome: onToggleChrome
        )
    }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displaysPageBreaks = true
        pdfView.interpolationQuality = .high
        pdfView.pageBreakMargins = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        context.coordinator.attach(to: pdfView)

        let coord = context.coordinator
        DispatchQueue.main.async {
            self.onRegisterSnapshotProvider?({
                await MainActor.run {
                    coord.captureCurrentPageSnapshot()
                }
            })
        }

        context.coordinator.configure(
            pdfView: pdfView,
            documentURL: documentURL,
            layoutMode: layoutMode,
            useTwoPageSpread: useTwoPageSpread,
            theme: theme,
            initialPage: currentPage
        )
        return pdfView
    }

    func updateNSView(_ pdfView: PDFView, context: Context) {
        context.coordinator.configure(
            pdfView: pdfView,
            documentURL: documentURL,
            layoutMode: layoutMode,
            useTwoPageSpread: useTwoPageSpread,
            theme: theme,
            initialPage: currentPage
        )
        if let request = navigationRequest,
           context.coordinator.consumeNavigationRequest(request, on: pdfView) {
            DispatchQueue.main.async {
                if self.navigationRequest?.nonce == request.nonce {
                    self.navigationRequest = nil
                }
            }
        }
    }
}
#endif

@MainActor
final class PDFKitCoordinator: NSObject {
    private let onPageChanged: (Int) -> Void
    private let onDocumentLoaded: (_ pageCount: Int, _ outline: [PDFOutlineNode]) -> Void
    private let onUserInteraction: () -> Void
    private let onToggleChrome: () -> Void

    private weak var observedPDFView: PDFView?
    private var loadedDocumentURL: URL?
    private var currentLayoutMode: PDFPageLayoutMode?
    private var currentUseTwoPageSpread: Bool?
    private var lastAppliedTheme: ReaderPaperTheme?
    private var hasAppliedInitialFitScale = false
    private var lastFittedBoundsWidth: CGFloat = 0
    private var lastHandledJumpNonce: UUID?
    private var isApplyingProgrammaticNavigation = false
    private var pendingAnchorPageIndex: Int?
    private var anchorRetryCount: Int = 0
    private var pendingAnchorWorkItem: DispatchWorkItem?

    init(
        onPageChanged: @escaping (Int) -> Void,
        onDocumentLoaded: @escaping (_ pageCount: Int, _ outline: [PDFOutlineNode]) -> Void,
        onUserInteraction: @escaping () -> Void,
        onToggleChrome: @escaping () -> Void
    ) {
        self.onPageChanged = onPageChanged
        self.onDocumentLoaded = onDocumentLoaded
        self.onUserInteraction = onUserInteraction
        self.onToggleChrome = onToggleChrome
        super.init()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func attach(to pdfView: PDFView) {
        observedPDFView = pdfView
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePDFPageChanged(_:)),
            name: Notification.Name.PDFViewPageChanged,
            object: pdfView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePDFScaleChanged(_:)),
            name: Notification.Name.PDFViewScaleChanged,
            object: pdfView
        )
    }

    func configure(
        pdfView: PDFView,
        documentURL: URL,
        layoutMode: PDFPageLayoutMode,
        useTwoPageSpread: Bool,
        theme: ReaderPaperTheme,
        initialPage: Int
    ) {
        applyThemeIfNeeded(theme, to: pdfView)

        let needsDocumentLoad = (loadedDocumentURL != documentURL || pdfView.document == nil)
        let needsLayoutUpdate = (currentLayoutMode != layoutMode || currentUseTwoPageSpread != useTwoPageSpread)

        if needsDocumentLoad {
            loadedDocumentURL = documentURL
            hasAppliedInitialFitScale = false
            isApplyingProgrammaticNavigation = true

            // Apply display mode and usePageViewController BEFORE assigning the document
            // so PDFKit does not rebuild its internal page controller and reset to page 1.
            if needsLayoutUpdate {
                applyLayoutMode(layoutMode, useTwoPageSpread: useTwoPageSpread, to: pdfView)
            }

            if let document = PDFDocument(url: documentURL) {
                pdfView.document = document
                let pageCount = document.pageCount
                let startIndex = ReaderTrackingHelper.pdfPageIndex(
                    fromOneBasedPage: initialPage,
                    pageCount: pageCount
                )
                pendingAnchorPageIndex = startIndex
                anchorRetryCount = 0

                let outlineNodes = Self.extractOutline(from: document)
                DispatchQueue.main.async {
                    self.onDocumentLoaded(pageCount, outlineNodes)
                }
            } else {
                isApplyingProgrammaticNavigation = false
            }
        } else if needsLayoutUpdate {
            let preservedIndex: Int?
            if let existingPending = pendingAnchorPageIndex {
                preservedIndex = existingPending
            } else if let doc = pdfView.document, let current = pdfView.currentPage {
                let idx = doc.index(for: current)
                preservedIndex = idx == NSNotFound ? nil : idx
            } else {
                preservedIndex = nil
            }

            isApplyingProgrammaticNavigation = true
            applyLayoutMode(layoutMode, useTwoPageSpread: useTwoPageSpread, to: pdfView)
            pendingAnchorPageIndex = preservedIndex
            anchorRetryCount = 0
        }

        if pdfView.bounds.width > 10 && pdfView.bounds.height > 10 {
            if !hasAppliedInitialFitScale || abs(pdfView.bounds.width - lastFittedBoundsWidth) > 24 {
                hasAppliedInitialFitScale = true
                lastFittedBoundsWidth = pdfView.bounds.width
                pdfView.autoScales = true
            }
        }

        if pendingAnchorPageIndex != nil {
            applyPendingAnchorIfNeeded(on: pdfView)
        }
    }

    private func applyThemeIfNeeded(_ theme: ReaderPaperTheme, to pdfView: PDFView) {
        guard lastAppliedTheme != theme else { return }
        lastAppliedTheme = theme
        #if canImport(UIKit)
        switch theme {
        case .ivory:
            pdfView.backgroundColor = UIColor(red: 0.984, green: 0.976, blue: 0.961, alpha: 1.0)
        case .sepia:
            pdfView.backgroundColor = UIColor(red: 0.955, green: 0.915, blue: 0.835, alpha: 1.0)
        case .twilight:
            pdfView.backgroundColor = UIColor(white: 0.95, alpha: 1.0)
        }
        #elseif canImport(AppKit)
        switch theme {
        case .ivory:
            pdfView.backgroundColor = NSColor(red: 0.984, green: 0.976, blue: 0.961, alpha: 1.0)
        case .sepia:
            pdfView.backgroundColor = NSColor(red: 0.955, green: 0.915, blue: 0.835, alpha: 1.0)
        case .twilight:
            pdfView.backgroundColor = NSColor(white: 0.95, alpha: 1.0)
        }
        #endif
    }

    private func applyLayoutMode(_ layoutMode: PDFPageLayoutMode, useTwoPageSpread: Bool, to pdfView: PDFView) {
        currentLayoutMode = layoutMode
        currentUseTwoPageSpread = useTwoPageSpread
        switch layoutMode {
        case .singleSwipe:
            pdfView.displayDirection = .horizontal
            if useTwoPageSpread {
                #if canImport(UIKit)
                pdfView.usePageViewController(false, withViewOptions: nil)
                #endif
                pdfView.displayMode = .twoUp
                pdfView.displaysAsBook = true
            } else {
                pdfView.displayMode = .singlePage
                pdfView.displaysAsBook = false
                #if canImport(UIKit)
                pdfView.usePageViewController(true, withViewOptions: nil)
                #endif
            }
        case .continuousScroll:
            #if canImport(UIKit)
            pdfView.usePageViewController(false, withViewOptions: nil)
            #endif
            pdfView.displayDirection = .vertical
            pdfView.displayMode = .singlePageContinuous
            pdfView.displaysAsBook = false
        }
        pdfView.autoScales = true
    }

    private func applyPendingAnchorIfNeeded(on pdfView: PDFView) {
        guard let targetIndex = pendingAnchorPageIndex,
              let doc = pdfView.document,
              targetIndex >= 0, targetIndex < doc.pageCount,
              let targetPage = doc.page(at: targetIndex) else {
            pendingAnchorPageIndex = nil
            anchorRetryCount = 0
            isApplyingProgrammaticNavigation = false
            return
        }

        isApplyingProgrammaticNavigation = true

        // PDFKit ignores or resets `go(to:)` if bounds are still zero during initial SwiftUI mount.
        guard pdfView.bounds.width > 10, pdfView.bounds.height > 10 else {
            schedulePendingAnchorVerification(on: pdfView, targetIndex: targetIndex, delay: 0.06)
            return
        }

        let currentIdx = pdfView.currentPage.map { doc.index(for: $0) } ?? NSNotFound
        if currentIdx != targetIndex {
            pdfView.go(to: targetPage)
        }

        schedulePendingAnchorVerification(on: pdfView, targetIndex: targetIndex, delay: 0.10)
    }

    private func schedulePendingAnchorVerification(
        on pdfView: PDFView,
        targetIndex: Int,
        delay: TimeInterval
    ) {
        pendingAnchorWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self, weak pdfView] in
            guard let self, let pdfView else { return }
            guard self.pendingAnchorPageIndex == targetIndex,
                  let doc = pdfView.document else {
                return
            }

            let landedIdx = pdfView.currentPage.map { doc.index(for: $0) } ?? NSNotFound
            let hasValidBounds = pdfView.bounds.width > 10 && pdfView.bounds.height > 10

            if (landedIdx != targetIndex || !hasValidBounds) && self.anchorRetryCount < 8 {
                self.anchorRetryCount += 1
                self.applyPendingAnchorIfNeeded(on: pdfView)
            } else {
                self.pendingAnchorPageIndex = nil
                self.anchorRetryCount = 0
                self.isApplyingProgrammaticNavigation = false
            }
        }
        pendingAnchorWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func consumeNavigationRequest(_ request: ReaderPageJumpRequest, on pdfView: PDFView) -> Bool {
        guard lastHandledJumpNonce != request.nonce else { return false }
        lastHandledJumpNonce = request.nonce
        pendingAnchorWorkItem?.cancel()
        pendingAnchorPageIndex = nil
        anchorRetryCount = 0

        guard let doc = pdfView.document else { return true }
        let idx = ReaderTrackingHelper.pdfPageIndex(
            fromOneBasedPage: request.page,
            pageCount: doc.pageCount
        )
        if let targetPage = doc.page(at: idx) {
            isApplyingProgrammaticNavigation = true
            pdfView.go(to: targetPage)
            onUserInteraction()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                if self?.pendingAnchorPageIndex == nil {
                    self?.isApplyingProgrammaticNavigation = false
                }
            }
        }
        return true
    }

    @objc private func handlePDFPageChanged(_ notification: Notification) {
        guard !isApplyingProgrammaticNavigation,
              pendingAnchorPageIndex == nil,
              let pdfView = observedPDFView,
              let doc = pdfView.document,
              let current = pdfView.currentPage else {
            return
        }
        let idx = doc.index(for: current)
        guard idx != NSNotFound else { return }
        let oneBased = ReaderTrackingHelper.oneBasedPage(fromPDFIndex: idx, pageCount: doc.pageCount)
        onPageChanged(oneBased)
    }

    @objc private func handlePDFScaleChanged(_ notification: Notification) {
        DispatchQueue.main.async {
            self.onUserInteraction()
        }
    }

    func captureCurrentPageSnapshot() -> PDFPageSnapshot? {
        guard let pdfView = observedPDFView,
              let doc = pdfView.document,
              let page = pdfView.currentPage else {
            return nil
        }
        let idx = doc.index(for: page)
        let oneBased = idx == NSNotFound ? 1 : ReaderTrackingHelper.oneBasedPage(fromPDFIndex: idx, pageCount: doc.pageCount)

        let selectedText = pdfView.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bounds = page.bounds(for: .mediaBox)
        let longest = max(bounds.width, bounds.height, 1)
        let scale = 1800.0 / longest
        let thumbSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let rendered = page.thumbnail(of: thumbSize, for: .mediaBox)

        let pageText = (selectedText?.isEmpty == false)
            ? selectedText
            : page.string?.trimmingCharacters(in: .whitespacesAndNewlines)

        return PDFPageSnapshot(
            pageNumber: oneBased,
            platformImage: rendered,
            embeddedOrSelectedText: (pageText?.isEmpty == false) ? pageText : nil
        )
    }

    private static func extractOutline(from document: PDFDocument) -> [PDFOutlineNode] {
        guard let root = document.outlineRoot else { return [] }
        var collected: [PDFOutlineNode] = []

        func walk(_ node: PDFOutline, depth: Int) {
            guard collected.count < 400, depth <= 3 else { return }
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at: i) else { continue }
                let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let destinationPage = child.destination?.page
                    ?? (child.action as? PDFActionGoTo)?.destination.page
                if !label.isEmpty, let page = destinationPage {
                    let index = document.index(for: page)
                    if index != NSNotFound {
                        collected.append(
                            PDFOutlineNode(
                                title: label,
                                pageNumber: index + 1,
                                depth: depth
                            )
                        )
                    }
                }
                walk(child, depth: depth + 1)
                if collected.count >= 400 { break }
            }
        }

        walk(root, depth: 0)
        return collected
    }
}

#if canImport(UIKit)
extension PDFKitCoordinator: UIGestureRecognizerDelegate {
    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let pdfView = observedPDFView else { return }
        let point = gesture.location(in: pdfView)
        let area = pdfView.areaOfInterest(for: point)
        // Do not swallow taps directly on links or interactive PDF annotations.
        if area.contains(.linkArea) || area.contains(.controlArea) {
            onUserInteraction()
            return
        }
        onUserInteraction()
        onToggleChrome()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
#endif

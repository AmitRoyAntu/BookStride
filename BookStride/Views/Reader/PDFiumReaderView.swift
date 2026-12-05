import SwiftUI
import CoreGraphics
import PDFiumBridge
#if canImport(UIKit)
import UIKit
import PencilKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// MARK: - PDFium Thread-Safe Engine

private enum PDFiumLibraryInitializer {
    static let ensureInitialized: Void = {
        FPDF_InitLibrary()
    }()
}

enum PDFiumSerialRuntime {
    /// Single serial queue for all `FPDF_*` C calls in the process (PDFium is not multi-thread safe across queues).
    static let sharedQueue = DispatchQueue(label: "com.bookstride.pdfium.render", qos: .userInitiated)
}

final class PDFiumBookMindImageRenderer: @unchecked Sendable {
    static let shared = PDFiumBookMindImageRenderer()

    private var cachedURL: URL?
    private var cachedDocument: FPDF_DOCUMENT?

    private init() {
        _ = PDFiumLibraryInitializer.ensureInitialized
    }

    func releaseCachedDocument() {
        PDFiumSerialRuntime.sharedQueue.async { [weak self] in
            guard let self else { return }
            if let doc = self.cachedDocument {
                FPDF_CloseDocument(doc)
                self.cachedDocument = nil
                self.cachedURL = nil
            }
        }
    }

    func renderPageForOCR(url: URL, oneBasedPage pageNumber: Int, maxPixelDimension: Int = 1500) async -> CGImage? {
        await withCheckedContinuation { continuation in
            PDFiumSerialRuntime.sharedQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                if self.cachedURL != url || self.cachedDocument == nil {
                    if let existing = self.cachedDocument {
                        FPDF_CloseDocument(existing)
                        self.cachedDocument = nil
                    }
                    let doc: FPDF_DOCUMENT? = url.path.withCString { cPath in
                        FPDF_LoadDocument(cPath, nil)
                    }
                    self.cachedDocument = doc
                    self.cachedURL = doc != nil ? url : nil
                }

                guard let doc = self.cachedDocument else {
                    continuation.resume(returning: nil)
                    return
                }

                let pageCount = max(0, Int(FPDF_GetPageCount(doc)))
                let idx = Int32(pageNumber - 1)
                guard idx >= 0, idx < Int32(pageCount),
                      let page = FPDF_LoadPage(doc, idx) else {
                    continuation.resume(returning: nil)
                    return
                }
                defer { FPDF_ClosePage(page) }

                let pageW = max(1.0, CGFloat(FPDF_GetPageWidthF(page)))
                let pageH = max(1.0, CGFloat(FPDF_GetPageHeightF(page)))
                let longestSide = max(pageW, pageH)
                let scale = CGFloat(maxPixelDimension) / longestSide
                let pixelWidth = max(1, Int((pageW * scale).rounded()))
                let pixelHeight = max(1, Int((pageH * scale).rounded()))

                let colorSpace = CGColorSpaceCreateDeviceRGB()
                let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                guard let cgContext = CGContext(
                    data: nil,
                    width: pixelWidth,
                    height: pixelHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                ), let buffer = cgContext.data else {
                    continuation.resume(returning: nil)
                    return
                }

                guard let bitmap = FPDFBitmap_CreateEx(
                    Int32(pixelWidth),
                    Int32(pixelHeight),
                    FPDFBitmap_BGRx,
                    buffer,
                    Int32(cgContext.bytesPerRow)
                ) else {
                    continuation.resume(returning: nil)
                    return
                }
                defer { FPDFBitmap_Destroy(bitmap) }

                FPDFBitmap_FillRect(bitmap, 0, 0, Int32(pixelWidth), Int32(pixelHeight), 0xFFFFFFFF)
                FPDF_RenderPageBitmap(bitmap, page, 0, 0, Int32(pixelWidth), Int32(pixelHeight), 0, FPDF_ANNOT)

                continuation.resume(returning: cgContext.makeImage())
            }
        }
    }
}

private final class PDFiumDocumentHandle: @unchecked Sendable {
    private let renderQueue = PDFiumSerialRuntime.sharedQueue
    private let pageCache = NSCache<NSString, CGImage>()
    private var rawDocument: FPDF_DOCUMENT?
    private(set) var pageCount: Int = 0
    private(set) var pageSizes: [CGSize] = []
    private(set) var outlineNodes: [PDFOutlineNode] = []

    #if os(macOS)
    static let defaultMaxPixelDimension = 2400
    #else
    static let defaultMaxPixelDimension = 1800
    #endif
    static let highResMaxPixelDimension = 3000

    init() {
        _ = PDFiumLibraryInitializer.ensureInitialized
        pageCache.countLimit = 36
    }

    private static func cacheKeyString(pageNumber: Int, options: PDFScanProcessingOptions) -> String {
        "\(pageNumber)_\(options.cacheSuffix)"
    }

    deinit {
        if let doc = rawDocument {
            rawDocument = nil
            renderQueue.async {
                FPDF_CloseDocument(doc)
            }
        }
    }

    func open(url: URL) async throws -> (pageCount: Int, pageSizes: [CGSize], outline: [PDFOutlineNode]) {
        try await withCheckedThrowingContinuation { continuation in
            renderQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: BookFileAccessError.unreadableFile(url.lastPathComponent))
                    return
                }
                if let existing = self.rawDocument {
                    FPDF_CloseDocument(existing)
                    self.rawDocument = nil
                }
                self.pageCache.removeAllObjects()

                let loadedDoc: FPDF_DOCUMENT? = url.path.withCString { cPath in
                    FPDF_LoadDocument(cPath, nil)
                }
                guard let doc = loadedDoc else {
                    continuation.resume(throwing: BookFileAccessError.unreadableFile(url.lastPathComponent))
                    return
                }

                self.rawDocument = doc
                let count = max(0, Int(FPDF_GetPageCount(doc)))
                self.pageCount = count

                var sizes: [CGSize] = []
                sizes.reserveCapacity(count)
                for idx in 0..<count {
                    var fsSize = FS_SIZEF(width: 612, height: 792)
                    if FPDF_GetPageSizeByIndexF(doc, Int32(idx), &fsSize) != 0,
                       fsSize.width > 0, fsSize.height > 0 {
                        sizes.append(CGSize(width: CGFloat(fsSize.width), height: CGFloat(fsSize.height)))
                    } else {
                        sizes.append(CGSize(width: 612, height: 792))
                    }
                }
                self.pageSizes = sizes
                let outline = Self.extractOutline(from: doc)
                self.outlineNodes = outline
                continuation.resume(returning: (count, sizes, outline))
            }
        }
    }

    func cachedImage(forPageOneBased pageNumber: Int, options: PDFScanProcessingOptions) -> CGImage? {
        pageCache.object(forKey: Self.cacheKeyString(pageNumber: pageNumber, options: options) as NSString)
    }

    func renderPage(oneBasedPage pageNumber: Int, options: PDFScanProcessingOptions) async -> CGImage? {
        let keyString = Self.cacheKeyString(pageNumber: pageNumber, options: options)
        if let cached = pageCache.object(forKey: keyString as NSString) {
            return cached
        }
        return await withCheckedContinuation { continuation in
            renderQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                let nsKey = keyString as NSString
                if let cached = self.pageCache.object(forKey: nsKey) {
                    continuation.resume(returning: cached)
                    return
                }
                let idx = Int32(pageNumber - 1)
                guard let doc = self.rawDocument,
                      idx >= 0, idx < Int32(self.pageCount),
                      let page = FPDF_LoadPage(doc, idx) else {
                    continuation.resume(returning: nil)
                    return
                }
                defer { FPDF_ClosePage(page) }

                let pageW = max(1.0, CGFloat(FPDF_GetPageWidthF(page)))
                let pageH = max(1.0, CGFloat(FPDF_GetPageHeightF(page)))
                let longestSide = max(pageW, pageH)
                let scale = CGFloat(options.maxPixelDimension) / longestSide
                let pixelWidth = max(1, Int((pageW * scale).rounded()))
                let pixelHeight = max(1, Int((pageH * scale).rounded()))

                let colorSpace = CGColorSpaceCreateDeviceRGB()
                // Note: FPDFBitmap_BGRA_Premul (5) is Skia-only and returns NULL on default AGG builds.
                // FPDFBitmap_BGRx (3) writes [B, G, R, unused] which matches 32-bit little-endian noneSkipFirst.
                let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                guard let cgContext = CGContext(
                    data: nil,
                    width: pixelWidth,
                    height: pixelHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                ), let buffer = cgContext.data else {
                    continuation.resume(returning: nil)
                    return
                }

                guard let bitmap = FPDFBitmap_CreateEx(
                    Int32(pixelWidth),
                    Int32(pixelHeight),
                    FPDFBitmap_BGRx,
                    buffer,
                    Int32(cgContext.bytesPerRow)
                ) else {
                    continuation.resume(returning: nil)
                    return
                }
                defer { FPDFBitmap_Destroy(bitmap) }

                FPDFBitmap_FillRect(
                    bitmap,
                    0,
                    0,
                    Int32(pixelWidth),
                    Int32(pixelHeight),
                    0xFFFFFFFF
                )

                FPDF_RenderPageBitmap(
                    bitmap,
                    page,
                    0,
                    0,
                    Int32(pixelWidth),
                    Int32(pixelHeight),
                    0,
                    FPDF_ANNOT
                )

                if let rawImage = cgContext.makeImage() {
                    let processed = PDFScanImageProcessor.process(cgImage: rawImage, options: options)
                    self.pageCache.setObject(processed, forKey: nsKey)
                    continuation.resume(returning: processed)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func extractOutline(from document: FPDF_DOCUMENT) -> [PDFOutlineNode] {
        var collected: [PDFOutlineNode] = []
        var visited = Set<UnsafeRawPointer>()

        func walk(parent: FPDF_BOOKMARK?, depth: Int) {
            guard depth <= 3, collected.count < 400 else { return }
            var current = FPDFBookmark_GetFirstChild(document, parent)
            while let bookmark = current {
                let rawPtr = UnsafeRawPointer(bookmark)
                guard !visited.contains(rawPtr) else { break }
                visited.insert(rawPtr)

                let titleBytes = FPDFBookmark_GetTitle(bookmark, nil, 0)
                var title = ""
                if titleBytes > 2 {
                    let count = Int(titleBytes) / MemoryLayout<UInt16>.size
                    var buffer = [UInt16](repeating: 0, count: count)
                    buffer.withUnsafeMutableBytes { rawBuf in
                        if let base = rawBuf.baseAddress {
                            _ = FPDFBookmark_GetTitle(bookmark, base, titleBytes)
                        }
                    }
                    let trimmedUnits = buffer.prefix { $0 != 0 }
                    title = String(decoding: trimmedUnits, as: UTF16.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }

                var pageIdx: Int32 = -1
                if let dest = FPDFBookmark_GetDest(document, bookmark) {
                    pageIdx = FPDFDest_GetDestPageIndex(document, dest)
                } else if let action = FPDFBookmark_GetAction(bookmark),
                          let dest = FPDFAction_GetDest(document, action) {
                    pageIdx = FPDFDest_GetDestPageIndex(document, dest)
                }

                if !title.isEmpty && pageIdx >= 0 {
                    collected.append(
                        PDFOutlineNode(
                            title: title,
                            pageNumber: Int(pageIdx) + 1,
                            depth: depth
                        )
                    )
                }

                walk(parent: bookmark, depth: depth + 1)
                if collected.count >= 400 { break }
                current = FPDFBookmark_GetNextSibling(document, bookmark)
            }
        }

        walk(parent: nil, depth: 0)
        return collected
    }
}

// MARK: - SwiftUI PDFium Reader View

struct PDFiumReaderView: View {
    let documentURL: URL
    @Binding var currentPage: Int
    @Binding var navigationRequest: ReaderPageJumpRequest?
    @Binding var zoomScale: CGFloat
    let layoutMode: PDFPageLayoutMode
    let theme: ReaderPaperTheme
    let isChromeVisible: Bool
    var enhanceScanContrast: Bool = false
    var trimScanMargins: Bool = false
    var landscapeSpreadEnabled: Bool = true
    var isMarkupMode: Bool = false
    var activeMarkupTool: ReaderMarkupTool = .highlighter
    var activeMarkupColor: ReaderMarkupColor = .sunbeam
    var pencilOnlyDrawing: Bool = false
    var pageHighlights: [Int: [PDFPageHighlightRect]] = [:]
    var pageDrawings: [Int: Data] = [:]
    let onDocumentLoaded: (_ pageCount: Int, _ outline: [PDFOutlineNode]) -> Void
    let onUserInteraction: () -> Void
    var onScrollOrPageTurnInteraction: (() -> Void)? = nil
    var onHighlightsChanged: (_ pageNumber: Int, _ highlights: [PDFPageHighlightRect]) -> Void = { _, _ in }
    var onDrawingChanged: (_ pageNumber: Int, _ drawingData: Data?) -> Void = { _, _ in }
    var onLiveTextSelectionChanged: (_ pageNumber: Int?, _ selectedText: String?) -> Void = { _, _ in }
    var onRegisterSnapshotProvider: ((@escaping () async -> PDFPageSnapshot?) -> Void)? = nil
    let onToggleChrome: () -> Void

    @StateObject private var model = PDFiumViewModel()
    @State private var scrolledPageID: Int?
    @State private var didInitialScroll: Bool = false
    @State private var pendingAnchorTarget: Int? = nil
    @State private var anchorTask: Task<Void, Never>? = nil
    @State private var activeLiveTextSelection: (page: Int, text: String)? = nil
    @GestureState private var verticalPinchScale: CGFloat = 1.0

    private func processingOptions(highRes: Bool = false) -> PDFScanProcessingOptions {
        PDFScanProcessingOptions(
            enhanceContrast: enhanceScanContrast,
            trimMargins: trimScanMargins,
            maxPixelDimension: highRes
                ? PDFiumDocumentHandle.highResMaxPixelDimension
                : PDFiumDocumentHandle.defaultMaxPixelDimension
        )
    }

    var body: some View {
        Group {
            if model.isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text("Preparing JP2 compatibility engine...")
                        .font(.subheadline)
                        .foregroundColor(theme.isDark ? .white.opacity(0.75) : BookStrideTheme.mutedSlate)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorText = model.loadErrorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundColor(BookStrideTheme.streakAmber)
                    Text(errorText)
                        .font(.subheadline)
                        .foregroundColor(theme.isDark ? .white : BookStrideTheme.deepCharcoal)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.pageCount > 0 {
                GeometryReader { geo in
                    let useTwoPageSpread = ReaderTrackingHelper.shouldUseTwoPageSpread(
                        viewportSize: geo.size,
                        layoutMode: layoutMode,
                        isEnabled: landscapeSpreadEnabled
                    )
                    ScrollViewReader { scrollProxy in
                        Group {
                            if layoutMode == .singleSwipe {
                                horizontalPagedReader(
                                    geo: geo,
                                    useTwoPageSpread: useTwoPageSpread
                                )
                            } else {
                                verticalContinuousReader(
                                    geo: geo,
                                    scrollProxy: scrollProxy
                                )
                            }
                        }
                        .onChange(of: navigationRequest) { _, request in
                            guard let request, model.pageCount > 0 else { return }
                            let target = ReaderTrackingHelper.pdfAnchorSlotID(
                                forPage: request.page,
                                pageCount: model.pageCount,
                                layoutMode: layoutMode,
                                useTwoPageSpread: useTwoPageSpread
                            )
                            if layoutMode == .continuousScroll {
                                anchorTask?.cancel()
                                pendingAnchorTarget = nil
                                didInitialScroll = true
                                scrollProxy.scrollTo(target, anchor: .top)
                                scrolledPageID = target
                            } else {
                                zoomScale = 1.0
                                if currentPage != target {
                                    currentPage = target
                                }
                            }
                            model.prefetchAround(page: target, options: processingOptions(), includeSpread: useTwoPageSpread)
                            navigationRequest = nil
                        }
                        .onChange(of: useTwoPageSpread) { _, newSpread in
                            guard model.pageCount > 0 else { return }
                            let anchorID = ReaderTrackingHelper.pdfAnchorSlotID(
                                forPage: currentPage,
                                pageCount: model.pageCount,
                                layoutMode: layoutMode,
                                useTwoPageSpread: newSpread
                            )
                            if layoutMode == .singleSwipe, currentPage != anchorID {
                                currentPage = anchorID
                            }
                            model.prefetchAround(page: anchorID, options: processingOptions(), includeSpread: newSpread)
                        }
                    }
                }
            }
        }
        .task(id: documentURL) {
            anchorTask?.cancel()
            didInitialScroll = false
            pendingAnchorTarget = nil
            await model.loadDocument(url: documentURL)
            if model.pageCount > 0 {
                let target = min(max(1, currentPage), model.pageCount)
                model.trackedPageNumber = target
                model.currentProcessingOptions = processingOptions(highRes: false)
                pendingAnchorTarget = target
                scrolledPageID = target
                onDocumentLoaded(model.pageCount, model.outline)
                registerSnapshotClosure()
            }
        }
        .onDisappear {
            anchorTask?.cancel()
        }
        .onChange(of: currentPage) { _, newPage in
            model.trackedPageNumber = newPage
        }
        .onChange(of: enhanceScanContrast) { _, _ in
            model.currentProcessingOptions = processingOptions(highRes: false)
        }
        .onChange(of: trimScanMargins) { _, _ in
            model.currentProcessingOptions = processingOptions(highRes: false)
        }
        .onChange(of: layoutMode) { _, newMode in
            anchorTask?.cancel()
            let preserved = min(max(1, currentPage), max(1, model.pageCount))
            if newMode == .singleSwipe {
                didInitialScroll = true
                pendingAnchorTarget = nil
                if currentPage != preserved && model.pageCount > 0 {
                    currentPage = preserved
                }
            } else {
                didInitialScroll = false
                pendingAnchorTarget = preserved
                scrolledPageID = preserved
            }
        }
        .onChange(of: scrolledPageID) { _, newID in
            guard let newID,
                  didInitialScroll,
                  pendingAnchorTarget == nil,
                  layoutMode == .continuousScroll,
                  model.pageCount > 0 else {
                return
            }
            let clamped = min(max(1, newID), model.pageCount)
            if currentPage != clamped {
                currentPage = clamped
            }
            model.trackedPageNumber = clamped
            onUserInteraction()
            if !isMarkupMode {
                onScrollOrPageTurnInteraction?()
            }
            model.prefetchAround(page: clamped, options: processingOptions(), includeSpread: false)
        }
    }

    private func registerSnapshotClosure() {
        let viewModel = model
        onRegisterSnapshotProvider?({
            let (targetPage, opts, selectedText) = await MainActor.run {
                (
                    viewModel.trackedLiveText?.page ?? viewModel.trackedPageNumber,
                    viewModel.currentProcessingOptions,
                    viewModel.trackedLiveText?.text
                )
            }
            let cgImg = await viewModel.renderPage(targetPage, options: opts)
            let platformImg: PlatformImage? = cgImg.map { image in
                #if canImport(UIKit)
                return UIImage(cgImage: image)
                #elseif canImport(AppKit)
                return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                #endif
            }
            return PDFPageSnapshot(
                pageNumber: targetPage,
                platformImage: platformImg,
                embeddedOrSelectedText: selectedText
            )
        })
    }

    @ViewBuilder
    private func horizontalPagedReader(
        geo: GeometryProxy,
        useTwoPageSpread: Bool
    ) -> some View {
        let topInset: CGFloat = isChromeVisible ? 64 : 18
        let bottomInset: CGFloat = isChromeVisible ? 92 : 18
        let baseOptions = processingOptions(highRes: false)
        let spreads: [[Int]] = useTwoPageSpread
            ? ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: model.pageCount)
            : (1...model.pageCount).map { [$0] }

        #if os(iOS)
        let anchorSlotID = ReaderTrackingHelper.pdfAnchorSlotID(
            forPage: currentPage,
            pageCount: model.pageCount,
            layoutMode: .singleSwipe,
            useTwoPageSpread: useTwoPageSpread
        )

        PDFiumPageControllerRepresentable(
            documentURL: documentURL,
            spreads: spreads,
            anchorSlotID: anchorSlotID,
            topInset: topInset,
            bottomInset: bottomInset,
            baseOptions: baseOptions,
            theme: theme,
            zoomScale: zoomScale,
            isMarkupMode: isMarkupMode,
            activeTool: activeMarkupTool,
            activeColor: activeMarkupColor,
            pencilOnlyDrawing: pencilOnlyDrawing,
            pageHighlights: pageHighlights,
            pageDrawings: pageDrawings,
            model: model,
            onZoomScaleChanged: { newZoom in
                if abs(zoomScale - newZoom) > 0.02 {
                    zoomScale = newZoom
                }
            },
            onSlotSelected: { newSlotID in
                let clamped = min(max(1, newSlotID), model.pageCount)
                if zoomScale > 1.02 {
                    zoomScale = 1.0
                }
                if currentPage != clamped {
                    currentPage = clamped
                }
                model.trackedPageNumber = clamped
                onUserInteraction()
                if !isMarkupMode {
                    onScrollOrPageTurnInteraction?()
                }
                model.prefetchAround(page: clamped, options: processingOptions(), includeSpread: useTwoPageSpread)
            },
            onHighlightsChanged: onHighlightsChanged,
            onDrawingChanged: onDrawingChanged,
            onLiveTextSelectionChanged: { pageNum, text in
                if let pageNum, let text, !text.isEmpty {
                    model.trackedLiveText = (pageNum, text)
                } else {
                    model.trackedLiveText = nil
                }
                onLiveTextSelectionChanged(pageNum, text)
            },
            onToggleChrome: onToggleChrome,
            onUserInteraction: onUserInteraction
        )
        .onAppear {
            model.prefetchAround(page: anchorSlotID, options: processingOptions(), includeSpread: useTwoPageSpread)
        }
        #elseif os(macOS)
        let activeRep = useTwoPageSpread
            ? ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPage, pageCount: model.pageCount)
            : min(max(1, currentPage), model.pageCount)
        let activeSpread = spreads.first(where: { $0.first == activeRep }) ?? spreads.first ?? [1]

        ZStack {
            PDFiumSpreadSlotView(
                pages: activeSpread,
                baseOptions: baseOptions,
                theme: theme,
                zoomScale: $zoomScale,
                allowsFreePanZoom: true,
                isMarkupMode: isMarkupMode,
                activeTool: activeMarkupTool,
                activeColor: activeMarkupColor,
                pencilOnlyDrawing: pencilOnlyDrawing,
                pageHighlights: pageHighlights,
                pageDrawings: pageDrawings,
                model: model,
                onHighlightsChanged: onHighlightsChanged,
                onDrawingChanged: onDrawingChanged,
                onLiveTextSelectionChanged: { pageNum, text in
                    if let pageNum, let text, !text.isEmpty {
                        model.trackedLiveText = (pageNum, text)
                    } else {
                        model.trackedLiveText = nil
                    }
                    onLiveTextSelectionChanged(pageNum, text)
                },
                onToggleChrome: onToggleChrome,
                onUserInteraction: onUserInteraction
            )
            .id("\(activeRep)_\(useTwoPageSpread)")
            .padding(.top, topInset)
            .padding(.bottom, bottomInset)
            .padding(.horizontal, 18)
            .frame(width: max(1, geo.size.width), height: max(1, geo.size.height))
            .animation(BookStrideMotion.snappy, value: isChromeVisible)
            .background(
                MacHorizontalSwipePageTurnOverlay(
                    isEnabled: !isMarkupMode && zoomScale <= 1.02 && model.pageCount > 1,
                    onStepSpread: { delta in
                        stepSpread(by: delta, useTwoPageSpread: useTwoPageSpread)
                    }
                )
            )
            .task(id: "\(activeRep)_\(useTwoPageSpread)_\(baseOptions.cacheSuffix)") {
                model.prefetchAround(page: activeRep, options: processingOptions(), includeSpread: useTwoPageSpread)
            }

            if model.pageCount > 1 && !isMarkupMode {
                HStack {
                    if activeRep > 1 {
                        macPageArrowButton(systemName: "chevron.left") {
                            stepSpread(by: -1, useTwoPageSpread: useTwoPageSpread)
                        }
                    }
                    Spacer()
                    let lastPageInView = activeSpread.last ?? activeRep
                    if lastPageInView < model.pageCount {
                        macPageArrowButton(systemName: "chevron.right") {
                            stepSpread(by: 1, useTwoPageSpread: useTwoPageSpread)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
        }
        #endif
    }

    @ViewBuilder
    private func verticalContinuousReader(geo: GeometryProxy, scrollProxy: ScrollViewProxy) -> some View {
        let baseWidth: CGFloat = {
            #if os(macOS)
            return max(440, min(geo.size.width - 72, 1020))
            #else
            return max(260, min(geo.size.width - 24, 860))
            #endif
        }()
        let liveZoom = min(2.8, max(1.0, zoomScale * verticalPinchScale))
        let zoomedWidth = baseWidth * liveZoom
        let baseOptions = processingOptions(highRes: false)

        ScrollView(liveZoom > 1.02 ? [.vertical, .horizontal] : .vertical) {
            LazyVStack(spacing: 16) {
                ForEach(1...model.pageCount, id: \.self) { pageNumber in
                    let ratio = model.effectiveAspectRatio(forPage: pageNumber, trimMargins: trimScanMargins)
                    let targetHeight = zoomedWidth / max(0.3, ratio)
                    PDFiumSpreadSlotView(
                        pages: [pageNumber],
                        baseOptions: baseOptions,
                        theme: theme,
                        zoomScale: $zoomScale,
                        allowsFreePanZoom: false,
                        isMarkupMode: isMarkupMode,
                        activeTool: activeMarkupTool,
                        activeColor: activeMarkupColor,
                        pencilOnlyDrawing: pencilOnlyDrawing,
                        pageHighlights: pageHighlights,
                        pageDrawings: pageDrawings,
                        model: model,
                        onHighlightsChanged: onHighlightsChanged,
                        onDrawingChanged: onDrawingChanged,
                        onLiveTextSelectionChanged: { pageNum, text in
                            if let pageNum, let text, !text.isEmpty {
                                model.trackedLiveText = (pageNum, text)
                            } else {
                                model.trackedLiveText = nil
                            }
                            onLiveTextSelectionChanged(pageNum, text)
                        },
                        onToggleChrome: onToggleChrome,
                        onUserInteraction: onUserInteraction
                    )
                    .frame(width: zoomedWidth, height: targetHeight)
                    .id(pageNumber)
                }
            }
            .scrollTargetLayout()
            .frame(minWidth: geo.size.width)
            .padding(.top, 24)
            .padding(.bottom, 32)
        }
        .scrollDisabled(isMarkupMode)
        .scrollPosition(id: $scrolledPageID)
        #if os(iOS)
        .background(DisableAncestorScrollToTopView())
        #endif
        #if os(macOS)
        .simultaneousGesture(
            MagnifyGesture()
                .updating($verticalPinchScale) { value, state, _ in
                    state = value.magnification
                }
                .onEnded { value in
                    let updated = min(2.6, max(1.0, ((zoomScale * value.magnification) * 10).rounded() / 10))
                    withAnimation(BookStrideMotion.snappy) {
                        zoomScale = updated < 1.06 ? 1.0 : updated
                    }
                    onUserInteraction()
                }
        )
        #endif
        .onAppear {
            anchorInitialPageIfNeeded(scrollProxy: scrollProxy, useTwoPageSpread: false)
        }
    }

    #if os(macOS)
    private func macPageArrowButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.subheadline.weight(.bold))
                .foregroundColor(theme.isDark ? .white.opacity(0.9) : BookStrideTheme.deepCharcoal)
                .frame(width: 36, height: 36)
                .background(.ultraThinMaterial)
                .clipShape(Circle())
                .shadow(color: Color.black.opacity(0.14), radius: 5, y: 2)
        }
        .buttonStyle(TactileCardButtonStyle(pressedScale: 0.92))
    }

    private func stepSpread(by delta: Int, useTwoPageSpread: Bool) {
        let target: Int
        if useTwoPageSpread {
            let spreads = ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: model.pageCount)
            let rep = ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPage, pageCount: model.pageCount)
            let currentSpreadIdx = spreads.firstIndex(where: { $0.first == rep }) ?? 0
            let nextSpreadIdx = min(max(0, currentSpreadIdx + delta), max(0, spreads.count - 1))
            target = spreads[nextSpreadIdx][0]
        } else {
            target = min(max(1, currentPage + delta), model.pageCount)
        }
        guard target != currentPage else { return }
        onUserInteraction()
        if !isMarkupMode {
            onScrollOrPageTurnInteraction?()
        }
        if zoomScale > 1.02 {
            zoomScale = 1.0
        }
        withAnimation(BookStrideMotion.snappy) {
            currentPage = target
        }
        model.prefetchAround(page: target, options: processingOptions(), includeSpread: useTwoPageSpread)
    }
    #endif

    private func anchorInitialPageIfNeeded(scrollProxy: ScrollViewProxy, useTwoPageSpread: Bool) {
        guard !didInitialScroll, model.pageCount > 0 else { return }
        let targetID = ReaderTrackingHelper.pdfAnchorSlotID(
            forPage: pendingAnchorTarget ?? currentPage,
            pageCount: model.pageCount,
            layoutMode: layoutMode,
            useTwoPageSpread: useTwoPageSpread
        )
        pendingAnchorTarget = targetID
        scrolledPageID = targetID
        model.prefetchAround(page: targetID, options: processingOptions(), includeSpread: useTwoPageSpread)

        anchorTask?.cancel()
        anchorTask = Task { @MainActor in
            let delaysMs: [UInt64] = [0, 50, 120, 220, 340]
            for (pass, delayMs) in delaysMs.enumerated() {
                if delayMs > 0 {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                }
                guard !Task.isCancelled else { return }

                if scrolledPageID != targetID || pass == 0 {
                    scrollProxy.scrollTo(targetID, anchor: layoutMode == .singleSwipe ? .center : .top)
                    scrolledPageID = targetID
                } else if pass >= 2 {
                    // LazyVStack has remained stably anchored on targetID across layout passes
                    break
                }
            }
            guard !Task.isCancelled else { return }
            pendingAnchorTarget = nil
            didInitialScroll = true
        }
    }
}

@MainActor
private final class PDFiumViewModel: ObservableObject {
    @Published var isLoading: Bool = true
    @Published var loadErrorMessage: String?
    @Published var pageCount: Int = 0
    @Published var outline: [PDFOutlineNode] = []
    @Published var trimmedAspectRatios: [Int: CGFloat] = [:]

    var trackedPageNumber: Int = 1
    var trackedLiveText: (page: Int, text: String)? = nil
    var currentProcessingOptions = PDFScanProcessingOptions(
        enhanceContrast: false,
        trimMargins: false,
        maxPixelDimension: PDFiumDocumentHandle.defaultMaxPixelDimension
    )

    private var pageSizes: [CGSize] = []
    private let engine = PDFiumDocumentHandle()

    func loadDocument(url: URL) async {
        isLoading = true
        loadErrorMessage = nil
        trimmedAspectRatios = [:]
        do {
            let result = try await engine.open(url: url)
            self.pageCount = result.pageCount
            self.pageSizes = result.pageSizes
            self.outline = result.outline
            self.isLoading = false
        } catch {
            self.loadErrorMessage = "PDFium could not open \"\(url.lastPathComponent)\": \(error.localizedDescription)"
            self.isLoading = false
        }
    }

    func aspectRatio(forPage pageNumber: Int) -> CGFloat {
        let idx = pageNumber - 1
        guard idx >= 0, idx < pageSizes.count else { return 0.72 }
        let s = pageSizes[idx]
        guard s.height > 0 else { return 0.72 }
        return s.width / s.height
    }

    func effectiveAspectRatio(forPage pageNumber: Int, trimMargins: Bool) -> CGFloat {
        if trimMargins, let trimmed = trimmedAspectRatios[pageNumber] {
            return trimmed
        }
        return aspectRatio(forPage: pageNumber)
    }

    func cachedImage(forPage pageNumber: Int, options: PDFScanProcessingOptions) -> CGImage? {
        engine.cachedImage(forPageOneBased: pageNumber, options: options)
    }

    func renderPage(_ pageNumber: Int, options: PDFScanProcessingOptions) async -> CGImage? {
        let image = await engine.renderPage(oneBasedPage: pageNumber, options: options)
        if options.trimMargins, let image, image.height > 0 {
            let ratio = CGFloat(image.width) / CGFloat(image.height)
            if trimmedAspectRatios[pageNumber] == nil || abs((trimmedAspectRatios[pageNumber] ?? 0) - ratio) > 0.01 {
                trimmedAspectRatios[pageNumber] = ratio
            }
        }
        return image
    }

    func prefetchAround(page: Int, options: PDFScanProcessingOptions, includeSpread: Bool) {
        let offsets = [1, 2, 3, 4, -1, -2]
        let candidates = offsets.map { page + $0 }.filter { $0 >= 1 && $0 <= pageCount }
        for target in candidates where engine.cachedImage(forPageOneBased: target, options: options) == nil {
            Task(priority: .utility) { [weak self] in
                guard let self else { return }
                _ = await self.renderPage(target, options: options)
            }
        }
    }
}

private struct PDFiumSpreadSlotView: View {
    let pages: [Int]
    let baseOptions: PDFScanProcessingOptions
    let theme: ReaderPaperTheme
    @Binding var zoomScale: CGFloat
    let allowsFreePanZoom: Bool
    let isMarkupMode: Bool
    let activeTool: ReaderMarkupTool
    let activeColor: ReaderMarkupColor
    let pencilOnlyDrawing: Bool
    let pageHighlights: [Int: [PDFPageHighlightRect]]
    let pageDrawings: [Int: Data]
    @ObservedObject var model: PDFiumViewModel
    let onHighlightsChanged: (_ pageNumber: Int, _ highlights: [PDFPageHighlightRect]) -> Void
    let onDrawingChanged: (_ pageNumber: Int, _ drawingData: Data?) -> Void
    let onLiveTextSelectionChanged: (_ pageNumber: Int?, _ selectedText: String?) -> Void
    let onToggleChrome: () -> Void
    let onUserInteraction: () -> Void

    @State private var baseImages: [Int: CGImage] = [:]
    @State private var highResImages: [Int: CGImage] = [:]
    @State private var themedUIKitImages: [CGImage] = []
    @State private var didAttemptRender: Bool = false
    @State private var localZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var accumulatedPan: CGSize = .zero
    @State private var macDraftBox: (page: Int, rect: CGRect)? = nil
    @GestureState private var activeMagnification: CGFloat = 1.0

    private var slotKey: String {
        pages.map(String.init).joined(separator: "_")
    }

    private var orderedDisplayImages: [CGImage] {
        pages.compactMap { page in
            highResImages[page] ?? baseImages[page] ?? model.cachedImage(forPage: page, options: baseOptions)
        }
    }

    private var needsHighResUpgrade: Bool {
        max(zoomScale, localZoomScale) >= 1.45
    }

    var body: some View {
        let readyImages = orderedDisplayImages
        ZStack {
            if readyImages.count == pages.count {
                #if canImport(UIKit)
                if allowsFreePanZoom || isMarkupMode {
                    let uiKitImages = theme == .ivory
                        ? readyImages
                        : (themedUIKitImages.count == readyImages.count ? themedUIKitImages : readyImages)
                let payloads: [PDFPageRenderPayload] = pages.enumerated().map { idx, pageNum in
                    PDFPageRenderPayload(
                        pageNumber: pageNum,
                        displayImage: uiKitImages[idx],
                        rawImage: readyImages[idx],
                        renderSignature: baseOptions.cacheSuffix,
                        highlights: pageHighlights[pageNum] ?? [],
                        drawingData: pageDrawings[pageNum]
                    )
                }
                ZoomablePDFPageContainer(
                    pageKey: slotKey,
                    payloads: payloads,
                    theme: theme,
                    requestedZoomScale: zoomScale,
                    isMarkupMode: isMarkupMode,
                    activeTool: activeTool,
                    activeColor: activeColor,
                    pencilOnlyDrawing: pencilOnlyDrawing,
                    onZoomChanged: { newZoom in
                        localZoomScale = newZoom
                        if abs(zoomScale - newZoom) > 0.04 {
                            zoomScale = newZoom
                        }
                    },
                    onHighlightsChanged: onHighlightsChanged,
                    onDrawingChanged: onDrawingChanged,
                    onLiveTextSelectionChanged: onLiveTextSelectionChanged,
                    onToggleChrome: onToggleChrome,
                    onUserInteraction: onUserInteraction
                )
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    uiKitLightweightContinuousTile(images: readyImages)
                }
                #elseif canImport(AppKit)
                macSpreadTileContent(images: readyImages)
                #endif
            } else {
                loadingOrErrorPlaceholder
            }
        }
        .task(id: "\(slotKey)_\(baseOptions.cacheSuffix)") {
            await loadBaseImages()
        }
        .task(id: "\(slotKey)_\(baseOptions.cacheSuffix)_\(needsHighResUpgrade)") {
            if needsHighResUpgrade {
                await loadHighResImages()
            }
        }
        #if canImport(UIKit)
        .task(id: "\(slotKey)_\(baseOptions.cacheSuffix)_\(theme.rawValue)_\(highResImages.count)_\(baseImages.count)_\(allowsFreePanZoom || isMarkupMode)") {
            guard allowsFreePanZoom || isMarkupMode else { return }
            await refreshThemedUIKitImages()
        }
        #endif
    }

    #if canImport(UIKit)
    /// Lightweight GPU-composited card for smooth 60/120fps continuous scrolling without nested
    /// `UIScrollView`s or background VisionKit OCR per scrolling tile.
    @ViewBuilder
    private func uiKitLightweightContinuousTile(images: [CGImage]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(images.enumerated()), id: \.offset) { idx, cgImage in
                let pageNum = pages[min(idx, pages.count - 1)]
                let aspect = CGFloat(cgImage.width) / CGFloat(max(1, cgImage.height))
                Image(uiImage: UIImage(cgImage: cgImage))
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .modifier(PDFiumPageThemeModifier(theme: theme))
                    .overlay {
                        GeometryReader { pageGeo in
                            ZStack(alignment: .topLeading) {
                                ForEach(pageHighlights[pageNum] ?? []) { rect in
                                    let c = ReaderMarkupColor.fromHex(rect.colorHex).rgbComponents
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(Color(red: c.r, green: c.g, blue: c.b).opacity(0.36))
                                        .frame(
                                            width: rect.width * pageGeo.size.width,
                                            height: rect.height * pageGeo.size.height
                                        )
                                        .offset(
                                            x: rect.x * pageGeo.size.width,
                                            y: rect.y * pageGeo.size.height
                                        )
                                }

                                if let drawingData = pageDrawings[pageNum],
                                   let canonical = try? PKDrawing(data: drawingData),
                                   !canonical.strokes.isEmpty,
                                   pageGeo.size.width > 1,
                                   pageGeo.size.height > 1 {
                                    let scale = pageGeo.size.width / 1000.0
                                    let scaled = canonical.transformed(using: CGAffineTransform(scaleX: scale, y: scale))
                                    Image(uiImage: scaled.image(from: CGRect(origin: .zero, size: pageGeo.size), scale: 2.0))
                                        .resizable()
                                        .allowsHitTesting(false)
                                }
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.black.opacity(theme.isDark ? 0.28 : 0.08), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.36 : 0.10), radius: 6, y: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onUserInteraction()
            onToggleChrome()
        }
    }
    #endif

    #if canImport(AppKit)
    @ViewBuilder
    private func macSpreadTileContent(images: [CGImage]) -> some View {
        let effectiveScale = allowsFreePanZoom ? min(3.0, max(1.0, zoomScale * activeMagnification)) : 1.0

        HStack(spacing: 8) {
            ForEach(Array(images.enumerated()), id: \.offset) { idx, cgImage in
                let pageNum = pages[min(idx, pages.count - 1)]
                let aspect = CGFloat(cgImage.width) / CGFloat(max(1, cgImage.height))
                Image(nsImage: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .modifier(PDFiumPageThemeModifier(theme: theme))
                    .overlay {
                        GeometryReader { pageGeo in
                            ZStack(alignment: .topLeading) {
                                ForEach(pageHighlights[pageNum] ?? []) { rect in
                                    let c = ReaderMarkupColor.fromHex(rect.colorHex).rgbComponents
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(Color(red: c.r, green: c.g, blue: c.b).opacity(0.36))
                                        .frame(
                                            width: rect.width * pageGeo.size.width,
                                            height: rect.height * pageGeo.size.height
                                        )
                                        .offset(
                                            x: rect.x * pageGeo.size.width,
                                            y: rect.y * pageGeo.size.height
                                        )
                                }

                                if let draft = macDraftBox, draft.page == pageNum {
                                    let c = activeColor.rgbComponents
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(Color(red: c.r, green: c.g, blue: c.b).opacity(0.36))
                                        .frame(width: draft.rect.width, height: draft.rect.height)
                                        .offset(x: draft.rect.minX, y: draft.rect.minY)
                                }

                                if isMarkupMode && (activeTool == .highlighter || activeTool == .highlightBand || activeTool == .pen) {
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .gesture(
                                            DragGesture(minimumDistance: 4)
                                                .onChanged { value in
                                                    let x1 = max(0, min(pageGeo.size.width, value.startLocation.x))
                                                    let x2 = max(0, min(pageGeo.size.width, value.location.x))
                                                    let y1 = max(0, min(pageGeo.size.height, value.startLocation.y))
                                                    let y2 = max(0, min(pageGeo.size.height, value.location.y))
                                                    let r = CGRect(
                                                        x: min(x1, x2),
                                                        y: min(y1, y2),
                                                        width: max(8, abs(x2 - x1)),
                                                        height: max(8, abs(y2 - y1))
                                                    )
                                                    macDraftBox = (pageNum, r)
                                                    onUserInteraction()
                                                }
                                                .onEnded { value in
                                                    defer { macDraftBox = nil }
                                                    guard pageGeo.size.width > 1, pageGeo.size.height > 1 else { return }
                                                    let x1 = max(0, min(pageGeo.size.width, value.startLocation.x))
                                                    let x2 = max(0, min(pageGeo.size.width, value.location.x))
                                                    let y1 = max(0, min(pageGeo.size.height, value.startLocation.y))
                                                    let y2 = max(0, min(pageGeo.size.height, value.location.y))
                                                    let w = abs(x2 - x1)
                                                    let h = abs(y2 - y1)
                                                    guard w >= 10, h >= 8 else { return }
                                                    let newRect = PDFPageHighlightRect(
                                                        x: Double(min(x1, x2) / pageGeo.size.width),
                                                        y: Double(min(y1, y2) / pageGeo.size.height),
                                                        width: Double(w / pageGeo.size.width),
                                                        height: Double(h / pageGeo.size.height),
                                                        colorHex: activeColor.rawValue
                                                    )
                                                    var updated = pageHighlights[pageNum] ?? []
                                                    updated.append(newRect)
                                                    onHighlightsChanged(pageNum, updated)
                                                    onUserInteraction()
                                                }
                                        )
                                } else if isMarkupMode && activeTool == .eraser {
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture { location in
                                            guard pageGeo.size.width > 1, pageGeo.size.height > 1 else { return }
                                            let normPt = CGPoint(
                                                x: location.x / pageGeo.size.width,
                                                y: location.y / pageGeo.size.height
                                            )
                                            var updated = pageHighlights[pageNum] ?? []
                                            let before = updated.count
                                            updated.removeAll { $0.normalizedCGRect.contains(normPt) }
                                            if updated.count != before {
                                                onHighlightsChanged(pageNum, updated)
                                            }
                                            onUserInteraction()
                                        }
                                }
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.black.opacity(theme.isDark ? 0.28 : 0.08), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.36 : 0.12), radius: 7, y: 3)
                    .accessibilityLabel("Page \(pageNum)")
            }
        }
        .scaleEffect(effectiveScale)
        .offset(x: panOffset.width, y: panOffset.height)
        .simultaneousGesture(
            MagnifyGesture()
                .updating($activeMagnification) { value, state, _ in
                    state = value.magnification
                }
                .onEnded { value in
                    let updated = min(3.0, max(1.0, zoomScale * value.magnification))
                    zoomScale = updated < 1.06 ? 1.0 : updated
                    if zoomScale <= 1.02 {
                        panOffset = .zero
                        accumulatedPan = .zero
                    }
                    onUserInteraction()
                }
        )
        .gesture(
            allowsFreePanZoom && zoomScale > 1.02
            ? DragGesture()
                .onChanged { value in
                    panOffset = CGSize(
                        width: accumulatedPan.width + value.translation.width,
                        height: accumulatedPan.height + value.translation.height
                    )
                }
                .onEnded { _ in
                    accumulatedPan = panOffset
                    onUserInteraction()
                }
            : nil
        )
        .onTapGesture(count: 2) {
            withAnimation(BookStrideMotion.snappy) {
                if zoomScale > 1.1 {
                    zoomScale = 1.0
                    panOffset = .zero
                    accumulatedPan = .zero
                } else {
                    zoomScale = 1.75
                }
            }
            onUserInteraction()
        }
        .onTapGesture {
            onUserInteraction()
            onToggleChrome()
        }
        .onChange(of: zoomScale) { _, newZoom in
            if newZoom <= 1.02 {
                panOffset = .zero
                accumulatedPan = .zero
            }
        }
    }
    #endif

    private var loadingOrErrorPlaceholder: some View {
        let ratio = model.effectiveAspectRatio(forPage: pages[0], trimMargins: baseOptions.trimMargins)
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(theme.isDark ? Color(white: 0.15) : Color.white)
            .aspectRatio(pages.count == 2 ? ratio * 2.0 : ratio, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.black.opacity(theme.isDark ? 0.25 : 0.07), lineWidth: 1)
            )
            .overlay {
                VStack(spacing: 8) {
                    if didAttemptRender {
                        Image(systemName: "doc.text.image")
                            .font(.title2)
                            .foregroundColor(BookStrideTheme.mutedSlate)
                        Text(pages.count == 2 ? "Could not render Pages \(pages[0])–\(pages[1])" : "Could not render Page \(pages[0])")
                            .font(.caption)
                            .foregroundColor(BookStrideTheme.mutedSlate)
                    } else {
                        ProgressView()
                        Text(pages.count == 2 ? "Pages \(pages[0])–\(pages[1])" : "Page \(pages[0])")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(BookStrideTheme.mutedSlate)
                    }
                }
            }
            .onTapGesture {
                onUserInteraction()
                onToggleChrome()
            }
    }

    private func loadBaseImages() async {
        didAttemptRender = false
        var updated: [Int: CGImage] = [:]
        for page in pages {
            if let cached = model.cachedImage(forPage: page, options: baseOptions) {
                updated[page] = cached
            } else if let rendered = await model.renderPage(page, options: baseOptions) {
                updated[page] = rendered
            }
        }
        baseImages = updated
        highResImages = [:]
        didAttemptRender = true
    }

    private func loadHighResImages() async {
        let hiOptions = PDFScanProcessingOptions(
            enhanceContrast: baseOptions.enhanceContrast,
            trimMargins: baseOptions.trimMargins,
            maxPixelDimension: PDFiumDocumentHandle.highResMaxPixelDimension
        )
        var upgraded: [Int: CGImage] = highResImages
        for page in pages {
            if upgraded[page] != nil { continue }
            if let cached = model.cachedImage(forPage: page, options: hiOptions) {
                upgraded[page] = cached
            } else if let rendered = await model.renderPage(page, options: hiOptions) {
                upgraded[page] = rendered
            }
        }
        highResImages = upgraded
    }

    #if canImport(UIKit)
    private func refreshThemedUIKitImages() async {
        let sources = orderedDisplayImages
        guard sources.count == pages.count else { return }
        if theme == .ivory {
            themedUIKitImages = sources
            return
        }
        let selectedTheme = theme
        let styled = await Task.detached(priority: .userInitiated) {
            sources.map { PDFScanImageProcessor.themedCGImage($0, theme: selectedTheme) }
        }.value
        themedUIKitImages = styled
    }
    #endif
}

#if os(macOS)
private struct MacHorizontalSwipePageTurnOverlay: NSViewRepresentable {
    let isEnabled: Bool
    let onStepSpread: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isEnabled: isEnabled, onStepSpread: onStepSpread)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.hostView = view
        context.coordinator.installMonitorIfNeeded()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onStepSpread = onStepSpread
        context.coordinator.hostView = nsView
    }

    @MainActor
    final class Coordinator {
        var isEnabled: Bool
        var onStepSpread: (Int) -> Void
        weak var hostView: NSView?
        private var monitor: Any?
        private var lastTurnTime: Date = .distantPast

        init(isEnabled: Bool, onStepSpread: @escaping (Int) -> Void) {
            self.isEnabled = isEnabled
            self.onStepSpread = onStepSpread
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self,
                      self.isEnabled,
                      let hostView = self.hostView,
                      let window = hostView.window,
                      event.window === window,
                      window.isKeyWindow,
                      window.sheets.isEmpty else {
                    return event
                }

                // Only trigger page turns if there is no active momentum coasting and cursor is inside the reader view
                let locInView = hostView.convert(event.locationInWindow, from: nil)
                guard hostView.bounds.contains(locInView) else {
                    return event
                }
                guard event.momentumPhase.isEmpty else {
                    return nil
                }

                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                // Swipe Pages mode uses horizontal two-finger swipes only (no vertical scrolling).
                guard abs(dx) > abs(dy), abs(dx) >= 6 else {
                    return event
                }

                let now = Date()
                if now.timeIntervalSince(self.lastTurnTime) >= 0.26 {
                    self.lastTurnTime = now
                    // Negative deltaX = horizontal swipe left -> next page/spread.
                    let step = dx < 0 ? 1 : -1
                    self.onStepSpread(step)
                }
                return nil
            }
        }
    }
}
#endif

private struct PDFiumPageThemeModifier: ViewModifier {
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
                .contrast(0.92)
                .brightness(0.05)
        }
    }
}

#if os(iOS)
private struct PDFiumPagedSlotProps: Equatable {
    let topInset: CGFloat
    let bottomInset: CGFloat
    let baseOptions: PDFScanProcessingOptions
    let theme: ReaderPaperTheme
    let zoomScaleRounded: Int
    let isMarkupMode: Bool
    let activeTool: ReaderMarkupTool
    let activeColor: ReaderMarkupColor
    let pencilOnlyDrawing: Bool
    let pageHighlights: [Int: [PDFPageHighlightRect]]
    let pageDrawings: [Int: Data]

    init(
        topInset: CGFloat,
        bottomInset: CGFloat,
        baseOptions: PDFScanProcessingOptions,
        theme: ReaderPaperTheme,
        zoomScale: CGFloat,
        isMarkupMode: Bool,
        activeTool: ReaderMarkupTool,
        activeColor: ReaderMarkupColor,
        pencilOnlyDrawing: Bool,
        pages: [Int],
        allHighlights: [Int: [PDFPageHighlightRect]],
        allDrawings: [Int: Data]
    ) {
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.baseOptions = baseOptions
        self.theme = theme
        self.zoomScaleRounded = Int((zoomScale * 200).rounded())
        self.isMarkupMode = isMarkupMode
        self.activeTool = activeTool
        self.activeColor = activeColor
        self.pencilOnlyDrawing = pencilOnlyDrawing
        var filteredHighlights: [Int: [PDFPageHighlightRect]] = [:]
        var filteredDrawings: [Int: Data] = [:]
        for page in pages {
            if let h = allHighlights[page] {
                filteredHighlights[page] = h
            }
            if let d = allDrawings[page] {
                filteredDrawings[page] = d
            }
        }
        self.pageHighlights = filteredHighlights
        self.pageDrawings = filteredDrawings
    }
}

private final class PDFiumSpreadHostingController: UIHostingController<AnyView> {
    let slotID: Int
    let pages: [Int]
    var appliedProps: PDFiumPagedSlotProps

    init(slotID: Int, pages: [Int], appliedProps: PDFiumPagedSlotProps, rootView: AnyView) {
        self.slotID = slotID
        self.pages = pages
        self.appliedProps = appliedProps
        super.init(rootView: rootView)
        view.backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Deterministic `UIPageViewController` pager for Swipe Pages on iOS/iPadOS.
/// Unlike SwiftUI `TabView(.page)`, toggling two-page spread or changing layouts
/// updates its spread list cleanly without ever resetting `selection` back to Page 1.
private struct PDFiumPageControllerRepresentable: UIViewControllerRepresentable {
    let documentURL: URL
    let spreads: [[Int]]
    let anchorSlotID: Int
    let topInset: CGFloat
    let bottomInset: CGFloat
    let baseOptions: PDFScanProcessingOptions
    let theme: ReaderPaperTheme
    let zoomScale: CGFloat
    let isMarkupMode: Bool
    let activeTool: ReaderMarkupTool
    let activeColor: ReaderMarkupColor
    let pencilOnlyDrawing: Bool
    let pageHighlights: [Int: [PDFPageHighlightRect]]
    let pageDrawings: [Int: Data]
    let model: PDFiumViewModel
    let onZoomScaleChanged: (CGFloat) -> Void
    let onSlotSelected: (Int) -> Void
    let onHighlightsChanged: (_ pageNumber: Int, _ highlights: [PDFPageHighlightRect]) -> Void
    let onDrawingChanged: (_ pageNumber: Int, _ drawingData: Data?) -> Void
    let onLiveTextSelectionChanged: (_ pageNumber: Int?, _ selectedText: String?) -> Void
    let onToggleChrome: () -> Void
    let onUserInteraction: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pageVC = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal,
            options: [.interPageSpacing: 18]
        )
        pageVC.view.backgroundColor = .clear
        pageVC.dataSource = context.coordinator
        pageVC.delegate = context.coordinator

        let initialVC = context.coordinator.makeController(forSlotID: anchorSlotID)
        pageVC.setViewControllers([initialVC], direction: .forward, animated: false)
        context.coordinator.configureInternalScrollView(on: pageVC, allowSwipe: shouldAllowSwipe)
        return pageVC
    }

    func updateUIViewController(_ pageVC: UIPageViewController, context: Context) {
        let coord = context.coordinator
        let previousDocURL = coord.parent.documentURL
        let previousSpreads = coord.parent.spreads
        coord.parent = self

        coord.configureInternalScrollView(on: pageVC, allowSwipe: shouldAllowSwipe)

        let structureChanged = (previousDocURL != documentURL || previousSpreads != spreads)
        coord.currentAnchorSlotID = anchorSlotID

        let visibleVC = pageVC.viewControllers?.first as? PDFiumSpreadHostingController
        if structureChanged || visibleVC?.slotID != anchorSlotID {
            let direction: UIPageViewController.NavigationDirection = (visibleVC?.slotID ?? anchorSlotID) <= anchorSlotID
                ? .forward
                : .reverse
            if structureChanged {
                // Flush UIPageViewController's cached neighbor controllers so stale single-page/spread groupings cannot linger.
                pageVC.dataSource = nil
                pageVC.dataSource = coord
            }
            let targetVC = coord.makeController(forSlotID: anchorSlotID)
            coord.isProgrammaticallySettingPage = true
            pageVC.setViewControllers([targetVC], direction: direction, animated: false)
            coord.isProgrammaticallySettingPage = false
        } else if let visibleVC {
            coord.syncPropsIfNeeded(on: visibleVC)
        }
    }

    private var shouldAllowSwipe: Bool {
        !isMarkupMode && zoomScale <= 1.02 && spreads.count > 1
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PDFiumPageControllerRepresentable
        var currentAnchorSlotID: Int
        var isProgrammaticallySettingPage = false

        init(_ parent: PDFiumPageControllerRepresentable) {
            self.parent = parent
            self.currentAnchorSlotID = parent.anchorSlotID
            super.init()
        }

        func configureInternalScrollView(on pageVC: UIPageViewController, allowSwipe: Bool) {
            guard let scrollView = pageVC.view.subviews.compactMap({ $0 as? UIScrollView }).first else {
                return
            }
            if scrollView.isScrollEnabled != allowSwipe {
                scrollView.isScrollEnabled = allowSwipe
            }
            scrollView.scrollsToTop = false
            scrollView.alwaysBounceVertical = false
            scrollView.showsVerticalScrollIndicator = false
            scrollView.showsHorizontalScrollIndicator = false
        }

        private func currentProps(for pages: [Int]) -> PDFiumPagedSlotProps {
            PDFiumPagedSlotProps(
                topInset: parent.topInset,
                bottomInset: parent.bottomInset,
                baseOptions: parent.baseOptions,
                theme: parent.theme,
                zoomScale: parent.zoomScale,
                isMarkupMode: parent.isMarkupMode,
                activeTool: parent.activeTool,
                activeColor: parent.activeColor,
                pencilOnlyDrawing: parent.pencilOnlyDrawing,
                pages: pages,
                allHighlights: parent.pageHighlights,
                allDrawings: parent.pageDrawings
            )
        }

        private func buildRootView(for pages: [Int]) -> AnyView {
            let snap = parent
            let zoomBinding = Binding<CGFloat>(
                get: { [weak self] in self?.parent.zoomScale ?? snap.zoomScale },
                set: { [weak self] newValue in (self?.parent ?? snap).onZoomScaleChanged(newValue) }
            )
            return AnyView(
                PDFiumSpreadSlotView(
                    pages: pages,
                    baseOptions: snap.baseOptions,
                    theme: snap.theme,
                    zoomScale: zoomBinding,
                    allowsFreePanZoom: true,
                    isMarkupMode: snap.isMarkupMode,
                    activeTool: snap.activeTool,
                    activeColor: snap.activeColor,
                    pencilOnlyDrawing: snap.pencilOnlyDrawing,
                    pageHighlights: snap.pageHighlights,
                    pageDrawings: snap.pageDrawings,
                    model: snap.model,
                    onHighlightsChanged: snap.onHighlightsChanged,
                    onDrawingChanged: snap.onDrawingChanged,
                    onLiveTextSelectionChanged: snap.onLiveTextSelectionChanged,
                    onToggleChrome: snap.onToggleChrome,
                    onUserInteraction: snap.onUserInteraction
                )
                .padding(.top, snap.topInset)
                .padding(.bottom, snap.bottomInset)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(BookStrideMotion.snappy, value: snap.topInset)
            )
        }

        func syncPropsIfNeeded(on controller: PDFiumSpreadHostingController) {
            let nextProps = currentProps(for: controller.pages)
            guard controller.appliedProps != nextProps else { return }
            controller.appliedProps = nextProps
            controller.rootView = buildRootView(for: controller.pages)
        }

        func makeController(forSlotID slotID: Int) -> PDFiumSpreadHostingController {
            let spreadPages = parent.spreads.first(where: { $0.first == slotID }) ?? parent.spreads.first ?? [1]
            let resolvedSlot = spreadPages[0]
            let props = currentProps(for: spreadPages)
            return PDFiumSpreadHostingController(
                slotID: resolvedSlot,
                pages: spreadPages,
                appliedProps: props,
                rootView: buildRootView(for: spreadPages)
            )
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let hosting = viewController as? PDFiumSpreadHostingController,
                  let idx = parent.spreads.firstIndex(where: { $0.first == hosting.slotID }),
                  idx > 0 else {
                return nil
            }
            return makeController(forSlotID: parent.spreads[idx - 1][0])
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let hosting = viewController as? PDFiumSpreadHostingController,
                  let idx = parent.spreads.firstIndex(where: { $0.first == hosting.slotID }),
                  idx + 1 < parent.spreads.count else {
                return nil
            }
            return makeController(forSlotID: parent.spreads[idx + 1][0])
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed,
                  !isProgrammaticallySettingPage,
                  let hosting = pageViewController.viewControllers?.first as? PDFiumSpreadHostingController else {
                return
            }
            currentAnchorSlotID = hosting.slotID
            parent.onSlotSelected(hosting.slotID)
        }
    }
}

private struct DisableAncestorScrollToTopView: UIViewRepresentable {
    func makeUIView(context: Context) -> IntrospectView {
        IntrospectView()
    }

    func updateUIView(_ uiView: IntrospectView, context: Context) {
        uiView.disableAncestorScrollToTop()
    }

    final class IntrospectView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            disableAncestorScrollToTop()
        }

        func disableAncestorScrollToTop() {
            var current: UIView? = superview
            var depth = 0
            while let view = current, depth < 6 {
                if let scrollView = view as? UIScrollView, scrollView.scrollsToTop {
                    scrollView.scrollsToTop = false
                }
                current = view.superview
                depth += 1
            }
        }
    }
}
#endif

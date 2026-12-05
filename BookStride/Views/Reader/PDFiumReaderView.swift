import SwiftUI
import CoreGraphics
import PDFiumBridge

// MARK: - PDFium Thread-Safe Engine

private enum PDFiumLibraryInitializer {
    static let ensureInitialized: Void = {
        FPDF_InitLibrary()
    }()
}

private final class PDFiumDocumentHandle: @unchecked Sendable {
    private let renderQueue = DispatchQueue(label: "com.bookstride.pdfium.render", qos: .userInitiated)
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
        pageCache.countLimit = 14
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
                                    scrollProxy: scrollProxy,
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
                            let target = min(max(1, request.page), model.pageCount)
                            let scrollID = useTwoPageSpread
                                ? ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: target, pageCount: model.pageCount)
                                : target
                            let anchor: UnitPoint = layoutMode == .singleSwipe ? .center : .top
                            scrollProxy.scrollTo(scrollID, anchor: anchor)
                            scrolledPageID = scrollID
                            model.prefetchAround(page: target, options: processingOptions(), includeSpread: useTwoPageSpread)
                            navigationRequest = nil
                        }
                        .onChange(of: useTwoPageSpread) { _, newSpread in
                            guard model.pageCount > 0 else { return }
                            let anchorID = newSpread
                                ? ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPage, pageCount: model.pageCount)
                                : currentPage
                            DispatchQueue.main.async {
                                scrollProxy.scrollTo(anchorID, anchor: .center)
                                scrolledPageID = anchorID
                            }
                        }
                    }
                }
            }
        }
        .task(id: documentURL) {
            didInitialScroll = false
            await model.loadDocument(url: documentURL)
            if model.pageCount > 0 {
                let target = min(max(1, currentPage), model.pageCount)
                model.trackedPageNumber = target
                model.currentProcessingOptions = processingOptions(highRes: false)
                scrolledPageID = target
                onDocumentLoaded(model.pageCount, model.outline)
                registerSnapshotClosure()
            }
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
        .onChange(of: layoutMode) { _, _ in
            didInitialScroll = false
        }
        .onChange(of: scrolledPageID) { _, newID in
            guard let newID, didInitialScroll, model.pageCount > 0 else { return }
            let clamped = min(max(1, newID), model.pageCount)
            if currentPage != clamped {
                currentPage = clamped
            }
            model.trackedPageNumber = clamped
            onUserInteraction()
            if !isMarkupMode {
                onScrollOrPageTurnInteraction?()
            }
            model.prefetchAround(page: clamped, options: processingOptions(), includeSpread: landscapeSpreadEnabled && layoutMode == .singleSwipe)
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
        scrollProxy: ScrollViewProxy,
        useTwoPageSpread: Bool
    ) -> some View {
        let topInset: CGFloat = isChromeVisible ? 64 : 18
        let bottomInset: CGFloat = isChromeVisible ? 92 : 18
        let baseOptions = processingOptions(highRes: false)
        let spreads: [[Int]] = useTwoPageSpread
            ? ReaderTrackingHelper.pdfTwoPageSpreads(pageCount: model.pageCount)
            : (1...model.pageCount).map { [$0] }

        ZStack {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(spreads, id: \.first!) { spreadPages in
                        let slotID = spreadPages[0]
                        PDFiumSpreadSlotView(
                            pages: spreadPages,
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
                        .padding(.top, topInset)
                        .padding(.bottom, bottomInset)
                        .padding(.horizontal, 18)
                        .frame(width: max(1, geo.size.width), height: max(1, geo.size.height))
                        .id(slotID)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollDisabled(isMarkupMode)
            .scrollPosition(id: $scrolledPageID)
            .onAppear {
                anchorInitialPageIfNeeded(scrollProxy: scrollProxy, useTwoPageSpread: useTwoPageSpread)
            }
            .animation(BookStrideMotion.snappy, value: isChromeVisible)

            #if os(macOS)
            if model.pageCount > 1 && !isMarkupMode {
                HStack {
                    if currentPage > 1 {
                        macPageArrowButton(systemName: "chevron.left") {
                            stepSpread(by: -1, useTwoPageSpread: useTwoPageSpread, scrollProxy: scrollProxy)
                        }
                    }
                    Spacer()
                    let lastPageInView = useTwoPageSpread
                        ? (ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPage, pageCount: model.pageCount) == 1
                            ? 1
                            : min(model.pageCount, ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: currentPage, pageCount: model.pageCount) + 1))
                        : currentPage
                    if lastPageInView < model.pageCount {
                        macPageArrowButton(systemName: "chevron.right") {
                            stepSpread(by: 1, useTwoPageSpread: useTwoPageSpread, scrollProxy: scrollProxy)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            #endif
        }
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
            .padding(.top, isChromeVisible ? 70 : 22)
            .padding(.bottom, isChromeVisible ? 98 : 26)
            .animation(BookStrideMotion.snappy, value: isChromeVisible)
        }
        .scrollDisabled(isMarkupMode)
        .scrollPosition(id: $scrolledPageID)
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

    private func stepSpread(by delta: Int, useTwoPageSpread: Bool, scrollProxy: ScrollViewProxy) {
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
        withAnimation(BookStrideMotion.snappy) {
            scrollProxy.scrollTo(target, anchor: .center)
            scrolledPageID = target
        }
        currentPage = target
        model.prefetchAround(page: target, options: processingOptions(), includeSpread: useTwoPageSpread)
    }
    #endif

    private func anchorInitialPageIfNeeded(scrollProxy: ScrollViewProxy, useTwoPageSpread: Bool) {
        guard !didInitialScroll, model.pageCount > 0 else { return }
        let clamped = min(max(1, currentPage), model.pageCount)
        let targetID = useTwoPageSpread
            ? ReaderTrackingHelper.pdfSpreadRepresentativePage(forPage: clamped, pageCount: model.pageCount)
            : clamped
        DispatchQueue.main.async {
            scrollProxy.scrollTo(targetID, anchor: layoutMode == .singleSwipe ? .center : .top)
            scrolledPageID = targetID
            model.prefetchAround(page: targetID, options: processingOptions(), includeSpread: useTwoPageSpread)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                didInitialScroll = true
            }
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
        let offsets = includeSpread ? [1, 2, 3, -1, -2] : [1, -1]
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
                let uiKitImages = themedUIKitImages.count == readyImages.count ? themedUIKitImages : readyImages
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
        .task(id: "\(slotKey)_\(baseOptions.cacheSuffix)_\(theme.rawValue)_\(highResImages.count)_\(baseImages.count)") {
            await refreshThemedUIKitImages()
        }
        #endif
    }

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

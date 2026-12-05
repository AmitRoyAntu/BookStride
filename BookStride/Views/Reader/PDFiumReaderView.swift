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
    private let pageCache = NSCache<NSNumber, CGImage>()
    private var rawDocument: FPDF_DOCUMENT?
    private(set) var pageCount: Int = 0
    private(set) var pageSizes: [CGSize] = []
    private(set) var outlineNodes: [PDFOutlineNode] = []

    init() {
        _ = PDFiumLibraryInitializer.ensureInitialized
        pageCache.countLimit = 10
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

    func cachedImage(forPageOneBased pageNumber: Int) -> CGImage? {
        pageCache.object(forKey: NSNumber(value: pageNumber))
    }

    #if os(macOS)
    static let defaultMaxPixelDimension = 2200
    #else
    static let defaultMaxPixelDimension = 1800
    #endif

    func renderPage(oneBasedPage pageNumber: Int, maxPixelDimension: Int = PDFiumDocumentHandle.defaultMaxPixelDimension) async -> CGImage? {
        if let cached = pageCache.object(forKey: NSNumber(value: pageNumber)) {
            return cached
        }
        return await withCheckedContinuation { continuation in
            renderQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                if let cached = self.pageCache.object(forKey: NSNumber(value: pageNumber)) {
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
                let scale = CGFloat(maxPixelDimension) / longestSide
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

                if let image = cgContext.makeImage() {
                    self.pageCache.setObject(image, forKey: NSNumber(value: pageNumber))
                    continuation.resume(returning: image)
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
    let onDocumentLoaded: (_ pageCount: Int, _ outline: [PDFOutlineNode]) -> Void
    let onUserInteraction: () -> Void
    let onToggleChrome: () -> Void

    @StateObject private var model = PDFiumViewModel()
    @State private var scrolledPageID: Int?
    @State private var didInitialScroll: Bool = false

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
                    ScrollViewReader { scrollProxy in
                        Group {
                            if layoutMode == .singleSwipe {
                                horizontalPagedReader(geo: geo, scrollProxy: scrollProxy)
                            } else {
                                verticalContinuousReader(geo: geo, scrollProxy: scrollProxy)
                            }
                        }
                        .onChange(of: navigationRequest) { _, request in
                            guard let request, model.pageCount > 0 else { return }
                            let target = min(max(1, request.page), model.pageCount)
                            let anchor: UnitPoint = layoutMode == .singleSwipe ? .center : .top
                            scrollProxy.scrollTo(target, anchor: anchor)
                            scrolledPageID = target
                            model.prefetchAround(page: target)
                            navigationRequest = nil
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
                scrolledPageID = target
                onDocumentLoaded(model.pageCount, model.outline)
            }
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
            onUserInteraction()
            model.prefetchAround(page: clamped)
        }
    }

    @ViewBuilder
    private func horizontalPagedReader(geo: GeometryProxy, scrollProxy: ScrollViewProxy) -> some View {
        let topInset: CGFloat = isChromeVisible ? 64 : 18
        let bottomInset: CGFloat = isChromeVisible ? 92 : 18

        ZStack {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(1...model.pageCount, id: \.self) { pageNumber in
                        PDFiumPageTileView(
                            pageNumber: pageNumber,
                            aspectRatio: model.aspectRatio(forPage: pageNumber),
                            theme: theme,
                            zoomScale: $zoomScale,
                            allowsFreePanZoom: true,
                            model: model,
                            onToggleChrome: onToggleChrome,
                            onUserInteraction: onUserInteraction
                        )
                        .padding(.top, topInset)
                        .padding(.bottom, bottomInset)
                        .padding(.horizontal, 18)
                        .frame(width: max(1, geo.size.width), height: max(1, geo.size.height))
                        .id(pageNumber)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $scrolledPageID)
            .onAppear {
                anchorInitialPageIfNeeded(scrollProxy: scrollProxy)
            }
            .animation(BookStrideMotion.snappy, value: isChromeVisible)

            #if os(macOS)
            if model.pageCount > 1 {
                HStack {
                    if currentPage > 1 {
                        macPageArrowButton(systemName: "chevron.left") {
                            stepPage(by: -1, scrollProxy: scrollProxy)
                        }
                    }
                    Spacer()
                    if currentPage < model.pageCount {
                        macPageArrowButton(systemName: "chevron.right") {
                            stepPage(by: 1, scrollProxy: scrollProxy)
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
            return max(320, min(geo.size.width - 56, 740))
            #else
            return max(260, min(geo.size.width - 24, 860))
            #endif
        }()
        let zoomedWidth = min(max(geo.size.width - 20, baseWidth), baseWidth * zoomScale)

        ScrollView(.vertical) {
            LazyVStack(spacing: 16) {
                ForEach(1...model.pageCount, id: \.self) { pageNumber in
                    let ratio = model.aspectRatio(forPage: pageNumber)
                    let targetHeight = zoomedWidth / max(0.3, ratio)
                    PDFiumPageTileView(
                        pageNumber: pageNumber,
                        aspectRatio: ratio,
                        theme: theme,
                        zoomScale: $zoomScale,
                        allowsFreePanZoom: false,
                        model: model,
                        onToggleChrome: onToggleChrome,
                        onUserInteraction: onUserInteraction
                    )
                    .frame(width: zoomedWidth, height: targetHeight)
                    .id(pageNumber)
                }
            }
            .scrollTargetLayout()
            .frame(maxWidth: .infinity)
            .padding(.top, isChromeVisible ? 70 : 22)
            .padding(.bottom, isChromeVisible ? 98 : 26)
            .animation(BookStrideMotion.snappy, value: isChromeVisible)
        }
        .scrollPosition(id: $scrolledPageID)
        .onAppear {
            anchorInitialPageIfNeeded(scrollProxy: scrollProxy)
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

    private func stepPage(by delta: Int, scrollProxy: ScrollViewProxy) {
        let target = min(max(1, currentPage + delta), model.pageCount)
        guard target != currentPage else { return }
        onUserInteraction()
        withAnimation(BookStrideMotion.snappy) {
            scrollProxy.scrollTo(target, anchor: .center)
            scrolledPageID = target
        }
        currentPage = target
        model.prefetchAround(page: target)
    }
    #endif

    private func anchorInitialPageIfNeeded(scrollProxy: ScrollViewProxy) {
        guard !didInitialScroll, model.pageCount > 0 else { return }
        let target = min(max(1, currentPage), model.pageCount)
        DispatchQueue.main.async {
            scrollProxy.scrollTo(target, anchor: layoutMode == .singleSwipe ? .center : .top)
            scrolledPageID = target
            model.prefetchAround(page: target)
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

    private var pageSizes: [CGSize] = []
    private let engine = PDFiumDocumentHandle()

    func loadDocument(url: URL) async {
        isLoading = true
        loadErrorMessage = nil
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

    func cachedImage(forPage pageNumber: Int) -> CGImage? {
        engine.cachedImage(forPageOneBased: pageNumber)
    }

    func renderPage(_ pageNumber: Int) async -> CGImage? {
        await engine.renderPage(oneBasedPage: pageNumber)
    }

    func prefetchAround(page: Int) {
        let candidates = [page + 1, page - 1].filter { $0 >= 1 && $0 <= pageCount }
        for target in candidates where engine.cachedImage(forPageOneBased: target) == nil {
            Task(priority: .utility) { [weak self] in
                guard let self else { return }
                _ = await self.engine.renderPage(oneBasedPage: target)
            }
        }
    }
}

private struct PDFiumPageTileView: View {
    let pageNumber: Int
    let aspectRatio: CGFloat
    let theme: ReaderPaperTheme
    @Binding var zoomScale: CGFloat
    let allowsFreePanZoom: Bool
    @ObservedObject var model: PDFiumViewModel
    let onToggleChrome: () -> Void
    let onUserInteraction: () -> Void

    @State private var renderedImage: CGImage?
    @State private var didAttemptRender: Bool = false
    @State private var panOffset: CGSize = .zero
    @State private var accumulatedPan: CGSize = .zero
    @GestureState private var activeMagnification: CGFloat = 1.0

    var body: some View {
        let effectiveScale = allowsFreePanZoom ? min(3.0, max(1.0, zoomScale * activeMagnification)) : 1.0

        ZStack {
            if let cgImage = renderedImage ?? model.cachedImage(forPage: pageNumber) {
                renderedPlatformImage(cgImage)
                    .resizable()
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .modifier(PDFiumPageThemeModifier(theme: theme))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.black.opacity(theme.isDark ? 0.28 : 0.08), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(theme.isDark ? 0.36 : 0.12), radius: 7, y: 3)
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
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.isDark ? Color(white: 0.15) : Color.white)
                    .aspectRatio(aspectRatio, contentMode: .fit)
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
                                Text("Could not render Page \(pageNumber)")
                                    .font(.caption)
                                    .foregroundColor(BookStrideTheme.mutedSlate)
                            } else {
                                ProgressView()
                                Text("Page \(pageNumber)")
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
        }
        .onChange(of: zoomScale) { _, newZoom in
            if newZoom <= 1.02 {
                panOffset = .zero
                accumulatedPan = .zero
            }
        }
        .task(id: pageNumber) {
            if renderedImage == nil {
                if let cached = model.cachedImage(forPage: pageNumber) {
                    renderedImage = cached
                } else {
                    renderedImage = await model.renderPage(pageNumber)
                }
                didAttemptRender = true
            }
        }
    }

    private func renderedPlatformImage(_ cgImage: CGImage) -> Image {
        #if canImport(UIKit)
        return Image(uiImage: UIImage(cgImage: cgImage))
        #elseif canImport(AppKit)
        return Image(nsImage: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
        #endif
    }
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

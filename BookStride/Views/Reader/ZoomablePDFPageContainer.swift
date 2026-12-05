import SwiftUI
#if canImport(UIKit)
import UIKit
import PencilKit
#if canImport(VisionKit)
import VisionKit
#endif

struct PDFPageRenderPayload {
    let pageNumber: Int
    let displayImage: CGImage
    let rawImage: CGImage
    let renderSignature: String
    let highlights: [PDFPageHighlightRect]
    let drawingData: Data?
}

/// Native iPad/iOS `UIScrollView`-backed container providing Apple Photos-style pinch-to-zoom,
/// exact-point double-tap zoom, VisionKit Live Text selection on scanned pages,
/// normalized non-destructive highlight boxes, and PencilKit ink overlays.
struct ZoomablePDFPageContainer: UIViewRepresentable {
    let pageKey: String
    let payloads: [PDFPageRenderPayload]
    let theme: ReaderPaperTheme
    let requestedZoomScale: CGFloat
    let isMarkupMode: Bool
    let activeTool: ReaderMarkupTool
    let activeColor: ReaderMarkupColor
    let pencilOnlyDrawing: Bool
    let onZoomChanged: (CGFloat) -> Void
    let onHighlightsChanged: (_ pageNumber: Int, _ highlights: [PDFPageHighlightRect]) -> Void
    let onDrawingChanged: (_ pageNumber: Int, _ drawingData: Data?) -> Void
    let onLiveTextSelectionChanged: (_ pageNumber: Int?, _ selectedText: String?) -> Void
    let onToggleChrome: () -> Void
    let onUserInteraction: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onZoomChanged: onZoomChanged,
            onHighlightsChanged: onHighlightsChanged,
            onDrawingChanged: onDrawingChanged,
            onLiveTextSelectionChanged: onLiveTextSelectionChanged,
            onToggleChrome: onToggleChrome,
            onUserInteraction: onUserInteraction
        )
    }

    func makeUIView(context: Context) -> ZoomablePDFScrollView {
        let scrollView = ZoomablePDFScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 3.5
        scrollView.bouncesZoom = true
        scrollView.bounces = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear
        scrollView.isScrollEnabled = false

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = context.coordinator
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleSingleTap(_:))
        )
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.delegate = context.coordinator
        scrollView.addGestureRecognizer(singleTap)

        let boxPan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleHighlightBoxPan(_:))
        )
        boxPan.maximumNumberOfTouches = 1
        boxPan.delegate = context.coordinator
        scrollView.stageView.addGestureRecognizer(boxPan)
        scrollView.highlightBoxPanGesture = boxPan

        context.coordinator.scrollView = scrollView
        scrollView.update(
            pageKey: pageKey,
            payloads: payloads,
            theme: theme,
            isMarkupMode: isMarkupMode,
            activeTool: activeTool,
            activeColor: activeColor,
            pencilOnlyDrawing: pencilOnlyDrawing,
            coordinator: context.coordinator
        )
        return scrollView
    }

    func updateUIView(_ scrollView: ZoomablePDFScrollView, context: Context) {
        context.coordinator.onZoomChanged = onZoomChanged
        context.coordinator.onHighlightsChanged = onHighlightsChanged
        context.coordinator.onDrawingChanged = onDrawingChanged
        context.coordinator.onLiveTextSelectionChanged = onLiveTextSelectionChanged
        context.coordinator.onToggleChrome = onToggleChrome
        context.coordinator.onUserInteraction = onUserInteraction
        context.coordinator.isMarkupMode = isMarkupMode
        context.coordinator.activeTool = activeTool
        context.coordinator.activeColor = activeColor

        let pageChanged = scrollView.currentPageKey != pageKey
        scrollView.update(
            pageKey: pageKey,
            payloads: payloads,
            theme: theme,
            isMarkupMode: isMarkupMode,
            activeTool: activeTool,
            activeColor: activeColor,
            pencilOnlyDrawing: pencilOnlyDrawing,
            coordinator: context.coordinator
        )

        if pageChanged {
            context.coordinator.applyExternalZoomScale(1.0, on: scrollView, animated: false)
        } else if abs(scrollView.zoomScale - requestedZoomScale) > 0.08,
                  !context.coordinator.isUserZooming {
            context.coordinator.applyExternalZoomScale(requestedZoomScale, on: scrollView, animated: true)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate, PKCanvasViewDelegate {
        weak var scrollView: ZoomablePDFScrollView?
        var isUserZooming = false
        var isApplyingDrawingFromModel = false
        private var isApplyingProgrammaticZoom = false

        var isMarkupMode: Bool = false
        var activeTool: ReaderMarkupTool = .highlighter
        var activeColor: ReaderMarkupColor = .sunbeam

        private var activeBoxCardIndex: Int?
        private var activeBoxStartPoint: CGPoint = .zero

        var onZoomChanged: (CGFloat) -> Void
        var onHighlightsChanged: (_ pageNumber: Int, _ highlights: [PDFPageHighlightRect]) -> Void
        var onDrawingChanged: (_ pageNumber: Int, _ drawingData: Data?) -> Void
        var onLiveTextSelectionChanged: (_ pageNumber: Int?, _ selectedText: String?) -> Void
        var onToggleChrome: () -> Void
        var onUserInteraction: () -> Void

        init(
            onZoomChanged: @escaping (CGFloat) -> Void,
            onHighlightsChanged: @escaping (_ pageNumber: Int, _ highlights: [PDFPageHighlightRect]) -> Void,
            onDrawingChanged: @escaping (_ pageNumber: Int, _ drawingData: Data?) -> Void,
            onLiveTextSelectionChanged: @escaping (_ pageNumber: Int?, _ selectedText: String?) -> Void,
            onToggleChrome: @escaping () -> Void,
            onUserInteraction: @escaping () -> Void
        ) {
            self.onZoomChanged = onZoomChanged
            self.onHighlightsChanged = onHighlightsChanged
            self.onDrawingChanged = onDrawingChanged
            self.onLiveTextSelectionChanged = onLiveTextSelectionChanged
            self.onToggleChrome = onToggleChrome
            self.onUserInteraction = onUserInteraction
        }

        // MARK: - UIScrollViewDelegate

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? ZoomablePDFScrollView)?.stageView
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            isUserZooming = true
            scrollView.isScrollEnabled = true
            onUserInteraction()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let pdfScroll = scrollView as? ZoomablePDFScrollView else { return }
            pdfScroll.centerStageView()
            let zoomed = scrollView.zoomScale > 1.02
            scrollView.isScrollEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)
            scrollView.panGestureRecognizer.isEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            isUserZooming = false
            let snappedScale = scale < 1.04 ? 1.0 : scale
            if snappedScale == 1.0 && abs(scrollView.zoomScale - 1.0) > 0.001 {
                scrollView.setZoomScale(1.0, animated: true)
            }
            let zoomed = snappedScale > 1.02
            scrollView.isScrollEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)
            scrollView.panGestureRecognizer.isEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)
            if let pdfScroll = scrollView as? ZoomablePDFScrollView {
                pdfScroll.centerStageView()
            }
            if !isApplyingProgrammaticZoom {
                onZoomChanged(snappedScale)
            }
            onUserInteraction()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if isUserZooming || scrollView.isDragging || scrollView.isDecelerating {
                onUserInteraction()
            }
        }

        func applyExternalZoomScale(_ targetScale: CGFloat, on scrollView: ZoomablePDFScrollView, animated: Bool) {
            let clamped = min(scrollView.maximumZoomScale, max(scrollView.minimumZoomScale, targetScale))
            isApplyingProgrammaticZoom = true
            scrollView.setZoomScale(clamped, animated: animated)
            let zoomed = clamped > 1.02
            scrollView.isScrollEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)
            scrollView.panGestureRecognizer.isEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)
            scrollView.centerStageView()
            DispatchQueue.main.async { [weak self] in
                self?.isApplyingProgrammaticZoom = false
            }
        }

        // MARK: - PKCanvasViewDelegate

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isApplyingDrawingFromModel,
                  let scrollView,
                  canvasView.tag >= 0,
                  canvasView.tag < scrollView.currentPayloads.count else {
                return
            }
            let cardWidth = max(1.0, canvasView.bounds.width)
            let pageNumber = scrollView.currentPayloads[canvasView.tag].pageNumber
            let drawing = canvasView.drawing
            let invScale = ZoomablePDFScrollView.canonicalCanvasWidth / cardWidth
            let canonicalData: Data?
            if drawing.strokes.isEmpty {
                canonicalData = nil
            } else {
                let normalized = drawing.transformed(using: CGAffineTransform(scaleX: invScale, y: invScale))
                canonicalData = normalized.dataRepresentation()
            }
            onUserInteraction()
            scrollView.recordLocalDrawingHash(canonicalData?.hashValue, at: canvasView.tag)
            onDrawingChanged(pageNumber, canonicalData)
        }

        // MARK: - Gestures

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let scrollView else { return true }
            if gestureRecognizer === scrollView.highlightBoxPanGesture {
                return isMarkupMode && activeTool == .highlightBand
            }
            if isMarkupMode {
                // Only allow single-tap eraser cleanup inside markup mode when using eraser
                let isSingleTap = (gestureRecognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 1
                return activeTool == .eraser && isSingleTap
            }
            return true
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            onUserInteraction()

            if isMarkupMode && activeTool == .eraser {
                let ptInStage = gesture.location(in: scrollView.stageView)
                if let hit = scrollView.cardHit(at: ptInStage) {
                    var updated = hit.payload.highlights
                    let before = updated.count
                    updated.removeAll { rect in
                        rect.normalizedCGRect.contains(hit.normalizedPoint)
                    }
                    if updated.count != before {
                        onHighlightsChanged(hit.payload.pageNumber, updated)
                    }
                }
                return
            }

            if scrollView.clearActiveLiveTextSelectionIfAny() {
                onLiveTextSelectionChanged(nil, nil)
                return
            }

            onToggleChrome()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard !isMarkupMode, let scrollView else { return }
            onUserInteraction()

            if scrollView.zoomScale > 1.08 {
                scrollView.setZoomScale(1.0, animated: true)
                onZoomChanged(1.0)
            } else {
                let targetScale: CGFloat = 2.0
                let tapInStage = gesture.location(in: scrollView.stageView)
                let rectSize = CGSize(
                    width: scrollView.bounds.width / targetScale,
                    height: scrollView.bounds.height / targetScale
                )
                let origin = CGPoint(
                    x: tapInStage.x - rectSize.width / 2.0,
                    y: tapInStage.y - rectSize.height / 2.0
                )
                scrollView.zoom(to: CGRect(origin: origin, size: rectSize), animated: true)
                onZoomChanged(targetScale)
            }
        }

        @objc func handleHighlightBoxPan(_ gesture: UIPanGestureRecognizer) {
            guard isMarkupMode, activeTool == .highlightBand, let scrollView else { return }
            let ptInStage = gesture.location(in: scrollView.stageView)

            switch gesture.state {
            case .began:
                guard let hit = scrollView.cardIndex(containing: ptInStage) else {
                    activeBoxCardIndex = nil
                    return
                }
                activeBoxCardIndex = hit
                let card = scrollView.pageCardView(at: hit)
                activeBoxStartPoint = gesture.location(in: card)
                scrollView.showHighlightDraft(CGRect(origin: activeBoxStartPoint, size: .zero), onCardAt: hit, color: activeColor)
                onUserInteraction()
            case .changed:
                guard let idx = activeBoxCardIndex else { return }
                let card = scrollView.pageCardView(at: idx)
                let curr = gesture.location(in: card)
                let rect = normalizedDragRect(from: activeBoxStartPoint, to: curr, bounds: card.bounds)
                scrollView.showHighlightDraft(rect, onCardAt: idx, color: activeColor)
            case .ended, .cancelled:
                defer {
                    scrollView.hideHighlightDraft()
                    activeBoxCardIndex = nil
                }
                guard gesture.state == .ended,
                      let idx = activeBoxCardIndex,
                      idx < scrollView.currentPayloads.count else {
                    return
                }
                let card = scrollView.pageCardView(at: idx)
                let curr = gesture.location(in: card)
                let rect = normalizedDragRect(from: activeBoxStartPoint, to: curr, bounds: card.bounds)
                guard rect.width >= 10, rect.height >= 8,
                      card.bounds.width > 1, card.bounds.height > 1 else {
                    return
                }
                let normalized = PDFPageHighlightRect(
                    x: Double(rect.minX / card.bounds.width),
                    y: Double(rect.minY / card.bounds.height),
                    width: Double(rect.width / card.bounds.width),
                    height: Double(rect.height / card.bounds.height),
                    colorHex: activeColor.rawValue
                )
                let payload = scrollView.currentPayloads[idx]
                var updated = payload.highlights
                updated.append(normalized)
                onHighlightsChanged(payload.pageNumber, updated)
                onUserInteraction()
            default:
                break
            }
        }

        private func normalizedDragRect(from p1: CGPoint, to p2: CGPoint, bounds: CGRect) -> CGRect {
            let minX = max(bounds.minX, min(p1.x, p2.x))
            let maxX = min(bounds.maxX, max(p1.x, p2.x))
            let minY = max(bounds.minY, min(p1.y, p2.y))
            let maxY = min(bounds.maxY, max(p1.y, p2.y))
            return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
        }
    }
}

#if canImport(VisionKit)
@available(iOS 16.0, *)
extension ZoomablePDFPageContainer.Coordinator: ImageAnalysisInteractionDelegate {
    func textSelectionDidChange(_ interaction: ImageAnalysisInteraction) {
        guard let scrollView else { return }
        if interaction.hasActiveTextSelection {
            let text = interaction.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                let matchedPage = scrollView.pageNumber(for: interaction)
                onLiveTextSelectionChanged(matchedPage, text)
                return
            }
        }
        onLiveTextSelectionChanged(nil, nil)
    }
}
#endif

final class ZoomablePDFScrollView: UIScrollView {
    static let canonicalCanvasWidth: CGFloat = 1000.0

    let stageView = UIView()
    weak var highlightBoxPanGesture: UIPanGestureRecognizer?

    private(set) var currentPageKey: String = ""
    private(set) var currentPayloads: [PDFPageRenderPayload] = []
    private var currentTheme: ReaderPaperTheme = .ivory
    private var lastLayoutBounds: CGSize = .zero

    private var pageCardViews: [UIView] = []
    private var pageImageViews: [UIImageView] = []
    private var highlightLayersContainerViews: [UIView] = []
    private var canvasViews: [PKCanvasView] = []
    private var loadedDrawingHashes: [Int?] = []
    private var lastAppliedCardWidths: [CGFloat] = []

    #if canImport(VisionKit)
    private var liveTextInteractions: [ImageAnalysisInteraction] = []
    private var analyzedPageSignatures: [String] = []
    private var liveTextTasks: [Int: Task<Void, Never>] = [:]
    #endif

    private let spineShadowView = UIView()
    private let draftHighlightView = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        stageView.backgroundColor = .clear
        addSubview(stageView)

        spineShadowView.isUserInteractionEnabled = false
        spineShadowView.isHidden = true
        stageView.addSubview(spineShadowView)

        draftHighlightView.isUserInteractionEnabled = false
        draftHighlightView.layer.cornerRadius = 3
        draftHighlightView.isHidden = true
        stageView.addSubview(draftHighlightView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        #if canImport(VisionKit)
        liveTextTasks.values.forEach { $0.cancel() }
        #endif
    }

    func update(
        pageKey: String,
        payloads: [PDFPageRenderPayload],
        theme: ReaderPaperTheme,
        isMarkupMode: Bool,
        activeTool: ReaderMarkupTool,
        activeColor: ReaderMarkupColor,
        pencilOnlyDrawing: Bool,
        coordinator: ZoomablePDFPageContainer.Coordinator
    ) {
        let countChanged = payloads.count != currentPayloads.count
        let keyChanged = currentPageKey != pageKey
        if keyChanged {
            cancelAllLiveTextTasks()
        }

        currentPageKey = pageKey
        currentPayloads = payloads
        currentTheme = theme

        ensureCardCount(payloads.count, coordinator: coordinator)

        for (idx, payload) in payloads.enumerated() {
            pageImageViews[idx].image = UIImage(cgImage: payload.displayImage)
            pageImageViews[idx].isUserInteractionEnabled = !isMarkupMode

            pageCardViews[idx].layer.borderColor = (
                theme.isDark ? UIColor.black.withAlphaComponent(0.32) : UIColor.black.withAlphaComponent(0.09)
            ).cgColor
            pageCardViews[idx].layer.shadowOpacity = theme.isDark ? 0.42 : 0.14

            let canvas = canvasViews[idx]
            canvas.tag = idx
            canvas.isUserInteractionEnabled = isMarkupMode && (activeTool == .pen || activeTool == .highlighter || activeTool == .eraser)
            canvas.drawingPolicy = pencilOnlyDrawing ? .pencilOnly : .anyInput
            canvas.tool = Self.makePKTool(tool: activeTool, color: activeColor)

            #if canImport(VisionKit)
            if idx < liveTextInteractions.count {
                liveTextInteractions[idx].preferredInteractionTypes = isMarkupMode ? [] : .textSelection
                if isMarkupMode && liveTextInteractions[idx].hasActiveTextSelection {
                    liveTextInteractions[idx].resetTextSelection()
                }
            }
            #endif
        }

        if countChanged || keyChanged || zoomScale <= 1.02 {
            relayoutStage(coordinator: coordinator)
        } else {
            syncHighlightsAndDrawingsIfNeeded(coordinator: coordinator)
        }

        let zoomed = zoomScale > 1.02
        isScrollEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)
        panGestureRecognizer.isEnabled = zoomed && !(isMarkupMode && activeTool == .highlightBand)

        if !isMarkupMode {
            scheduleLiveTextAnalysisIfSupported(isMarkupMode: isMarkupMode)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastLayoutBounds {
            lastLayoutBounds = bounds.size
            if zoomScale <= 1.02, let coord = delegate as? ZoomablePDFPageContainer.Coordinator {
                relayoutStage(coordinator: coord)
            } else {
                centerStageView()
            }
        }
    }

    // MARK: - Subview Construction

    private func ensureCardCount(_ count: Int, coordinator: ZoomablePDFPageContainer.Coordinator) {
        while pageCardViews.count < count {
            let card = UIView()
            card.backgroundColor = .clear
            card.layer.cornerRadius = 6
            card.layer.borderWidth = 1
            card.layer.shadowColor = UIColor.black.cgColor
            card.layer.shadowOffset = CGSize(width: 0, height: 3)
            card.layer.shadowRadius = 7

            let imageView = UIImageView()
            imageView.contentMode = .scaleToFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 6
            imageView.translatesAutoresizingMaskIntoConstraints = true
            card.addSubview(imageView)

            let highlightOverlay = UIView()
            highlightOverlay.backgroundColor = .clear
            highlightOverlay.isUserInteractionEnabled = false
            highlightOverlay.clipsToBounds = true
            highlightOverlay.layer.cornerRadius = 6
            card.addSubview(highlightOverlay)

            let canvas = PKCanvasView()
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.isScrollEnabled = false
            canvas.clipsToBounds = true
            canvas.layer.cornerRadius = 6
            canvas.delegate = coordinator
            card.addSubview(canvas)

            #if canImport(VisionKit)
            let interaction = ImageAnalysisInteraction()
            interaction.delegate = coordinator
            interaction.preferredInteractionTypes = .textSelection
            interaction.isSupplementaryInterfaceHidden = true
            imageView.addInteraction(interaction)
            liveTextInteractions.append(interaction)
            analyzedPageSignatures.append("")
            #endif

            stageView.insertSubview(card, belowSubview: spineShadowView)
            pageCardViews.append(card)
            pageImageViews.append(imageView)
            highlightLayersContainerViews.append(highlightOverlay)
            canvasViews.append(canvas)
            loadedDrawingHashes.append(nil)
            lastAppliedCardWidths.append(0)
        }
        while pageCardViews.count > count {
            let idx = pageCardViews.count - 1
            #if canImport(VisionKit)
            liveTextTasks[idx]?.cancel()
            liveTextTasks.removeValue(forKey: idx)
            if idx < liveTextInteractions.count {
                pageImageViews[idx].removeInteraction(liveTextInteractions[idx])
                liveTextInteractions.removeLast()
            }
            if idx < analyzedPageSignatures.count {
                analyzedPageSignatures.removeLast()
            }
            #endif
            pageCardViews.popLast()?.removeFromSuperview()
            pageImageViews.removeLast()
            highlightLayersContainerViews.removeLast()
            canvasViews.removeLast()
            loadedDrawingHashes.removeLast()
            lastAppliedCardWidths.removeLast()
        }
    }

    private func relayoutStage(coordinator: ZoomablePDFPageContainer.Coordinator) {
        let avail = bounds.size
        guard avail.width > 10, avail.height > 10, !currentPayloads.isEmpty else { return }

        if currentPayloads.count == 1 {
            let img = currentPayloads[0].displayImage
            let aspect = CGFloat(img.width) / CGFloat(max(1, img.height))
            let fitW = min(avail.width, avail.height * aspect)
            let fitH = fitW / max(0.2, aspect)
            let stageSize = CGSize(width: fitW, height: fitH)

            stageView.bounds = CGRect(origin: .zero, size: stageSize)
            layoutCard(at: 0, frame: stageView.bounds)
            spineShadowView.isHidden = true
            contentSize = stageSize
        } else {
            let leftAspect = CGFloat(currentPayloads[0].displayImage.width) / CGFloat(max(1, currentPayloads[0].displayImage.height))
            let rightAspect = CGFloat(currentPayloads[1].displayImage.width) / CGFloat(max(1, currentPayloads[1].displayImage.height))
            let gutter: CGFloat = 6

            let maxHeightByWidth = (avail.width - gutter) / max(0.3, leftAspect + rightAspect)
            let sharedHeight = min(avail.height, maxHeightByWidth)
            let leftW = sharedHeight * leftAspect
            let rightW = sharedHeight * rightAspect
            let stageSize = CGSize(width: leftW + gutter + rightW, height: sharedHeight)

            stageView.bounds = CGRect(origin: .zero, size: stageSize)
            layoutCard(at: 0, frame: CGRect(x: 0, y: 0, width: leftW, height: sharedHeight))
            layoutCard(at: 1, frame: CGRect(x: leftW + gutter, y: 0, width: rightW, height: sharedHeight))

            spineShadowView.isHidden = false
            spineShadowView.backgroundColor = (
                currentTheme.isDark ? UIColor.black.withAlphaComponent(0.35) : UIColor.black.withAlphaComponent(0.10)
            )
            spineShadowView.frame = CGRect(x: leftW + (gutter / 2.0) - 0.5, y: 8, width: 1.5, height: max(0, sharedHeight - 16))
            contentSize = stageSize
        }

        centerStageView()
        syncHighlightsAndDrawingsIfNeeded(coordinator: coordinator, forceDrawingRescale: true)
    }

    private func layoutCard(at idx: Int, frame: CGRect) {
        pageCardViews[idx].frame = frame
        let localBounds = pageCardViews[idx].bounds
        pageImageViews[idx].frame = localBounds
        highlightLayersContainerViews[idx].frame = localBounds
        canvasViews[idx].frame = localBounds
    }

    private func syncHighlightsAndDrawingsIfNeeded(
        coordinator: ZoomablePDFPageContainer.Coordinator,
        forceDrawingRescale: Bool = false
    ) {
        for (idx, payload) in currentPayloads.enumerated() where idx < pageCardViews.count {
            let overlay = highlightLayersContainerViews[idx]
            overlay.subviews.forEach { $0.removeFromSuperview() }
            let bounds = overlay.bounds
            for rect in payload.highlights {
                let chip = UIView(frame: CGRect(
                    x: rect.x * bounds.width,
                    y: rect.y * bounds.height,
                    width: rect.width * bounds.width,
                    height: rect.height * bounds.height
                ))
                chip.layer.cornerRadius = 3
                chip.backgroundColor = Self.uiColor(forHex: rect.colorHex).withAlphaComponent(0.36)
                overlay.addSubview(chip)
            }

            let canvas = canvasViews[idx]
            let cardWidth = max(1.0, bounds.width)
            let dataHash = payload.drawingData?.hashValue
            if forceDrawingRescale || loadedDrawingHashes[idx] != dataHash || abs(lastAppliedCardWidths[idx] - cardWidth) > 1.0 {
                loadedDrawingHashes[idx] = dataHash
                lastAppliedCardWidths[idx] = cardWidth
                coordinator.isApplyingDrawingFromModel = true
                if let data = payload.drawingData, let canonicalDrawing = try? PKDrawing(data: data) {
                    let scale = cardWidth / Self.canonicalCanvasWidth
                    canvas.drawing = canonicalDrawing.transformed(using: CGAffineTransform(scaleX: scale, y: scale))
                } else {
                    canvas.drawing = PKDrawing()
                }
                coordinator.isApplyingDrawingFromModel = false
            }
        }
    }

    func centerStageView() {
        let boundsSize = bounds.size
        let frameSize = stageView.frame.size
        let offsetX = max(0, (boundsSize.width - frameSize.width) * 0.5)
        let offsetY = max(0, (boundsSize.height - frameSize.height) * 0.5)
        stageView.center = CGPoint(
            x: max(contentSize.width * 0.5, frameSize.width * 0.5) + offsetX,
            y: max(contentSize.height * 0.5, frameSize.height * 0.5) + offsetY
        )
    }

    // MARK: - Live Text Helpers

    private func cancelAllLiveTextTasks() {
        #if canImport(VisionKit)
        liveTextTasks.values.forEach { $0.cancel() }
        liveTextTasks.removeAll()
        #endif
    }

    private func scheduleLiveTextAnalysisIfSupported(isMarkupMode: Bool) {
        #if canImport(VisionKit)
        guard !isMarkupMode, ImageAnalyzer.isSupported else { return }

        for (idx, payload) in currentPayloads.enumerated() where idx < liveTextInteractions.count {
            let sig = "\(payload.pageNumber)_\(payload.renderSignature)"
            if analyzedPageSignatures[idx] == sig && liveTextInteractions[idx].analysis != nil {
                continue
            }
            liveTextTasks[idx]?.cancel()
            let interaction = liveTextInteractions[idx]
            let rawCGImage = payload.rawImage
            let task = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let self,
                      idx < self.currentPayloads.count,
                      self.currentPayloads[idx].pageNumber == payload.pageNumber else {
                    return
                }
                let analyzer = ImageAnalyzer()
                let config = ImageAnalyzer.Configuration([.text])
                if let analysis = try? await analyzer.analyze(rawCGImage, orientation: .up, configuration: config),
                   !Task.isCancelled,
                   idx < self.liveTextInteractions.count,
                   self.currentPayloads[idx].pageNumber == payload.pageNumber {
                    interaction.analysis = analysis
                    self.analyzedPageSignatures[idx] = sig
                }
            }
            liveTextTasks[idx] = task
        }
        #endif
    }

    func clearActiveLiveTextSelectionIfAny() -> Bool {
        #if canImport(VisionKit)
        var cleared = false
        for interaction in liveTextInteractions where interaction.hasActiveTextSelection {
            interaction.resetTextSelection()
            cleared = true
        }
        return cleared
        #else
        return false
        #endif
    }

    #if canImport(VisionKit)
    func pageNumber(for interaction: ImageAnalysisInteraction) -> Int? {
        guard let idx = liveTextInteractions.firstIndex(where: { $0 === interaction }),
              idx < currentPayloads.count else {
            return nil
        }
        return currentPayloads[idx].pageNumber
    }
    #endif

    // MARK: - Hit Testing & Highlight Drafts

    func cardIndex(containing pointInStage: CGPoint) -> Int? {
        for (idx, card) in pageCardViews.enumerated() where card.frame.contains(pointInStage) {
            return idx
        }
        return nil
    }

    func pageCardView(at index: Int) -> UIView {
        pageCardViews[index]
    }

    func cardHit(at pointInStage: CGPoint) -> (payload: PDFPageRenderPayload, normalizedPoint: CGPoint)? {
        guard let idx = cardIndex(containing: pointInStage),
              idx < currentPayloads.count else {
            return nil
        }
        let cardFrame = pageCardViews[idx].frame
        guard cardFrame.width > 1, cardFrame.height > 1 else { return nil }
        let localX = (pointInStage.x - cardFrame.minX) / cardFrame.width
        let localY = (pointInStage.y - cardFrame.minY) / cardFrame.height
        return (currentPayloads[idx], CGPoint(x: localX, y: localY))
    }

    func showHighlightDraft(_ rectInCard: CGRect, onCardAt idx: Int, color: ReaderMarkupColor) {
        guard idx < pageCardViews.count else { return }
        let card = pageCardViews[idx]
        draftHighlightView.backgroundColor = Self.uiColor(forHex: color.rawValue).withAlphaComponent(0.36)
        draftHighlightView.frame = CGRect(
            x: card.frame.minX + rectInCard.minX,
            y: card.frame.minY + rectInCard.minY,
            width: rectInCard.width,
            height: rectInCard.height
        )
        draftHighlightView.isHidden = false
        stageView.bringSubviewToFront(draftHighlightView)
    }

    func recordLocalDrawingHash(_ hash: Int?, at idx: Int) {
        guard idx >= 0, idx < loadedDrawingHashes.count else { return }
        loadedDrawingHashes[idx] = hash
    }

    func hideHighlightDraft() {
        draftHighlightView.isHidden = true
    }

    private static func makePKTool(tool: ReaderMarkupTool, color: ReaderMarkupColor) -> PKTool {
        let uiColor = uiColor(forHex: color.rawValue)
        switch tool {
        case .highlighter, .highlightBand:
            return PKInkingTool(.marker, color: uiColor.withAlphaComponent(0.45), width: 22)
        case .pen:
            return PKInkingTool(.pen, color: uiColor, width: 3.5)
        case .eraser:
            return PKEraserTool(.vector)
        }
    }

    private static func uiColor(forHex hex: String) -> UIColor {
        let parsed = ReaderMarkupColor.fromHex(hex)
        let rgb = parsed.rgbComponents
        return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
    }
}
#endif

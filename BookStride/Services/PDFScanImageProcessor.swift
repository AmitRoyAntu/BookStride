import Foundation
import CoreGraphics
import CoreImage

/// Per-page scan post-processing settings applied non-destructively at render time.
struct PDFScanProcessingOptions: Equatable, Hashable, Sendable {
    let enhanceContrast: Bool
    let trimMargins: Bool
    let maxPixelDimension: Int

    var cacheSuffix: String {
        "\(enhanceContrast ? 1 : 0)_\(trimMargins ? 1 : 0)_\(maxPixelDimension)"
    }
}

/// Non-destructive image enhancement and smart border cropping for scanned PDF pages.
enum PDFScanImageProcessor {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func process(cgImage: CGImage, options: PDFScanProcessingOptions) -> CGImage {
        var working = cgImage
        if options.enhanceContrast {
            working = enhanceScanContrast(working)
        }
        if options.trimMargins {
            working = trimWhiteMargins(working)
        }
        return working
    }

    /// Applies Ivory (passthrough), Warm Sepia multiply tint, or Night Twilight inversion directly to a page image.
    static func themedCGImage(_ cgImage: CGImage, theme: ReaderPaperTheme) -> CGImage {
        switch theme {
        case .ivory:
            return cgImage
        case .sepia:
            let input = CIImage(cgImage: cgImage)
            let sepiaTint = CIImage(color: CIColor(red: 0.955, green: 0.895, blue: 0.765))
                .cropped(to: input.extent)
            if let multiply = CIFilter(name: "CIMultiplyCompositing") {
                multiply.setValue(sepiaTint, forKey: kCIInputImageKey)
                multiply.setValue(input, forKey: kCIInputBackgroundImageKey)
                if let out = multiply.outputImage {
                    return ciContext.createCGImage(out, from: input.extent) ?? cgImage
                }
            }
            return cgImage
        case .twilight:
            let input = CIImage(cgImage: cgImage)
            var current = input
            if let invert = CIFilter(name: "CIColorInvert") {
                invert.setValue(current, forKey: kCIInputImageKey)
                if let out = invert.outputImage {
                    current = out
                }
            }
            if let controls = CIFilter(name: "CIColorControls") {
                controls.setValue(current, forKey: kCIInputImageKey)
                controls.setValue(0.92, forKey: kCIInputContrastKey)
                controls.setValue(0.05, forKey: kCIInputBrightnessKey)
                if let out = controls.outputImage {
                    current = out
                }
            }
            return ciContext.createCGImage(current, from: input.extent) ?? cgImage
        }
    }

    /// Boosts contrast and gently brightens yellowed/gray paper background while keeping illustrations natural.
    static func enhanceScanContrast(_ cgImage: CGImage) -> CGImage {
        let input = CIImage(cgImage: cgImage)
        var current = input

        if let colorFilter = CIFilter(name: "CIColorControls") {
            colorFilter.setValue(current, forKey: kCIInputImageKey)
            colorFilter.setValue(1.24, forKey: kCIInputContrastKey)
            colorFilter.setValue(0.03, forKey: kCIInputBrightnessKey)
            colorFilter.setValue(0.88, forKey: kCIInputSaturationKey)
            if let out = colorFilter.outputImage {
                current = out
            }
        }

        if let exposureFilter = CIFilter(name: "CIExposureAdjust") {
            exposureFilter.setValue(current, forKey: kCIInputImageKey)
            exposureFilter.setValue(0.14, forKey: kCIInputEVKey)
            if let out = exposureFilter.outputImage {
                current = out
            }
        }

        return ciContext.createCGImage(current, from: input.extent) ?? cgImage
    }

    /// Crops wide uniform white/light-gray scan borders while preserving safe breathing room around ink.
    static func trimWhiteMargins(
        _ cgImage: CGImage,
        whiteThreshold: UInt8 = 236,
        paddingFraction: CGFloat = 0.025
    ) -> CGImage {
        let normalized = detectContentCropRect(
            in: cgImage,
            whiteThreshold: whiteThreshold,
            paddingFraction: paddingFraction
        )
        guard normalized.width < 0.99 || normalized.height < 0.99 else {
            return cgImage
        }
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let cropRect = CGRect(
            x: (normalized.origin.x * w).rounded(.down),
            y: (normalized.origin.y * h).rounded(.down),
            width: max(1, (normalized.size.width * w).rounded(.up)),
            height: max(1, (normalized.size.height * h).rounded(.up))
        ).intersection(CGRect(x: 0, y: 0, width: w, height: h))

        guard cropRect.width >= 32, cropRect.height >= 32 else {
            return cgImage
        }
        return cgImage.cropping(to: cropRect) ?? cgImage
    }

    /// Computes normalized top-left-origin crop rectangle (`0...1`) around non-white page ink.
    static func detectContentCropRect(
        in cgImage: CGImage,
        whiteThreshold: UInt8 = 236,
        paddingFraction: CGFloat = 0.025
    ) -> CGRect {
        let fullRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard cgImage.width >= 32, cgImage.height >= 32 else {
            return fullRect
        }

        let probeW = 160
        let probeH = 220
        var pixels = [UInt8](repeating: 255, count: probeW * probeH)

        guard let ctx = CGContext(
            data: &pixels,
            width: probeW,
            height: probeH,
            bitsPerComponent: 8,
            bytesPerRow: probeW,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return fullRect
        }

        ctx.setFillColor(gray: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: probeW, height: probeH))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: probeW, height: probeH))

        // Ignore outer 1-pixel edge to avoid dark scanner bezel artifacts forcing full-frame fallback.
        let xStart = 1
        let xEnd = probeW - 2
        let yStart = 1
        let yEnd = probeH - 2

        var rowInkCounts = [Int](repeating: 0, count: probeH)
        var colInkCounts = [Int](repeating: 0, count: probeW)

        for y in yStart...yEnd {
            let rowBase = y * probeW
            for x in xStart...xEnd where pixels[rowBase + x] < whiteThreshold {
                rowInkCounts[y] += 1
                colInkCounts[x] += 1
            }
        }

        let minRowHits = 2
        let minColHits = 2

        guard let firstRow = (yStart...yEnd).first(where: { rowInkCounts[$0] >= minRowHits }),
              let lastRow = (yStart...yEnd).reversed().first(where: { rowInkCounts[$0] >= minRowHits }),
              let firstCol = (xStart...xEnd).first(where: { colInkCounts[$0] >= minColHits }),
              let lastCol = (xStart...xEnd).reversed().first(where: { colInkCounts[$0] >= minColHits }) else {
            return fullRect
        }

        let minX = max(0, CGFloat(firstCol) / CGFloat(probeW) - paddingFraction)
        let maxX = min(1, CGFloat(lastCol + 1) / CGFloat(probeW) + paddingFraction)
        let minY = max(0, CGFloat(firstRow) / CGFloat(probeH) - paddingFraction)
        let maxY = min(1, CGFloat(lastRow + 1) / CGFloat(probeH) + paddingFraction)

        let cropRect = CGRect(
            x: minX,
            y: minY,
            width: max(0, maxX - minX),
            height: max(0, maxY - minY)
        )

        // Guard against over-cropping sparse pages (e.g. a lone chapter title or page number).
        guard cropRect.width >= 0.40, cropRect.height >= 0.35 else {
            return fullRect
        }

        return cropRect
    }
}

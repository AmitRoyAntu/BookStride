//
//  CoverImageOptimizer.swift
//  BookStride
//
//  Lightweight cover image downscaling and storage footprint calculator
//  to keep iPad local storage small without losing visual clarity.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct LibraryStorageFootprint: Equatable {
    public let totalCovers: Int
    public let oversizedCovers: Int
    public let coverBytes: Int64
    public let backupBytes: Int64
    
    public init(totalCovers: Int, oversizedCovers: Int, coverBytes: Int64, backupBytes: Int64) {
        self.totalCovers = totalCovers
        self.oversizedCovers = oversizedCovers
        self.coverBytes = coverBytes
        self.backupBytes = backupBytes
    }
    
    public var totalBytes: Int64 {
        coverBytes + backupBytes
    }
}

public enum CoverImageOptimizer {
    /// Target max edge (480px looks crisp on 2x/3x iPad book cards while keeping covers ~35-75 KB).
    public static let defaultMaxDimension: Int = 480
    public static let defaultQuality: Double = 0.74
    /// Covers above this byte threshold are eligible for one-tap compaction.
    public static let oversizedThresholdBytes: Int = 90_000
    
    /// Compresses and downscales an image payload to a compact JPEG thumbnail.
    /// Returns the original data untouched if decoding fails or if the compressed output isn't smaller.
    public static func compressCoverData(
        _ data: Data,
        maxDimension: Int = defaultMaxDimension,
        quality: Double = defaultQuality
    ) -> Data {
        guard !data.isEmpty else { return data }
        
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return data
        }
        
        let pixelSize = imagePixelSize(for: source)
        let maxSide = max(pixelSize.width, pixelSize.height)
        if data.count <= 60_000 && maxSide > 0 && maxSide <= maxDimension {
            return data
        }
        
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(120, maxDimension)
        ]
        
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return data
        }
        
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return data
        }
        
        let destProperties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.3, min(0.95, quality))
        ]
        CGImageDestinationAddImage(destination, thumbnail, destProperties as CFDictionary)
        
        guard CGImageDestinationFinalize(destination) else {
            return data
        }
        
        let compressed = mutableData as Data
        return (compressed.count > 0 && compressed.count < data.count) ? compressed : data
    }
    
    /// Optional convenience helper for cover payloads.
    public static func compressOptionalCoverData(
        _ data: Data?,
        maxDimension: Int = defaultMaxDimension,
        quality: Double = defaultQuality
    ) -> Data? {
        guard let data else { return nil }
        return compressCoverData(data, maxDimension: maxDimension, quality: quality)
    }
    
    /// Computes storage used by cover blobs and local auto-backup files.
    public static func calculateStorageFootprint(
        coverSizes: [Int],
        backupsDirectory: URL? = nil
    ) -> LibraryStorageFootprint {
        let totalCovers = coverSizes.count
        let oversizedCovers = coverSizes.filter { $0 > oversizedThresholdBytes }.count
        let coverBytes = coverSizes.reduce(Int64(0)) { $0 + Int64(max(0, $1)) }
        
        var backupBytes: Int64 = 0
        if let dir = backupsDirectory,
           let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
            for file in files {
                if let values = try? file.resourceValues(forKeys: [.fileSizeKey]),
                   let size = values.fileSize {
                    backupBytes += Int64(size)
                }
            }
        }
        
        return LibraryStorageFootprint(
            totalCovers: totalCovers,
            oversizedCovers: oversizedCovers,
            coverBytes: coverBytes,
            backupBytes: backupBytes
        )
    }
    
    /// Formats a byte count cleanly (e.g., "1.4 MB" or "420 KB").
    public static func formatByteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }
    
    private static func imagePixelSize(for source: CGImageSource) -> (width: Int, height: Int) {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return (width, height)
    }
}

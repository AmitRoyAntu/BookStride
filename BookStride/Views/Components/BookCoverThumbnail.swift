//
//  BookCoverThumbnail.swift
//  BookStride
//
//  Stylized book cover view with image support, deterministic cloth/hardcover
//  binding archetypes, and realistic spine & page-edge depth.
//

import SwiftUI

private enum CoverBindingArchetype: Int, CaseIterable {
    case linenCrest = 0
    case titleBand = 1
    case serifRule = 2
    case cornerFlourish = 3
    
    static func deterministic(title: String, colorHex: String) -> CoverBindingArchetype {
        var hash: UInt64 = 14695981039346656037
        for byte in "\(title)|\(colorHex)".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        let idx = Int(hash % UInt64(allCases.count))
        return allCases[idx]
    }
}

public struct BookCoverThumbnail: View {
    public var imageData: Data?
    public var title: String
    public var author: String
    public var colorHex: String
    public var iconName: String
    public var width: CGFloat
    public var height: CGFloat
    public var cornerRadius: CGFloat
    
    public init(
        imageData: Data? = nil,
        title: String,
        author: String = "",
        colorHex: String = "forest",
        iconName: String = "book.closed",
        width: CGFloat = 110,
        height: CGFloat = 165,
        cornerRadius: CGFloat = 8
    ) {
        self.imageData = imageData
        self.title = title
        self.author = author
        self.colorHex = colorHex
        self.iconName = iconName
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }
    
    private var baseColor: Color {
        BookStrideTheme.bookCoverColors[colorHex] ?? BookStrideTheme.forestGreen
    }
    
    private var archetype: CoverBindingArchetype {
        CoverBindingArchetype.deterministic(title: title, colorHex: colorHex)
    }
    
    public var body: some View {
        Group {
            #if canImport(UIKit)
            if let data = imageData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                coverPlaceholder
            }
            #elseif canImport(AppKit)
            if let data = imageData, let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                coverPlaceholder
            }
            #else
            coverPlaceholder
            #endif
        }
        .overlay(alignment: .leading) {
            // Subtle book hinge crease even over uploaded cover artwork
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.18),
                            Color.black.opacity(0.22),
                            Color.white.opacity(0.06),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: max(4, width * 0.055))
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.black.opacity(0.16), lineWidth: 0.6)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 5, x: 2, y: 3)
    }
    
    private var coverPlaceholder: some View {
        ZStack {
            baseColor
            
            // Embossed cloth lighting gradient
            LinearGradient(
                colors: [Color.white.opacity(0.14), Color.clear, Color.black.opacity(0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            
            // Paper edge trim hint along right edge
            HStack {
                Spacer()
                Rectangle()
                    .fill(Color(red: 245/255, green: 239/255, blue: 226/255).opacity(0.28))
                    .frame(width: max(1.5, width * 0.015))
            }
            
            switch archetype {
            case .linenCrest:
                linenCrestLayout
            case .titleBand:
                titleBandLayout
            case .serifRule:
                serifRuleLayout
            case .cornerFlourish:
                cornerFlourishLayout
            }
        }
        .frame(width: width, height: height)
    }
    
    private var linenCrestLayout: some View {
        ZStack {
            RoundedRectangle(cornerRadius: max(3, cornerRadius - 3), style: .continuous)
                .stroke(Color.white.opacity(0.24), lineWidth: 0.8)
                .padding(max(6, width * 0.08))
            
            VStack(spacing: max(4, height * 0.028)) {
                Spacer()
                
                Image(systemName: iconName)
                    .font(.system(size: width * 0.19, weight: .light))
                    .foregroundColor(Color.white.opacity(0.88))
                    .padding(.bottom, 2)
                
                Text(title)
                    .font(.system(size: max(10, width * 0.105), weight: .bold, design: .serif))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, max(10, width * 0.12))
                
                Rectangle()
                    .fill(Color.white.opacity(0.35))
                    .frame(width: width * 0.28, height: 1)
                
                if !author.isEmpty {
                    Text(author)
                        .font(.system(size: max(8, width * 0.075), weight: .medium, design: .serif))
                        .foregroundColor(Color.white.opacity(0.82))
                        .lineLimit(1)
                        .padding(.horizontal, max(10, width * 0.12))
                }
                
                Spacer()
            }
            .padding(.leading, width * 0.04)
        }
    }
    
    private var titleBandLayout: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: height * 0.14)
            
            VStack(spacing: max(3, height * 0.018)) {
                Text(title)
                    .font(.system(size: max(10, width * 0.105), weight: .bold, design: .serif))
                    .foregroundColor(Color(red: 34/255, green: 31/255, blue: 27/255))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                
                if !author.isEmpty {
                    Text(author.uppercased())
                        .font(.system(size: max(7, width * 0.062), weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(Color(red: 92/255, green: 85/255, blue: 76/255))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, max(8, width * 0.09))
            .padding(.vertical, max(8, height * 0.07))
            .frame(maxWidth: .infinity)
            .background(Color(red: 250/255, green: 246/255, blue: 237/255).opacity(0.92))
            .overlay(alignment: .top) {
                Rectangle().fill(Color.black.opacity(0.12)).frame(height: 0.75)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.black.opacity(0.16)).frame(height: 0.75)
            }
            
            Spacer()
            
            Image(systemName: iconName)
                .font(.system(size: width * 0.15, weight: .light))
                .foregroundColor(Color.white.opacity(0.65))
                .padding(.bottom, max(10, height * 0.09))
        }
        .padding(.leading, width * 0.04)
    }
    
    private var serifRuleLayout: some View {
        VStack(alignment: .leading, spacing: max(4, height * 0.025)) {
            Spacer().frame(height: height * 0.12)
            
            Rectangle()
                .fill(Color(red: 235/255, green: 204/255, blue: 136/255).opacity(0.75))
                .frame(width: width * 0.26, height: 2)
            
            Text(title)
                .font(.system(size: max(10, width * 0.112), weight: .bold, design: .serif))
                .foregroundColor(.white)
                .multilineTextAlignment(.leading)
                .lineLimit(4)
            
            if !author.isEmpty {
                Text(author)
                    .font(.system(size: max(8, width * 0.076), weight: .medium, design: .serif))
                    .foregroundColor(Color.white.opacity(0.82))
                    .lineLimit(1)
            }
            
            Spacer()
            
            HStack {
                Spacer()
                Image(systemName: iconName)
                    .font(.system(size: width * 0.16, weight: .light))
                    .foregroundColor(Color.white.opacity(0.45))
            }
        }
        .padding(.leading, max(12, width * 0.14))
        .padding(.trailing, max(10, width * 0.10))
        .padding(.bottom, max(10, height * 0.08))
    }
    
    private var cornerFlourishLayout: some View {
        let goldFoil = Color(red: 236/255, green: 206/255, blue: 142/255)
        return ZStack {
            RoundedRectangle(cornerRadius: max(2, cornerRadius - 4), style: .continuous)
                .stroke(goldFoil.opacity(0.42), lineWidth: 1)
                .padding(max(7, width * 0.09))
            
            VStack(spacing: max(4, height * 0.024)) {
                Spacer()
                
                Text("✦")
                    .font(.system(size: max(8, width * 0.09)))
                    .foregroundColor(goldFoil.opacity(0.85))
                
                Text(title)
                    .font(.system(size: max(10, width * 0.104), weight: .bold, design: .serif))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, max(12, width * 0.14))
                
                if !author.isEmpty {
                    Text(author)
                        .font(.system(size: max(8, width * 0.074), weight: .regular, design: .serif))
                        .italic()
                        .foregroundColor(goldFoil.opacity(0.9))
                        .lineLimit(1)
                        .padding(.horizontal, max(12, width * 0.14))
                }
                
                Spacer()
            }
            .padding(.leading, width * 0.04)
        }
    }
}

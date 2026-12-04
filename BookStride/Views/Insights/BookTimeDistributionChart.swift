//
//  BookTimeDistributionChart.swift
//  BookStride
//
//  Interactive horizontal breakdown showing reading time distribution across books.
//

import SwiftUI

public struct BookTimeDistributionChart: View {
    public var distribution: [BookTimePoint]
    
    @State private var hoveredBookId: UUID? = nil
    
    public init(distribution: [BookTimePoint]) {
        self.distribution = distribution
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Time Spent per Book")
                    .font(.system(.headline, design: .serif, weight: .bold))
                    .foregroundColor(BookStrideTheme.deepCharcoal)
                Text("Books receiving the most dedicated reading attention")
                    .font(.caption)
                    .foregroundColor(BookStrideTheme.mutedSlate)
            }
            
            if distribution.isEmpty {
                Text("No book sessions recorded for this period.")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .frame(height: 120)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 10) {
                    ForEach(distribution) { item in
                        let bookColor = BookStrideTheme.bookCoverColors[item.coverColorHex] ?? BookStrideTheme.forestGreen
                        let isHovered = (hoveredBookId == item.id)
                        
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(bookColor)
                                    .frame(width: 9, height: 9)
                                
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(BookStrideTheme.deepCharcoal)
                                    .lineLimit(1)
                                
                                Spacer()
                                
                                Text(Formatters.formatPercentage(item.percentage))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundColor(BookStrideTheme.mutedSlate)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .BookStrideSurface(.inset, cornerRadius: 8)
                                
                                Text(Formatters.formatDuration(seconds: Int(item.minutes * 60), style: .short))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundColor(BookStrideTheme.forestGreen)
                            }
                            
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(BookStrideTheme.insetSurface)
                                        .frame(height: 8)
                                    
                                    Capsule()
                                        .fill(bookColor)
                                        .frame(width: max(8, geo.size.width * CGFloat(item.percentage)), height: 8)
                                        .animation(BookStrideMotion.gentle, value: item.percentage)
                                }
                            }
                            .frame(height: 8)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isHovered ? BookStrideTheme.insetSurface.opacity(0.65) : Color.clear)
                        )
                        .animation(BookStrideMotion.snappy, value: isHovered)
                        .onHover { hovering in
                            hoveredBookId = hovering ? item.id : (hoveredBookId == item.id ? nil : hoveredBookId)
                        }
                    }
                }
            }
        }
        .padding(20)
        .BookStrideSurface(.standard, cornerRadius: 16)
    }
}

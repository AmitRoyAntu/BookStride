//
//  MetricCard.swift
//  BookStride
//
//  Display card for reading statistics and highlights.
//

import SwiftUI

public struct MetricCard: View {
    public var title: String
    public var value: String
    public var subtitle: String?
    public var iconName: String
    public var accentColor: Color
    public var surfaceTier: BookStrideSurfaceTier
    
    public init(
        title: String,
        value: String,
        subtitle: String? = nil,
        iconName: String,
        accentColor: Color = BookStrideTheme.forestGreen,
        surfaceTier: BookStrideSurfaceTier = .standard
    ) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.iconName = iconName
        self.accentColor = accentColor
        self.surfaceTier = surfaceTier
    }
    
    public init(
        title: String,
        value: String,
        iconName: String,
        accentColor: Color = BookStrideTheme.forestGreen
    ) {
        self.init(
            title: title,
            value: value,
            subtitle: nil,
            iconName: iconName,
            accentColor: accentColor,
            surfaceTier: .standard
        )
    }
    
    public init(
        title: String,
        value: String,
        subtitle: String? = nil
    ) {
        self.init(
            title: title,
            value: value,
            subtitle: subtitle,
            iconName: "chart.bar.fill",
            accentColor: BookStrideTheme.forestGreen,
            surfaceTier: .standard
        )
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .textCase(.uppercase)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                
                Spacer()
                
                Image(systemName: iconName)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(accentColor)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentColor.opacity(0.12))
                    )
            }
            
            Text(value)
                .font(.system(.title2, design: .serif, weight: .bold))
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .bookStrideNumericTransition(value: value)
            
            if let sub = subtitle {
                Text(sub)
                    .font(.caption2)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .lineLimit(1)
            }
        }
        .padding(LayoutConstants.cardInnerPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .BookStrideSurface(surfaceTier, cornerRadius: LayoutConstants.cardCornerRadius)
    }
}

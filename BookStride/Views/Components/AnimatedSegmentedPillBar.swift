//
//  AnimatedSegmentedPillBar.swift
//  BookStride
//
//  Reusable horizontal filter bar with sliding matched-geometry selection pills.
//

import SwiftUI

public struct AnimatedSegmentedPillBar<Item: Identifiable & Hashable>: View {
    public var items: [Item]
    @Binding public var selection: Item
    public var title: (Item) -> String
    public var iconName: ((Item) -> String?)?
    public var badgeCount: ((Item) -> Int?)?
    public var compact: Bool
    
    @Namespace private var pillNamespace
    @ObservedObject private var themeManager = StudioThemeManager.shared
    
    public init(
        items: [Item],
        selection: Binding<Item>,
        title: @escaping (Item) -> String,
        iconName: ((Item) -> String?)? = nil,
        badgeCount: ((Item) -> Int?)? = nil,
        compact: Bool = false
    ) {
        self.items = items
        self._selection = selection
        self.title = title
        self.iconName = iconName
        self.badgeCount = badgeCount
        self.compact = compact
    }
    
    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: compact ? 6 : 8) {
                ForEach(items) { item in
                    let isSelected = selection == item
                    Button {
                        withAnimation(BookStrideMotion.snappy) {
                            selection = item
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if let icon = iconName?(item), !icon.isEmpty {
                                Image(systemName: icon)
                                    .font(compact ? .caption2 : .caption)
                            }
                            
                            Text(title(item))
                                .font(compact ? .caption.weight(.medium) : .callout.weight(.medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            
                            if let count = badgeCount?(item) {
                                Text("\(count)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule()
                                            .fill(isSelected ? Color.white.opacity(0.22) : BookStrideTheme.insetSurface)
                                    )
                            }
                        }
                        .foregroundColor(isSelected ? .white : BookStrideTheme.deepCharcoal)
                        .padding(.horizontal, compact ? 12 : 16)
                        .padding(.vertical, compact ? 6 : 8)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(BookStrideTheme.forestGreen)
                                    .matchedGeometryEffect(id: "ActiveSegmentPill", in: pillNamespace)
                                    .shadow(color: BookStrideTheme.forestGreen.opacity(0.22), radius: 6, x: 0, y: 2)
                            } else {
                                Capsule()
                                    .fill(BookStrideTheme.cardLight)
                                    .overlay(
                                        Capsule()
                                            .stroke(BookStrideTheme.borderLight, lineWidth: 1)
                                    )
                            }
                        }
                    }
                    .buttonStyle(TactileCardButtonStyle(pressedScale: 0.97))
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.vertical, 4)
        }
        .id(themeManager.currentTheme)
    }
}

//
//  EmptyStateCard.swift
//  BookStride
//
//  Consistent minimalist empty state illustration for iPad screens.
//

import SwiftUI

public struct EmptyStateCard: View {
    public var iconName: String
    public var title: String
    public var message: String
    public var buttonTitle: String?
    public var action: (() -> Void)?
    
    public init(
        iconName: String,
        title: String,
        message: String,
        buttonTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.iconName = iconName
        self.title = title
        self.message = message
        self.buttonTitle = buttonTitle
        self.action = action
    }
    
    public var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(BookStrideTheme.forestGreen.opacity(0.08))
                    .frame(width: 78, height: 78)
                
                Circle()
                    .stroke(BookStrideTheme.forestGreen.opacity(0.18), lineWidth: 1)
                    .frame(width: 62, height: 62)
                
                Image(systemName: iconName)
                    .font(.system(size: 30, weight: .light))
                    .foregroundColor(BookStrideTheme.forestGreen)
            }
            .padding(.bottom, 2)
            
            Text(title)
                .font(.system(.title3, design: .serif, weight: .semibold))
                .foregroundColor(BookStrideTheme.deepCharcoal)
                .multilineTextAlignment(.center)
            
            Text(message)
                .font(.subheadline)
                .foregroundColor(BookStrideTheme.mutedSlate)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 380)
            
            if let bTitle = buttonTitle, let act = action {
                Button(action: act) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text(bTitle)
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(BookStrideTheme.forestGreen)
                    .clipShape(Capsule())
                    .shadow(color: BookStrideTheme.forestGreen.opacity(0.24), radius: 8, x: 0, y: 3)
                }
                .buttonStyle(TactileCardButtonStyle(pressedScale: 0.96))
                .padding(.top, 6)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .BookStrideSurface(.hero, cornerRadius: LayoutConstants.cardCornerRadius)
    }
}

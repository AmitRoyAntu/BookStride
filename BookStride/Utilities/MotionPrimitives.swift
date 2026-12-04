//
//  MotionPrimitives.swift
//  BookStride
//
//  Consistent spring curves, hover elevation, press feedback, and numeric
//  transitions tailored to BookStride's calm literary aesthetic.
//

import SwiftUI

public enum BookStrideMotion {
    public static let snappy = Animation.spring(response: 0.32, dampingFraction: 0.82)
    public static let gentle = Animation.spring(response: 0.45, dampingFraction: 0.86)
    public static let bouncy = Animation.spring(response: 0.38, dampingFraction: 0.72)
}

public struct TactileCardButtonStyle: ButtonStyle {
    public var pressedScale: CGFloat
    
    public init(pressedScale: CGFloat = 0.985) {
        self.pressedScale = pressedScale
    }
    
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(BookStrideMotion.snappy, value: configuration.isPressed)
    }
}

public struct InteractiveHoverModifier: ViewModifier {
    var lift: CGFloat
    var scale: CGFloat
    var highlightColor: Color?
    @State private var isHovered: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    
    public func body(content: Content) -> some View {
        let glowColor = highlightColor ?? BookStrideTheme.forestGreen
        
        content
            .scaleEffect(isHovered ? scale : 1.0)
            .offset(y: isHovered ? lift : 0)
            .shadow(
                color: isHovered
                    ? glowColor.opacity(colorScheme == .dark ? 0.25 : 0.14)
                    : Color.clear,
                radius: isHovered ? 12 : 0,
                x: 0,
                y: isHovered ? 6 : 0
            )
            .animation(BookStrideMotion.snappy, value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

public extension View {
    func bookStrideInteractiveHover(
        lift: CGFloat = -3,
        scale: CGFloat = 1.006,
        highlightColor: Color? = nil
    ) -> some View {
        self.modifier(
            InteractiveHoverModifier(
                lift: lift,
                scale: scale,
                highlightColor: highlightColor
            )
        )
    }
    
    func bookStrideNumericTransition<V: Equatable>(value: V) -> some View {
        self
            .contentTransition(.numericText())
            .animation(BookStrideMotion.snappy, value: value)
    }
}

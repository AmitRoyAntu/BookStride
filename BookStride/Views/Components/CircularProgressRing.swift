//
//  CircularProgressRing.swift
//  BookStride
//
//  Animated circular progress ring for daily reading goals and completion rates.
//

import SwiftUI

public struct CircularProgressRing<CenterContent: View>: View {
    public var progress: Double // 0.0 to 1.0+
    public var lineWidth: CGFloat = 14
    public var strokeColor: Color = BookStrideTheme.forestGreen
    public var trackColor: Color = BookStrideTheme.warmBeige.opacity(0.35)
    public var useGradient: Bool = false
    public var showsGlow: Bool = false
    public var centerContent: () -> CenterContent
    
    public init(
        progress: Double,
        lineWidth: CGFloat = 14,
        strokeColor: Color = BookStrideTheme.forestGreen,
        trackColor: Color = BookStrideTheme.warmBeige.opacity(0.35),
        useGradient: Bool = false,
        showsGlow: Bool = false,
        @ViewBuilder centerContent: @escaping () -> CenterContent
    ) {
        self.progress = progress
        self.lineWidth = lineWidth
        self.strokeColor = strokeColor
        self.trackColor = trackColor
        self.useGradient = useGradient
        self.showsGlow = showsGlow
        self.centerContent = centerContent
    }
    
    private var ringGradient: AngularGradient {
        AngularGradient(
            gradient: Gradient(stops: [
                .init(color: strokeColor, location: 0.0),
                .init(color: BookStrideTheme.forestGreenLight, location: 0.55),
                .init(color: BookStrideTheme.streakAmber, location: 0.92),
                .init(color: strokeColor, location: 1.0)
            ]),
            center: .center,
            startAngle: .degrees(-90),
            endAngle: .degrees(270)
        )
    }
    
    public var body: some View {
        let clampedProgress = CGFloat(min(max(progress, 0.0), 1.0))
        let completedGlow = showsGlow && progress >= 1.0
        
        ZStack {
            // Track
            Circle()
                .stroke(trackColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            
            // Progress Stroke
            if useGradient {
                Circle()
                    .trim(from: 0.0, to: clampedProgress)
                    .stroke(
                        ringGradient,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(Angle(degrees: -90))
                    .shadow(color: BookStrideTheme.streakAmber.opacity(completedGlow ? 0.35 : 0.12), radius: completedGlow ? 8 : 3, x: 0, y: 2)
                    .animation(BookStrideMotion.gentle, value: progress)
            } else {
                Circle()
                    .trim(from: 0.0, to: clampedProgress)
                    .stroke(
                        strokeColor,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(Angle(degrees: -90))
                    .shadow(color: strokeColor.opacity(completedGlow ? 0.32 : 0.0), radius: completedGlow ? 8 : 0, x: 0, y: 2)
                    .animation(BookStrideMotion.gentle, value: progress)
            }
            
            centerContent()
                .contentTransition(.numericText())
        }
        .padding(lineWidth / 2)
    }
}

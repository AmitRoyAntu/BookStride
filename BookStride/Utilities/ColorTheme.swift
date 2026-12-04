//
//  ColorTheme.swift
//  BookStride
//
//  Adaptive design system for the BookStride reading journal aesthetic.
//  Supports user-selectable Studio Themes across Light and Dark modes,
//  atmospheric canvas washes, and a three-tier surface depth hierarchy.
//

import SwiftUI
#if canImport(UIKit)
import UIKit

private func dynamicAdaptiveColor(pair: AdaptiveStudioColorPair) -> Color {
    let mode = StudioThemeManager.shared.appearanceMode
    if mode == .light {
        let c = pair.light
        return Color(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, opacity: c.alpha)
    } else if mode == .dark {
        let c = pair.dark
        return Color(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, opacity: c.alpha)
    }
    return Color(uiColor: UIColor { trait in
        let c = trait.userInterfaceStyle == .dark ? pair.dark : pair.light
        return UIColor(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, alpha: c.alpha)
    })
}
#elseif canImport(AppKit)
import AppKit

private func dynamicAdaptiveColor(pair: AdaptiveStudioColorPair) -> Color {
    let mode = StudioThemeManager.shared.appearanceMode
    if mode == .light {
        let c = pair.light
        return Color(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, opacity: c.alpha)
    } else if mode == .dark {
        let c = pair.dark
        return Color(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, opacity: c.alpha)
    }
    return Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? pair.dark : pair.light
        return NSColor(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, alpha: c.alpha)
    }))
}
#else
private func dynamicAdaptiveColor(pair: AdaptiveStudioColorPair) -> Color {
    let c = StudioThemeManager.shared.appearanceMode == .dark ? pair.dark : pair.light
    return Color(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, opacity: c.alpha)
}
#endif

public extension BookStrideAppearanceMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public final class StudioThemeManager: ObservableObject {
    public static let shared = StudioThemeManager()
    
    @Published public var currentTheme: BookStrideStudioTheme {
        didSet {
            guard currentTheme != oldValue else { return }
            UserDefaults.standard.set(currentTheme.rawValue, forKey: BookStrideStudioTheme.storageKey)
        }
    }
    
    @Published public var appearanceMode: BookStrideAppearanceMode {
        didSet {
            guard appearanceMode != oldValue else { return }
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: BookStrideAppearanceMode.storageKey)
        }
    }
    
    private init() {
        let saved = UserDefaults.standard.string(forKey: BookStrideStudioTheme.storageKey)
        self.currentTheme = BookStrideStudioTheme.resolve(from: saved)
        
        let savedAppearance = UserDefaults.standard.string(forKey: BookStrideAppearanceMode.storageKey)
        self.appearanceMode = BookStrideAppearanceMode.resolve(from: savedAppearance)
    }
    
    public func select(_ theme: BookStrideStudioTheme) {
        currentTheme = theme
    }
    
    public func setAppearance(_ mode: BookStrideAppearanceMode) {
        appearanceMode = mode
    }
    
    public func toggleDarkMode(currentlyDark: Bool) {
        appearanceMode = currentlyDark ? .light : .dark
    }
}

private struct BookStrideThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: BookStrideStudioTheme = .warmForest
}

public extension EnvironmentValues {
    var bookStrideStudioTheme: BookStrideStudioTheme {
        get { self[BookStrideThemeEnvironmentKey.self] }
        set { self[BookStrideThemeEnvironmentKey.self] = newValue }
    }
}

public enum BookStrideTheme {
    private static var activeTokens: StudioPaletteTokens {
        StudioThemeManager.shared.currentTheme.tokens
    }
    
    // Dynamic Primary Text: deep ink in light mode, crisp warm cream-white in dark mode
    public static var deepCharcoal: Color {
        dynamicAdaptiveColor(pair: activeTokens.primaryText)
    }
    
    // Dynamic Secondary Text: muted slate in light mode, readable warm gray in dark mode
    public static var mutedSlate: Color {
        dynamicAdaptiveColor(pair: activeTokens.secondaryText)
    }
    
    // Dynamic Card Surface: pure/warm paper in light mode, elevated charcoal surface in dark mode
    public static var cardLight: Color {
        dynamicAdaptiveColor(pair: activeTokens.cardSurface)
    }
    public static let cardDark = Color(red: 38/255, green: 36/255, blue: 33/255)
    
    // Hero Top & Bottom Surfaces for subtle tactile elevation gradients
    public static var heroTopSurface: Color {
        dynamicAdaptiveColor(pair: activeTokens.heroTopSurface)
    }
    
    public static var heroBottomSurface: Color {
        dynamicAdaptiveColor(pair: activeTokens.heroBottomSurface)
    }
    
    // Tinted borderless inset surface for nested metric strips
    public static var insetSurface: Color {
        dynamicAdaptiveColor(pair: activeTokens.insetSurface)
    }
    
    // Dynamic Card Border
    public static var borderLight: Color {
        dynamicAdaptiveColor(pair: activeTokens.cardBorder)
    }
    public static let borderDark = Color(red: 58/255, green: 55/255, blue: 50/255)
    
    // Dynamic Canvas Background
    public static var warmIvory: Color {
        dynamicAdaptiveColor(pair: activeTokens.canvasBackground)
    }
    public static let darkCharcoal = Color(red: 24/255, green: 23/255, blue: 21/255)
    
    // Dynamic Primary & Secondary Accents
    public static var forestGreen: Color {
        dynamicAdaptiveColor(pair: activeTokens.accentPrimary)
    }
    
    public static var forestGreenLight: Color {
        dynamicAdaptiveColor(pair: activeTokens.accentSecondary)
    }
    
    // Secondary accent: warm beige / sand
    public static var warmBeige: Color {
        dynamicAdaptiveColor(pair: activeTokens.warmSand)
    }
    public static let sandDark = Color(red: 70/255, green: 65/255, blue: 57/255)
    
    // High-contrast text helpers
    public static let lightText = Color(red: 245/255, green: 243/255, blue: 238/255)
    public static let lightMutedText = Color(red: 185/255, green: 180/255, blue: 172/255)
    
    // Highlight / streak amber
    public static var streakAmber: Color {
        dynamicAdaptiveColor(pair: activeTokens.highlightAmber)
    }
    
    // Book cover palette presets
    public static let bookCoverColors: [String: Color] = [
        "forest": Color(red: 45/255, green: 90/255, blue: 67/255),
        "terracotta": Color(red: 184/255, green: 91/255, blue: 71/255),
        "navy": Color(red: 41/255, green: 67/255, blue: 92/255),
        "slate": Color(red: 88/255, green: 96/255, blue: 105/255),
        "burgundy": Color(red: 122/255, green: 46/255, blue: 60/255),
        "sage": Color(red: 104/255, green: 133/255, blue: 112/255),
        "gold": Color(red: 191/255, green: 147/255, blue: 63/255),
        "plum": Color(red: 94/255, green: 61/255, blue: 90/255)
    ]
    
    public static func swatchColors(for theme: BookStrideStudioTheme, colorScheme: ColorScheme) -> (canvas: Color, card: Color, accent: Color, highlight: Color) {
        let t = theme.tokens
        let pick: (AdaptiveStudioColorPair) -> Color = { pair in
            let c = colorScheme == .dark ? pair.dark : pair.light
            return Color(red: c.red / 255, green: c.green / 255, blue: c.blue / 255, opacity: c.alpha)
        }
        return (
            canvas: pick(t.canvasBackground),
            card: pick(t.cardSurface),
            accent: pick(t.accentPrimary),
            highlight: pick(t.highlightAmber)
        )
    }
}

public enum BookStrideSurfaceTier: Sendable {
    case hero
    case standard
    case inset
}

// SwiftUI view extensions for consistent theming
public extension View {
    func BookStrideBackground() -> some View {
        self.modifier(BookStrideBackgroundModifier())
    }
    
    func BookStrideCardStyle(cornerRadius: CGFloat = 14) -> some View {
        self.modifier(BookStrideSurfaceModifier(tier: .standard, cornerRadius: cornerRadius))
    }
    
    func BookStrideSurface(_ tier: BookStrideSurfaceTier, cornerRadius: CGFloat = 16) -> some View {
        self.modifier(BookStrideSurfaceModifier(tier: tier, cornerRadius: cornerRadius))
    }
}

public struct BookStrideBackgroundModifier: ViewModifier {
    @ObservedObject private var themeManager = StudioThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    
    public func body(content: Content) -> some View {
        let tokens = themeManager.currentTheme.tokens
        let canvasColor = dynamicAdaptiveColor(pair: tokens.canvasBackground)
        let accentColor = dynamicAdaptiveColor(pair: tokens.accentPrimary)
        let highlightColor = dynamicAdaptiveColor(pair: tokens.highlightAmber)
        let sandColor = dynamicAdaptiveColor(pair: tokens.warmSand)
        
        content
            .background {
                ZStack {
                    canvasColor
                    
                    // Subtle warm atmospheric top-trailing wash
                    RadialGradient(
                        colors: [
                            accentColor.opacity(colorScheme == .dark ? 0.14 : 0.085),
                            Color.clear
                        ],
                        center: .topTrailing,
                        startRadius: 20,
                        endRadius: 560
                    )
                    
                    // Secondary lower-leading paper warmth wash
                    RadialGradient(
                        colors: [
                            highlightColor.opacity(colorScheme == .dark ? 0.08 : 0.055),
                            sandColor.opacity(colorScheme == .dark ? 0.04 : 0.05),
                            Color.clear
                        ],
                        center: .bottomLeading,
                        startRadius: 20,
                        endRadius: 620
                    )
                }
                .ignoresSafeArea()
            }
    }
}

public struct BookStrideSurfaceModifier: ViewModifier {
    var tier: BookStrideSurfaceTier
    var cornerRadius: CGFloat
    @ObservedObject private var themeManager = StudioThemeManager.shared
    @Environment(\.colorScheme) var colorScheme
    
    public func body(content: Content) -> some View {
        let tokens = themeManager.currentTheme.tokens
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        
        switch tier {
        case .hero:
            let topColor = dynamicAdaptiveColor(pair: tokens.heroTopSurface)
            let bottomColor = dynamicAdaptiveColor(pair: tokens.heroBottomSurface)
            let borderColor = dynamicAdaptiveColor(pair: tokens.cardBorder)
            let accentColor = dynamicAdaptiveColor(pair: tokens.accentPrimary)
            
            content
                .background(
                    shape.fill(
                        LinearGradient(
                            colors: [topColor, bottomColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .overlay(
                    shape.stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.14 : 0.85),
                                borderColor
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(
                    color: (colorScheme == .dark ? Color.black : accentColor)
                        .opacity(colorScheme == .dark ? 0.42 : 0.08),
                    radius: 14,
                    x: 0,
                    y: 6
                )
            
        case .standard:
            let cardColor = dynamicAdaptiveColor(pair: tokens.cardSurface)
            let borderColor = dynamicAdaptiveColor(pair: tokens.cardBorder)
            
            content
                .background(shape.fill(cardColor))
                .overlay(shape.stroke(borderColor, lineWidth: 1))
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.045),
                    radius: 7,
                    x: 0,
                    y: 2
                )
            
        case .inset:
            let insetColor = dynamicAdaptiveColor(pair: tokens.insetSurface)
            let borderColor = dynamicAdaptiveColor(pair: tokens.cardBorder)
            
            content
                .background(shape.fill(insetColor.opacity(colorScheme == .dark ? 0.88 : 0.72)))
                .overlay(shape.stroke(borderColor.opacity(0.55), lineWidth: 0.75))
        }
    }
}

extension Color {
    public init(hex: String) {
        let cleanHex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleanHex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch cleanHex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 45, 90, 67)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

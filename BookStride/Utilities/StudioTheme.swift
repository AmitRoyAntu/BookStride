//
//  StudioTheme.swift
//  BookStride
//
//  Pure-Swift studio theme definitions and adaptive RGB token sets.
//  Shared safely across the app, widgets, extensions, and automated test suite.
//

import Foundation

public struct StudioRGBAComponents: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double
    
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public struct AdaptiveStudioColorPair: Equatable, Sendable {
    public let light: StudioRGBAComponents
    public let dark: StudioRGBAComponents
    
    public init(light: StudioRGBAComponents, dark: StudioRGBAComponents) {
        self.light = light
        self.dark = dark
    }
}

public struct StudioPaletteTokens: Equatable, Sendable {
    public let primaryText: AdaptiveStudioColorPair
    public let secondaryText: AdaptiveStudioColorPair
    public let cardSurface: AdaptiveStudioColorPair
    public let heroTopSurface: AdaptiveStudioColorPair
    public let heroBottomSurface: AdaptiveStudioColorPair
    public let insetSurface: AdaptiveStudioColorPair
    public let cardBorder: AdaptiveStudioColorPair
    public let canvasBackground: AdaptiveStudioColorPair
    public let accentPrimary: AdaptiveStudioColorPair
    public let accentSecondary: AdaptiveStudioColorPair
    public let warmSand: AdaptiveStudioColorPair
    public let highlightAmber: AdaptiveStudioColorPair
}

public enum BookStrideAppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case light = "light"
    case dark = "dark"
    
    public static let storageKey = "BookStride_appearanceMode"
    
    public var id: String { rawValue }
    
    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    
    public var iconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }
    
    public static func resolve(from rawValue: String?) -> BookStrideAppearanceMode {
        guard let rawValue, let mode = BookStrideAppearanceMode(rawValue: rawValue) else {
            return .system
        }
        return mode
    }
}

public enum BookStrideStudioTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case warmForest = "warmForest"
    case sepiaTerracotta = "sepiaTerracotta"
    case eveningCopper = "eveningCopper"
    case botanicalSage = "botanicalSage"
    
    public static let storageKey = "BookStride_studioTheme"
    
    public var id: String { rawValue }
    
    public var displayName: String {
        switch self {
        case .warmForest: return "Warm Paper & Forest"
        case .sepiaTerracotta: return "Sepia Study & Terracotta"
        case .eveningCopper: return "Evening Ink & Copper"
        case .botanicalSage: return "Botanical Moss & Plum"
        }
    }
    
    public var subtitle: String {
        switch self {
        case .warmForest: return "Classic ivory journal paper & pine ink"
        case .sepiaTerracotta: return "Sunlit parchment & warm clay accent"
        case .eveningCopper: return "Crisp linen study & burnished copper"
        case .botanicalSage: return "Alabaster conservatory & sage green"
        }
    }
    
    public static func resolve(from rawValue: String?) -> BookStrideStudioTheme {
        guard let rawValue, let theme = BookStrideStudioTheme(rawValue: rawValue) else {
            return .warmForest
        }
        return theme
    }
    
    public var tokens: StudioPaletteTokens {
        switch self {
        case .warmForest:
            return StudioPaletteTokens(
                primaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 35, green: 33, blue: 30),
                    dark: StudioRGBAComponents(red: 245, green: 243, blue: 238)
                ),
                secondaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 110, green: 106, blue: 98),
                    dark: StudioRGBAComponents(red: 185, green: 180, blue: 172)
                ),
                cardSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 255, green: 255, blue: 255),
                    dark: StudioRGBAComponents(red: 38, green: 36, blue: 33)
                ),
                heroTopSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 255, green: 255, blue: 255),
                    dark: StudioRGBAComponents(red: 45, green: 42, blue: 38)
                ),
                heroBottomSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 247, green: 245, blue: 239),
                    dark: StudioRGBAComponents(red: 34, green: 32, blue: 29)
                ),
                insetSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 242, green: 238, blue: 229),
                    dark: StudioRGBAComponents(red: 48, green: 45, blue: 41)
                ),
                cardBorder: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 232, green: 228, blue: 220),
                    dark: StudioRGBAComponents(red: 58, green: 55, blue: 50)
                ),
                canvasBackground: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 249, green: 248, blue: 245),
                    dark: StudioRGBAComponents(red: 24, green: 23, blue: 21)
                ),
                accentPrimary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 45, green: 90, blue: 67),
                    dark: StudioRGBAComponents(red: 88, green: 158, blue: 118)
                ),
                accentSecondary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 75, green: 130, blue: 100),
                    dark: StudioRGBAComponents(red: 115, green: 185, blue: 145)
                ),
                warmSand: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 216, green: 206, blue: 191),
                    dark: StudioRGBAComponents(red: 75, green: 70, blue: 62)
                ),
                highlightAmber: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 217, green: 130, blue: 43),
                    dark: StudioRGBAComponents(red: 240, green: 155, blue: 65)
                )
            )
            
        case .sepiaTerracotta:
            return StudioPaletteTokens(
                primaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 44, green: 34, blue: 29),
                    dark: StudioRGBAComponents(red: 246, green: 240, blue: 233)
                ),
                secondaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 118, green: 102, blue: 91),
                    dark: StudioRGBAComponents(red: 188, green: 174, blue: 163)
                ),
                cardSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 254, green: 251, blue: 246),
                    dark: StudioRGBAComponents(red: 42, green: 35, blue: 32)
                ),
                heroTopSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 255, green: 253, blue: 249),
                    dark: StudioRGBAComponents(red: 50, green: 41, blue: 37)
                ),
                heroBottomSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 244, green: 235, blue: 222),
                    dark: StudioRGBAComponents(red: 37, green: 30, blue: 27)
                ),
                insetSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 239, green: 229, blue: 215),
                    dark: StudioRGBAComponents(red: 52, green: 43, blue: 39)
                ),
                cardBorder: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 227, green: 216, blue: 200),
                    dark: StudioRGBAComponents(red: 66, green: 56, blue: 51)
                ),
                canvasBackground: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 247, green: 242, blue: 233),
                    dark: StudioRGBAComponents(red: 27, green: 22, blue: 20)
                ),
                accentPrimary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 168, green: 79, blue: 58),
                    dark: StudioRGBAComponents(red: 218, green: 118, blue: 92)
                ),
                accentSecondary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 198, green: 110, blue: 86),
                    dark: StudioRGBAComponents(red: 235, green: 148, blue: 122)
                ),
                warmSand: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 219, green: 203, blue: 182),
                    dark: StudioRGBAComponents(red: 82, green: 68, blue: 60)
                ),
                highlightAmber: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 206, green: 136, blue: 48),
                    dark: StudioRGBAComponents(red: 238, green: 162, blue: 74)
                )
            )
            
        case .eveningCopper:
            return StudioPaletteTokens(
                primaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 26, green: 33, blue: 42),
                    dark: StudioRGBAComponents(red: 238, green: 242, blue: 247)
                ),
                secondaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 98, green: 108, blue: 120),
                    dark: StudioRGBAComponents(red: 164, green: 176, blue: 190)
                ),
                cardSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 255, green: 255, blue: 255),
                    dark: StudioRGBAComponents(red: 29, green: 34, blue: 42)
                ),
                heroTopSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 255, green: 255, blue: 255),
                    dark: StudioRGBAComponents(red: 36, green: 42, blue: 52)
                ),
                heroBottomSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 239, green: 243, blue: 248),
                    dark: StudioRGBAComponents(red: 25, green: 30, blue: 37)
                ),
                insetSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 234, green: 239, blue: 245),
                    dark: StudioRGBAComponents(red: 39, green: 46, blue: 57)
                ),
                cardBorder: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 218, green: 224, blue: 232),
                    dark: StudioRGBAComponents(red: 50, green: 58, blue: 70)
                ),
                canvasBackground: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 245, green: 247, blue: 249),
                    dark: StudioRGBAComponents(red: 18, green: 22, blue: 28)
                ),
                accentPrimary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 42, green: 73, blue: 102),
                    dark: StudioRGBAComponents(red: 104, green: 158, blue: 204)
                ),
                accentSecondary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 76, green: 114, blue: 148),
                    dark: StudioRGBAComponents(red: 138, green: 184, blue: 224)
                ),
                warmSand: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 206, green: 214, blue: 224),
                    dark: StudioRGBAComponents(red: 60, green: 70, blue: 84)
                ),
                highlightAmber: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 196, green: 130, blue: 58),
                    dark: StudioRGBAComponents(red: 222, green: 154, blue: 82)
                )
            )
            
        case .botanicalSage:
            return StudioPaletteTokens(
                primaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 32, green: 38, blue: 33),
                    dark: StudioRGBAComponents(red: 240, green: 245, blue: 241)
                ),
                secondaryText: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 100, green: 110, blue: 101),
                    dark: StudioRGBAComponents(red: 172, green: 184, blue: 174)
                ),
                cardSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 254, green: 255, blue: 253),
                    dark: StudioRGBAComponents(red: 33, green: 40, blue: 35)
                ),
                heroTopSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 255, green: 255, blue: 254),
                    dark: StudioRGBAComponents(red: 39, green: 48, blue: 42)
                ),
                heroBottomSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 238, green: 243, blue: 236),
                    dark: StudioRGBAComponents(red: 29, green: 35, blue: 31)
                ),
                insetSurface: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 233, green: 239, blue: 231),
                    dark: StudioRGBAComponents(red: 43, green: 52, blue: 46)
                ),
                cardBorder: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 220, green: 228, blue: 217),
                    dark: StudioRGBAComponents(red: 52, green: 63, blue: 55)
                ),
                canvasBackground: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 246, green: 248, blue: 244),
                    dark: StudioRGBAComponents(red: 20, green: 25, blue: 22)
                ),
                accentPrimary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 74, green: 112, blue: 88),
                    dark: StudioRGBAComponents(red: 122, green: 172, blue: 138)
                ),
                accentSecondary: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 108, green: 146, blue: 120),
                    dark: StudioRGBAComponents(red: 152, green: 196, blue: 166)
                ),
                warmSand: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 208, green: 218, blue: 204),
                    dark: StudioRGBAComponents(red: 64, green: 76, blue: 67)
                ),
                highlightAmber: AdaptiveStudioColorPair(
                    light: StudioRGBAComponents(red: 174, green: 102, blue: 128),
                    dark: StudioRGBAComponents(red: 214, green: 142, blue: 168)
                )
            )
        }
    }
}

//
//  StudioThemeTests.swift
//  BookStrideTests
//
//  Unit tests for BookStrideStudioTheme token integrity, resolution, and defaults.
//

import Foundation

public enum StudioThemeTests {
    public static func runAllTests() {
        print("▶ Running StudioThemeTests...")
        testDefaultResolutionAndFallbacks()
        testAllThemesHaveDistinctValidRGBTokens()
        testAppearanceModeResolution()
        print("✅ StudioThemeTests passed successfully.\n")
    }
    
    private static func testDefaultResolutionAndFallbacks() {
        assert(BookStrideStudioTheme.resolve(from: nil) == .warmForest, "Nil rawValue should default to .warmForest")
        assert(BookStrideStudioTheme.resolve(from: "invalid_theme") == .warmForest, "Unknown rawValue should fall back to .warmForest")
        for theme in BookStrideStudioTheme.allCases {
            assert(BookStrideStudioTheme.resolve(from: theme.rawValue) == theme, "Valid rawValue should resolve back to \(theme.rawValue)")
            assert(!theme.displayName.isEmpty, "Display name must not be empty")
            assert(!theme.subtitle.isEmpty, "Subtitle must not be empty")
        }
    }
    
    private static func testAllThemesHaveDistinctValidRGBTokens() {
        var accentPairs: [String] = []
        for theme in BookStrideStudioTheme.allCases {
            let tokens = theme.tokens
            let pairs = [
                tokens.primaryText,
                tokens.secondaryText,
                tokens.cardSurface,
                tokens.heroTopSurface,
                tokens.heroBottomSurface,
                tokens.insetSurface,
                tokens.cardBorder,
                tokens.canvasBackground,
                tokens.accentPrimary,
                tokens.accentSecondary,
                tokens.warmSand,
                tokens.highlightAmber
            ]
            for pair in pairs {
                for comp in [pair.light, pair.dark] {
                    assert(comp.red >= 0 && comp.red <= 255, "Red out of 0...255 range")
                    assert(comp.green >= 0 && comp.green <= 255, "Green out of 0...255 range")
                    assert(comp.blue >= 0 && comp.blue <= 255, "Blue out of 0...255 range")
                    assert(comp.alpha > 0 && comp.alpha <= 1.0, "Alpha out of (0, 1] range")
                }
            }
            let signature = "\(tokens.accentPrimary.light.red),\(tokens.accentPrimary.light.green),\(tokens.accentPrimary.light.blue)"
            assert(!accentPairs.contains(signature), "Studio themes should have distinct primary accents")
            accentPairs.append(signature)
        }
    }
    
    private static func testAppearanceModeResolution() {
        assert(BookStrideAppearanceMode.resolve(from: nil) == .system, "Nil rawValue should default to .system")
        assert(BookStrideAppearanceMode.resolve(from: "invalid") == .system, "Invalid rawValue should fall back to .system")
        assert(BookStrideAppearanceMode.resolve(from: "dark") == .dark, "Dark rawValue should resolve to .dark")
        assert(BookStrideAppearanceMode.resolve(from: "light") == .light, "Light rawValue should resolve to .light")
        for mode in BookStrideAppearanceMode.allCases {
            assert(BookStrideAppearanceMode.resolve(from: mode.rawValue) == mode)
            assert(!mode.displayName.isEmpty)
            assert(!mode.iconName.isEmpty)
        }
    }
}

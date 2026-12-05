//
//  AppNavigationSplitView.swift
//  BookStride
//
//  Adaptive collapsible sidebar navigation designed for iPadOS and macOS.
//  Collapses smoothly into an icon-only navigation rail when closed.
//

import SwiftUI

public enum NavigationSection: String, CaseIterable, Identifiable {
    case today = "Today"
    case library = "Library"
    case insights = "Insights"
    case journal = "Journal"
    case settings = "Settings"
    
    public var id: String { rawValue }
    
    public var iconName: String {
        switch self {
        case .today: return "sun.max"
        case .library: return "books.vertical"
        case .insights: return "chart.bar.xaxis"
        case .journal: return "quote.opening"
        case .settings: return "gearshape"
        }
    }
    
    public var activeIconName: String {
        switch self {
        case .today: return "sun.max.fill"
        case .library: return "books.vertical.fill"
        case .insights: return "chart.bar.xaxis"
        case .journal: return "quote.opening"
        case .settings: return "gearshape.fill"
        }
    }
}

public struct AppNavigationSplitView: View {
    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @AppStorage("BookStride_isSidebarCollapsed") private var isSidebarCollapsed: Bool = false
    @ObservedObject private var timerService = ReadingTimerService.shared
    @ObservedObject private var themeManager = StudioThemeManager.shared
    @ObservedObject private var readerCoordinator = ReaderPresentationCoordinator.shared
    
    @State private var selectedSection: NavigationSection = .today
    @State private var hoveredSection: NavigationSection? = nil
    
    private let expandedWidth: CGFloat = 236
    private let collapsedWidth: CGFloat = 72
    
    public init() {}
    
    private var useCompactTabLayout: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return false
        #endif
    }
    
    public var body: some View {
        ZStack {
            Group {
                if useCompactTabLayout {
                    compactTabView
                } else {
                    collapsibleSidebarLayout
                }
            }
            .tint(BookStrideTheme.forestGreen)
            .preferredColorScheme(themeManager.appearanceMode.colorScheme)
            .environment(\.bookStrideStudioTheme, themeManager.currentTheme)
            .animation(.easeInOut(duration: 0.25), value: themeManager.currentTheme)
            .animation(.easeInOut(duration: 0.25), value: themeManager.appearanceMode)
            .onChange(of: timerService.shouldOpenTimerModal) { _, shouldOpen in
                if shouldOpen {
                    selectedSection = .today
                }
            }
            .onChange(of: timerService.shouldTriggerBookPicker) { _, shouldTrigger in
                if shouldTrigger {
                    selectedSection = .today
                }
            }
            #if os(macOS)
            .allowsHitTesting(readerCoordinator.activeBook == nil)
            .accessibilityHidden(readerCoordinator.activeBook != nil)
            #endif

            #if os(macOS)
            if let readerBook = readerCoordinator.activeBook {
                BookReaderContainerView(book: readerBook)
                    .id(readerBook.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                    .zIndex(200)
            }
            #endif
        }
        #if os(macOS)
        .toolbar(readerCoordinator.activeBook == nil ? .visible : .hidden, for: .windowToolbar)
        #endif
    }
    
    // MARK: - Regular Width: Collapsible Sidebar + Detail
    
    private var collapsibleSidebarLayout: some View {
        HStack(spacing: 0) {
            sidebarRail
            
            Rectangle()
                .fill(BookStrideTheme.borderLight)
                .frame(width: 1)
                .ignoresSafeArea(.container, edges: .vertical)
            
            NavigationStack {
                detailContent(for: selectedSection)
            }
            .id(selectedSection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .BookStrideBackground()
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isSidebarCollapsed)
    }
    
    private var sidebarRail: some View {
        VStack(alignment: isSidebarCollapsed ? .center : .leading, spacing: 0) {
            sidebarHeader
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
                .padding(.horizontal, isSidebarCollapsed ? 12 : 16)
                .padding(.bottom, 12)
            
            VStack(spacing: 6) {
                ForEach(NavigationSection.allCases) { section in
                    sidebarButton(for: section)
                }
            }
            .padding(.horizontal, isSidebarCollapsed ? 10 : 12)
            
            Spacer()
            
            Divider()
                .overlay(BookStrideTheme.borderLight)
                .padding(.horizontal, isSidebarCollapsed ? 12 : 16)
                .padding(.bottom, 10)
            
            darkModeToggleButton
                .padding(.horizontal, isSidebarCollapsed ? 10 : 12)
                .padding(.bottom, 16)
        }
        .frame(width: isSidebarCollapsed ? collapsedWidth : expandedWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(BookStrideTheme.cardLight.opacity(0.75).ignoresSafeArea(.container, edges: .vertical))
    }
    
    @ViewBuilder
    private var sidebarHeader: some View {
        if isSidebarCollapsed {
            VStack(spacing: 12) {
                Image("BookStrideLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(BookStrideTheme.borderLight.opacity(0.8), lineWidth: 0.75)
                    )
                    .help("BookStride")
                
                collapseToggleButton
            }
            .padding(.top, 16)
            .padding(.bottom, 14)
        } else {
            HStack(alignment: .center, spacing: 10) {
                Image("BookStrideLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(BookStrideTheme.borderLight.opacity(0.8), lineWidth: 0.75)
                    )
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("BookStride")
                        .font(.system(.title3, design: .serif, weight: .bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .lineLimit(1)
                    
                    Text("Reading Tracker")
                        .font(.caption2.weight(.medium))
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .lineLimit(1)
                }
                
                Spacer(minLength: 4)
                
                collapseToggleButton
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 14)
        }
    }
    
    private var collapseToggleButton: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                isSidebarCollapsed.toggle()
            }
        } label: {
            Image(systemName: isSidebarCollapsed ? "sidebar.right" : "sidebar.left")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(BookStrideTheme.mutedSlate)
                .frame(width: 32, height: 32)
                .background(BookStrideTheme.warmIvory.opacity(0.9))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(BookStrideTheme.borderLight, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(isSidebarCollapsed ? "Expand Navigation Bar (⌘\\)" : "Collapse Navigation Bar (⌘\\)")
        .accessibilityLabel(isSidebarCollapsed ? "Expand navigation bar" : "Collapse navigation bar")
    }
    
    private func sidebarButton(for section: NavigationSection) -> some View {
        let isSelected = (selectedSection == section)
        let isHovered = (hoveredSection == section)
        let hasActiveTimerBadge = (section == .today && timerService.activeState != nil)
        
        return Button {
            selectedSection = section
        } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: isSelected ? section.activeIconName : section.iconName)
                        .font(.system(size: 17, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? BookStrideTheme.forestGreen : BookStrideTheme.mutedSlate)
                        .frame(width: 24, height: 24)
                    
                    if hasActiveTimerBadge && isSidebarCollapsed {
                        Circle()
                            .fill(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                            .frame(width: 7, height: 7)
                            .offset(x: 3, y: -2)
                    }
                }
                
                if !isSidebarCollapsed {
                    Text(section.rawValue)
                        .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        .foregroundColor(isSelected ? BookStrideTheme.deepCharcoal : BookStrideTheme.deepCharcoal.opacity(0.85))
                        .lineLimit(1)
                    
                    Spacer(minLength: 4)
                    
                    if hasActiveTimerBadge {
                        Circle()
                            .fill(timerService.isPaused ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                            .frame(width: 8, height: 8)
                    }
                }
            }
            .padding(.horizontal, isSidebarCollapsed ? 0 : 12)
            .frame(width: isSidebarCollapsed ? 48 : nil, height: 44)
            .frame(maxWidth: isSidebarCollapsed ? 48 : .infinity, alignment: isSidebarCollapsed ? .center : .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isSelected
                        ? BookStrideTheme.forestGreen.opacity(0.14)
                        : (isHovered ? BookStrideTheme.borderLight.opacity(0.45) : Color.clear)
                    )
            )
            .overlay(alignment: .leading) {
                if isSelected && !isSidebarCollapsed {
                    Capsule()
                        .fill(BookStrideTheme.forestGreen)
                        .frame(width: 3, height: 22)
                        .padding(.leading, 3)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredSection = hovering ? section : (hoveredSection == section ? nil : hoveredSection)
        }
        .help(section.rawValue)
        .accessibilityLabel(section.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    
    private var darkModeToggleButton: some View {
        let isCurrentlyDark = (colorScheme == .dark)
        
        return Button {
            withAnimation(BookStrideMotion.snappy) {
                themeManager.toggleDarkMode(currentlyDark: isCurrentlyDark)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isCurrentlyDark ? "sun.max.fill" : "moon.stars.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isCurrentlyDark ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                    .frame(width: 24, height: 24)
                
                if !isSidebarCollapsed {
                    Text(isCurrentlyDark ? "Light Mode" : "Dark Mode")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                        .lineLimit(1)
                    
                    Spacer(minLength: 4)
                    
                    Text(themeManager.appearanceMode == .system ? "Auto" : (isCurrentlyDark ? "Dark" : "Light"))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(BookStrideTheme.mutedSlate)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .BookStrideSurface(.inset, cornerRadius: 8)
                }
            }
            .padding(.horizontal, isSidebarCollapsed ? 0 : 12)
            .frame(width: isSidebarCollapsed ? 48 : nil, height: 42)
            .frame(maxWidth: isSidebarCollapsed ? 48 : .infinity, alignment: isSidebarCollapsed ? .center : .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(BookStrideTheme.insetSurface.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(BookStrideTheme.borderLight.opacity(0.6), lineWidth: 0.75)
            )
        }
        .buttonStyle(TactileCardButtonStyle())
        .bookStrideInteractiveHover(lift: -1)
        .help(isCurrentlyDark ? "Switch to Light Mode" : "Switch to Dark Mode")
        .accessibilityLabel(isCurrentlyDark ? "Switch to Light Mode" : "Switch to Dark Mode")
    }
    
    // MARK: - Compact Width Fallback (iPhone / Narrow Slide Over)
    
    private var compactTabView: some View {
        TabView(selection: $selectedSection) {
            ForEach(NavigationSection.allCases) { section in
                NavigationStack {
                    detailContent(for: section)
                }
                .id(section == .settings ? section.rawValue : "\(section.rawValue)-\(themeManager.currentTheme.rawValue)-\(themeManager.appearanceMode.rawValue)")
                .tabItem {
                    Label(section.rawValue, systemImage: section.iconName)
                }
                .tag(section)
            }
        }
    }
    
    @ViewBuilder
    private func detailContent(for section: NavigationSection) -> some View {
        switch section {
        case .today:
            TodayDashboardView()
        case .library:
            LibraryView()
        case .insights:
            InsightsView()
        case .journal:
            JournalView()
        case .settings:
            SettingsView()
        }
    }
}


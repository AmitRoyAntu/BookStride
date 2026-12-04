//
//  QuickPageStepperControl.swift
//  BookStride
//
//  Tactile zero-typing page stepper pills and slider for updating book progress.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct QuickPageStepperControl: View {
    @Binding public var page: Int
    public var minPage: Int
    public var maxPage: Int?
    public var compact: Bool
    public var onPageChange: ((Int) -> Void)?
    
    public init(
        page: Binding<Int>,
        minPage: Int = 0,
        maxPage: Int? = nil,
        compact: Bool = false,
        onPageChange: ((Int) -> Void)? = nil
    ) {
        self._page = page
        self.minPage = max(0, minPage)
        self.maxPage = maxPage
        self.compact = compact
        self.onPageChange = onPageChange
    }
    
    private var stepDeltas: [Int] {
        compact ? [-1, 1, 5, 10] : [-1, 1, 5, 10, 25]
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack(spacing: compact ? 6 : 8) {
                ForEach(stepDeltas, id: \.self) { delta in
                    stepButton(delta: delta)
                }
            }
            
            if !compact, let maxVal = maxPage, maxVal > minPage {
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { Double(min(max(page, minPage), maxVal)) },
                            set: { newVal in
                                let rounded = Int(newVal.rounded())
                                if rounded != page {
                                    page = rounded
                                    onPageChange?(rounded)
                                }
                            }
                        ),
                        in: Double(minPage)...Double(maxVal),
                        step: 1
                    )
                    .tint(BookStrideTheme.forestGreen)
                    
                    HStack {
                        Text("p. \(minPage)")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(BookStrideTheme.mutedSlate)
                        Spacer()
                        Text("\(page) / \(maxVal)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundColor(BookStrideTheme.forestGreen)
                    }
                }
            }
        }
    }
    
    private func stepButton(delta: Int) -> some View {
        let candidate = clampedPage(page + delta)
        let isDisabled = candidate == page
        let isPositive = delta > 0
        let label = isPositive ? "+\(delta)" : "\(delta)"
        
        return Button {
            applyDelta(delta)
        } label: {
            Text(label)
                .font(.system(compact ? .caption2 : .caption, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(
                    isDisabled
                        ? BookStrideTheme.mutedSlate.opacity(0.45)
                        : (isPositive ? BookStrideTheme.forestGreen : BookStrideTheme.deepCharcoal)
                )
                .frame(maxWidth: compact ? nil : .infinity)
                .padding(.horizontal, compact ? 10 : 8)
                .padding(.vertical, compact ? 6 : 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isPositive && !isDisabled
                              ? BookStrideTheme.forestGreen.opacity(0.10)
                              : BookStrideTheme.cardLight)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            isPositive && !isDisabled
                                ? BookStrideTheme.forestGreen.opacity(0.32)
                                : BookStrideTheme.borderLight,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
    
    private func clampedPage(_ target: Int) -> Int {
        var bounded = max(minPage, target)
        if let maxPage {
            bounded = min(maxPage, bounded)
        }
        return bounded
    }
    
    private func applyDelta(_ delta: Int) {
        let updated = clampedPage(page + delta)
        guard updated != page else { return }
        page = updated
        #if canImport(UIKit) && !targetEnvironment(macCatalyst)
        let impact = UIImpactFeedbackGenerator(style: .light)
        impact.impactOccurred()
        #endif
        onPageChange?(updated)
    }
}

//
//  MonthlyActivityChart.swift
//  BookStride
//
//  Interactive Swift Charts bar chart showing monthly reading volume in hours.
//

import SwiftUI
import Charts

public struct MonthlyActivityChart: View {
    public var points: [MonthlyReadingPoint]
    
    @State private var selectedMonthLabel: String? = nil
    
    public init(points: [MonthlyReadingPoint]) {
        self.points = points
    }
    
    private var selectedPoint: MonthlyReadingPoint? {
        guard let selectedMonthLabel else { return nil }
        return points.first { $0.label == selectedMonthLabel }
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Monthly Volume")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("Tap or scrub monthly hours read")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                
                Spacer()
                
                if let active = selectedPoint {
                    Text("\(active.label) • \(String(format: "%.1f", active.hours))h")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .BookStrideSurface(.inset, cornerRadius: 10)
                }
            }
            
            if points.allSatisfy({ $0.hours == 0 }) {
                Text("No monthly data recorded yet.")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .frame(height: 180)
                    .frame(maxWidth: .infinity)
            } else {
                Chart {
                    if let active = selectedPoint {
                        RuleMark(x: .value("Month", active.label))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                            .foregroundStyle(BookStrideTheme.streakAmber.opacity(0.7))
                    }
                    
                    ForEach(points) { point in
                        let isSelected = selectedPoint?.id == point.id
                        BarMark(
                            x: .value("Month", point.label),
                            y: .value("Hours", point.hours)
                        )
                        .foregroundStyle(isSelected ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                        .opacity(selectedPoint == nil || isSelected ? 1.0 : 0.45)
                        .cornerRadius(6)
                    }
                }
                .chartXSelection(value: $selectedMonthLabel)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(BookStrideTheme.borderLight)
                        AxisValueLabel {
                            if let h = value.as(Double.self) {
                                Text("\(String(format: "%.1f", h))h")
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 200)
                .animation(BookStrideMotion.snappy, value: points.map(\.hours))
            }
        }
        .padding(20)
        .BookStrideSurface(.standard, cornerRadius: 16)
    }
}

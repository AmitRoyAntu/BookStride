//
//  WeeklyTrendChart.swift
//  BookStride
//
//  Interactive Swift Charts area and line chart displaying weekly reading momentum.
//

import SwiftUI
import Charts

public struct WeeklyTrendChart: View {
    public var points: [WeeklyReadingPoint]
    
    @State private var selectedWeekLabel: String? = nil
    
    public init(points: [WeeklyReadingPoint]) {
        self.points = points
    }
    
    private var selectedPoint: WeeklyReadingPoint? {
        guard let selectedWeekLabel else { return nil }
        return points.first { $0.label == selectedWeekLabel }
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Weekly Trend")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("Tap or scrub weekly reading minutes")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                
                Spacer()
                
                if let active = selectedPoint {
                    Text("\(active.label) • \(Int(active.minutes.rounded()))m")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundColor(BookStrideTheme.forestGreen)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .BookStrideSurface(.inset, cornerRadius: 10)
                }
            }
            
            if points.allSatisfy({ $0.minutes == 0 }) {
                Text("No weekly trend data yet.")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .frame(height: 180)
                    .frame(maxWidth: .infinity)
            } else {
                Chart {
                    if let active = selectedPoint {
                        RuleMark(x: .value("Week", active.label))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                            .foregroundStyle(BookStrideTheme.streakAmber.opacity(0.7))
                    }
                    
                    ForEach(points) { point in
                        AreaMark(
                            x: .value("Week", point.label),
                            y: .value("Minutes", point.minutes)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [BookStrideTheme.forestGreen.opacity(0.35), BookStrideTheme.forestGreen.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.monotone)
                        
                        LineMark(
                            x: .value("Week", point.label),
                            y: .value("Minutes", point.minutes)
                        )
                        .foregroundStyle(BookStrideTheme.forestGreen)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .interpolationMethod(.monotone)
                        
                        let isSelected = selectedPoint?.id == point.id
                        PointMark(
                            x: .value("Week", point.label),
                            y: .value("Minutes", point.minutes)
                        )
                        .foregroundStyle(isSelected ? BookStrideTheme.streakAmber : BookStrideTheme.forestGreen)
                        .symbolSize(isSelected ? 80 : 36)
                    }
                }
                .chartXSelection(value: $selectedWeekLabel)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                            .foregroundStyle(BookStrideTheme.borderLight)
                        AxisValueLabel {
                            if let min = value.as(Double.self) {
                                Text("\(Int(min))m")
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 200)
                .animation(BookStrideMotion.snappy, value: points.map(\.minutes))
            }
        }
        .padding(20)
        .BookStrideSurface(.standard, cornerRadius: 16)
    }
}

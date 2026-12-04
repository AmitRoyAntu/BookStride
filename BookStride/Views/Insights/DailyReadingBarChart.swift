//
//  DailyReadingBarChart.swift
//  BookStride
//
//  Interactive Swift Charts bar chart showing daily reading duration and goal threshold line.
//

import SwiftUI
import Charts

public struct DailyReadingBarChart: View {
    public var points: [DailyReadingPoint]
    public var goalMinutes: Double
    
    @State private var selectedDate: Date? = nil
    
    public init(points: [DailyReadingPoint], goalMinutes: Double = 30.0) {
        self.points = points
        self.goalMinutes = goalMinutes
    }
    
    private var selectedPoint: DailyReadingPoint? {
        guard let selectedDate else { return nil }
        return points.first {
            Calendar.current.isDate($0.date, inSameDayAs: selectedDate)
        }
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily Reading Activity")
                        .font(.system(.headline, design: .serif, weight: .bold))
                        .foregroundColor(BookStrideTheme.deepCharcoal)
                    Text("Tap or drag across days • \(Int(goalMinutes))m goal line")
                        .font(.caption)
                        .foregroundColor(BookStrideTheme.mutedSlate)
                }
                
                Spacer()
                
                if let active = selectedPoint {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(active.metGoal ? BookStrideTheme.forestGreen : BookStrideTheme.streakAmber)
                            .frame(width: 7, height: 7)
                        Text("\(Formatters.formatDate(active.date, style: .shortDate)) • \(Int(active.minutes.rounded()))m")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundColor(BookStrideTheme.deepCharcoal)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .BookStrideSurface(.inset, cornerRadius: 10)
                }
            }
            
            if points.allSatisfy({ $0.minutes == 0 }) {
                Text("No reading time recorded in the last 7 days.")
                    .font(.subheadline)
                    .foregroundColor(BookStrideTheme.mutedSlate)
                    .frame(height: 180)
                    .frame(maxWidth: .infinity)
            } else {
                Chart {
                    // Daily Goal Rule Line
                    RuleMark(y: .value("Goal", goalMinutes))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .foregroundStyle(BookStrideTheme.streakAmber)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Goal (\(Int(goalMinutes))m)")
                                .font(.caption2.weight(.medium))
                                .foregroundColor(BookStrideTheme.streakAmber)
                        }
                    
                    if let active = selectedPoint {
                        RuleMark(x: .value("Selected", active.date, unit: .day))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                            .foregroundStyle(BookStrideTheme.streakAmber.opacity(0.65))
                    }
                    
                    // Daily Bars
                    ForEach(points) { point in
                        let isSelected = selectedPoint?.id == point.id
                        BarMark(
                            x: .value("Day", point.date, unit: .day),
                            y: .value("Minutes", point.minutes)
                        )
                        .foregroundStyle(
                            isSelected
                            ? BookStrideTheme.streakAmber
                            : (point.metGoal
                               ? BookStrideTheme.forestGreen
                               : (point.minutes > 0 ? BookStrideTheme.forestGreenLight : BookStrideTheme.borderLight))
                        )
                        .opacity(selectedPoint == nil || isSelected ? 1.0 : 0.45)
                        .cornerRadius(5)
                    }
                }
                .chartXSelection(value: $selectedDate)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { value in
                        if let date = value.as(Date.self) {
                            AxisValueLabel {
                                Text(date, format: .dateTime.weekday(.abbreviated).day())
                                    .font(.caption2)
                            }
                        }
                    }
                }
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
                .frame(height: 220)
                .animation(BookStrideMotion.snappy, value: points.map(\.minutes))
            }
        }
        .padding(20)
        .BookStrideSurface(.standard, cornerRadius: 16)
    }
}

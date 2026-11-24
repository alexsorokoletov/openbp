// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Chart views. Only SwiftUI, Charts and BPKit: the same code renders in the app, on the Mac, and in previews.
import BPKit
import Charts
import SwiftUI

// MARK: - Charts

extension BPCategory {
    var title: String { name }

    var range: String {
        switch self {
        case .normal: "below 120 and below 80"
        case .elevated: "120–129 and below 80"
        case .stage1: "130–139 or 80–89"
        case .stage2: "140 or higher, or 90 or higher"
        }
    }

    var color: Color {
        switch self {
        case .normal: .green
        case .elevated: .yellow
        case .stage1: .orange
        case .stage2: .red
        }
    }
}

/// One measurement on a chart: the clean average of a session at its time.
struct ChartPoint: Identifiable {
    let id: String
    let date: Date
    let systolic: Int
    let diastolic: Int
    var category: BPCategory { BPCategory(systolic: systolic, diastolic: diastolic) }
}

// MARK: - Option A: range bars over time

/// One vertical bar per measurement, from the bottom number to the top number, colored by category.
/// Dashed guide lines at 120 / 130 (top) and 80 (bottom). Tap a bar: "128/82 · Stage 1 · Nov 21, 7:00 AM"
/// (the category is also in words, not only in color).
struct BPRangeBarChart: View {
    let points: [ChartPoint]
    let from: Date
    let to: Date
    @State private var selectedDate: Date?
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 260

    private var selected: ChartPoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                guide(130)
                guide(120)
                guide(80)
                ForEach(points) { p in
                    BarMark(x: .value("Time", p.date), yStart: .value("Bottom", p.diastolic), yEnd: .value("Top", p.systolic),
                            width: .fixed(8))
                        .foregroundStyle(p.category.color.opacity(selected == nil || selected?.id == p.id ? 1 : 0.35))
                        .clipShape(Capsule())
                    // Few bars: the numbers are printed on them, no tap needed.
                    if showValues || selected?.id == p.id {
                        PointMark(x: .value("Time", p.date), y: .value("Top", p.systolic))
                            .symbolSize(0)
                            .annotation(position: .top, spacing: 2) { valueLabel(p.systolic) }
                        PointMark(x: .value("Time", p.date), y: .value("Bottom", p.diastolic))
                            .symbolSize(0)
                            .annotation(position: .bottom, spacing: 2) { valueLabel(p.diastolic) }
                    }
                }
            }
            .chartXScale(domain: from...to)
            .chartYScale(domain: 50...180)
            // Guide values on the axis, outside the plot: labels never sit on top of the bars.
            .chartYAxis { AxisMarks(values: [50, 80, 120, 130, 160]) }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
            } }
            .chartYAxisLabel("mmHg")
            // A plain tap selects the nearest bar (in a scroll view, the chart's own selection needs a long press).
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { tap in
                            guard let plot = proxy.plotFrame else { return }
                            let x = tap.location.x - geo[plot].origin.x
                            guard let date: Date = proxy.value(atX: x) else { return }
                            let nearest = points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                            selectedDate = nearest?.id == selected?.id ? nil : nearest?.date
                        })
                }
            }
            .frame(minHeight: height)
            .accessibilityLabel("Blood pressure over time, one bar per measurement from bottom to top number")
            Group {
                if let p = selected {
                    Text("\(p.systolic) / \(p.diastolic) · \(p.category.title) · \(p.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))")
                } else if !showValues {
                    Text("Tap a bar to see its numbers.").foregroundStyle(.secondary)
                }
            }
            .font(.body.weight(.semibold))
        }
    }

    private var showValues: Bool { points.count <= 8 }

    private func valueLabel(_ value: Int) -> some View {
        // Capped: at accessibility sizes the numbers would cover each other and the axis (tap still shows them large).
        Text("\(value)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func guide(_ value: Int) -> some ChartContent {
        RuleMark(y: .value("Guide", value))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .foregroundStyle(Color.secondary)
    }
}

// MARK: - Option B: category summary bar

/// One bar split into categories (widths = share of measurements), labels in text under it.
/// Tap a segment or a label: "Stage 1: 5 of 14 measurements (36%) · 9 outside".
struct CategorySummaryBar: View {
    let points: [ChartPoint]
    @Binding var selected: BPCategory?
    @ScaledMetric(relativeTo: .body) private var barHeight: CGFloat = 36

    var body: some View {
        let stats = BPCategory.Stats(points.map(\.category))
        let present = BPCategory.allCases.filter { stats.count($0) > 0 }
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(present, id: \.self) { c in
                        Rectangle()
                            .fill(c.color.opacity(selected == nil || selected == c ? 1 : 0.3))
                            .frame(width: max(4, geo.size.width * CGFloat(stats.count(c)) / CGFloat(max(stats.total, 1)) - 2))
                            .onTapGesture { selected = selected == c ? nil : c }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .frame(height: barHeight)
            ForEach(BPCategory.allCases, id: \.self) { c in
                Button {
                    selected = selected == c ? nil : c
                } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 3).fill(c.color).frame(width: 18, height: 18)
                        Text(c.title).font(.body.weight(selected == c ? .bold : .regular))
                        Spacer()
                        Text("\(stats.percent(c))%").font(.body.weight(.semibold)).monospacedDigit()
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(c.title): \(stats.count(c)) of \(stats.total) measurements, \(stats.percent(c)) percent")
            }
            if let c = selected, stats.total > 0 {
                Text("\(c.title): \(stats.count(c)) of \(stats.total) measurements (\(stats.percent(c))%) · \(stats.outside(c)) outside")
                    .font(.title3.weight(.semibold))
            }
        }
    }
}

// MARK: - Option D: doctor block (home average)

/// The guideline home blood pressure average, for a doctor. No verdict: the numbers and the two thresholds.
struct HomeAverageBlock: View {
    let result: HomeAverage.Result?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Home average, last 7 days").font(.title3.bold())
            if let r = result {
                Text("\(r.overall.systolic) / \(r.overall.diastolic) mmHg")
                    .font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                if let m = r.morning { Text("Morning \(m.systolic) / \(m.diastolic) · \(r.morningCount) readings").font(.body) }
                if let e = r.evening { Text("Evening \(e.systolic) / \(e.diastolic) · \(r.eveningCount) readings").font(.body) }
                Text("\(r.readingCount) readings on \(r.dayCount) days").font(.body).foregroundStyle(.secondary)
                Text("Home thresholds: AHA/ACC 130/80 · ESH 135/85.").font(.subheadline)
                Text("Average of all readings (ESH home BP schedule: 7 days, morning and evening, 2 readings each; day 1 kept). Not a diagnosis.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Needs readings on at least 3 of the last 7 days (morning and evening).").font(.body)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Insights

struct InsightsView: View {
    let insights: [Insights.Insight]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(insights.enumerated()), id: \.offset) { _, insight in
                Label {
                    Text(insight.text).font(.body)
                } icon: {
                    Image(systemName: icon(insight))
                }
            }
        }
    }

    private func icon(_ i: Insights.Insight) -> String {
        switch i {
        case .morningHigher: "sunrise"
        case .eveningHigher: "sunset"
        case .morningEveningSimilar: "equal.circle"
        case .usualCategory: "chart.bar"
        case .stage2: "exclamationmark.circle"
        case .trend(let lower, _, _): lower ? "arrow.down.right" : "arrow.up.right"
        }
    }
}

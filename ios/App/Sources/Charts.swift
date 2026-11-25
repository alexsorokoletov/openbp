// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Chart views. Only SwiftUI, Charts and BPKit: the same code renders in the app, on the Mac, and in previews.
import BPKit
import Charts
import SwiftUI

// MARK: - Charts

extension BPCategory {
    var color: Color {
        switch self {
        case .normal: .green
        case .elevated: .yellow
        case .stage1: .orange
        case .stage2: .red
        }
    }
}

// MARK: - Option A: range bars over time

/// One vertical bar per measurement, from the bottom number to the top number, colored by category.
/// Dashed guide lines at 120 / 130 (top) and 80 (bottom). Few, well-spaced bars have their numbers printed on them.
/// Tap a bar: its numbers large, its category in words (not only in color) and its time.
struct BPRangeBarChart: View {
    let points: [ChartMeasurement]
    let from: Date
    let to: Date
    /// False in the PDF: no tapping, no tap hint.
    var interactive = true
    @State private var selectedID: String?
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 260

    /// Room for a 3-digit number on a bar at its largest size (caption, capped at xxxLarge).
    private static let labelWidth: CGFloat = 32
    /// Y-axis labels and the "mmHg" title, left out of the plot width.
    private static let axisWidth: CGFloat = 48

    var body: some View {
        let selected = points.first { $0.id == selectedID }
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let plotWidth = max(geo.size.width - Self.axisWidth, 1)
                let showValues = ChartPeriod.showsValues(points.map(\.date), from: from, to: to,
                                                         minGapFraction: Self.labelWidth / plotWidth)
                chart(selected: selected, showValues: showValues)
            }
            .frame(height: height)
            .accessibilityLabel("Blood pressure over time, one bar per measurement from bottom to top number")
            if let p = selected {
                VStack(alignment: .leading, spacing: 4) {
                    ReadingNumbers(systolic: p.systolic, diastolic: p.diastolic, pulse: nil)
                    Text("\(p.category.name) · \(p.date.formatted(.measurementTime))").font(.body.weight(.semibold))
                }
                .accessibilityElement(children: .combine)
            } else if interactive {
                Text("Tap a bar to see its numbers, category and time.").font(.body).foregroundStyle(.secondary)
            }
        }
    }

    private func chart(selected: ChartMeasurement?, showValues: Bool) -> some View {
        Chart {
            guide(130)
            guide(120)
            guide(80)
            ForEach(points) { p in
                BarMark(x: .value("Time", p.date), yStart: .value("Bottom", p.diastolic), yEnd: .value("Top", p.systolic),
                        width: .fixed(8))
                    .foregroundStyle(p.category.color.opacity(selected == nil || selected?.id == p.id ? 1 : 0.35))
                    .clipShape(Capsule())
                // Numbers on the bars when they fit; once a bar is tapped, only on that bar.
                if selected.map({ $0.id == p.id }) ?? showValues {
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
            if interactive {
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { tap in
                            guard let plot = proxy.plotFrame,
                                  let date: Date = proxy.value(atX: tap.location.x - geo[plot].origin.x) else { return }
                            selectedID = ChartPeriod.selection(afterTapAt: date, current: selectedID, in: points)
                        })
                }
            }
        }
    }

    private func valueLabel(_ value: Int) -> some View {
        // Capped: at accessibility sizes the numbers would cover each other and the axis (a tap shows them large).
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
    let points: [ChartMeasurement]
    /// Nil in the PDF: no tapping.
    let selected: Binding<BPCategory?>?
    @ScaledMetric(relativeTo: .body) private var barHeight: CGFloat = 36

    private var current: BPCategory? { selected?.wrappedValue }
    private func toggle(_ c: BPCategory) { selected?.wrappedValue = current == c ? nil : c }

    var body: some View {
        let stats = BPCategory.Stats(points.map(\.category))
        let present = BPCategory.allCases.filter { stats.count($0) > 0 }
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(present, id: \.self) { c in
                        Rectangle()
                            .fill(c.color.opacity(current == nil || current == c ? 1 : 0.3))
                            .frame(width: max(4, geo.size.width * CGFloat(stats.count(c)) / CGFloat(max(stats.total, 1)) - 2))
                            .onTapGesture { toggle(c) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .frame(height: barHeight)
            ForEach(BPCategory.allCases, id: \.self) { c in
                let row = HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(c.color).frame(width: 18, height: 18)
                    Text(c.name).font(.body.weight(current == c ? .bold : .regular))
                    Spacer()
                    Text("\(stats.percent(c))%").font(.body.weight(.semibold)).monospacedDigit()
                }
                let label = "\(c.name): \(stats.count(c)) of \(stats.total) measurements, \(stats.percent(c)) percent"
                if selected == nil {
                    row.accessibilityElement(children: .ignore).accessibilityLabel(label)
                } else {
                    Button { toggle(c) } label: { row.frame(minHeight: 44) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(label)
                }
            }
            if let c = current, stats.total > 0 {
                Text("\(c.name): \(stats.count(c)) of \(stats.total) measurements (\(stats.percent(c))%) · \(stats.outside(c)) outside")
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
            Text("Home average, last \(HomeAverage.days) days").font(.title3.bold())
            if let r = result {
                ReadingNumbers(systolic: r.overall.systolic, diastolic: r.overall.diastolic, pulse: nil, large: true)
                if let m = r.morning { Text("Morning \(m.systolic) / \(m.diastolic) · \(r.morningCount) readings").font(.body) }
                if let e = r.evening { Text("Evening \(e.systolic) / \(e.diastolic) · \(r.eveningCount) readings").font(.body) }
                Text("\(r.readingCount) readings on \(r.dayCount) days").font(.body).foregroundStyle(.secondary)
                Text("Home thresholds: AHA/ACC 130/80 · ESH 135/85.").font(.subheadline)
                Text("Average of all readings (ESH home BP schedule: \(HomeAverage.days) days, morning and evening, 2 readings each; day 1 kept). Not a diagnosis.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Needs readings on at least \(HomeAverage.minimumDays) of the last \(HomeAverage.days) days (morning and evening).")
                    .font(.body)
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

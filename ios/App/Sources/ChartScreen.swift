// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import SwiftUI

extension AppModel {
    /// All measurements (session averages, bad readings left out), oldest first. One fetch.
    func chartMeasurements() -> [ChartMeasurement] {
        let dated = datedSessions()
        return ChartMeasurement.from(sessions: dated.sessions, instant: dated.instant)
    }

    /// The guideline home average over the last `HomeAverage.days` days, from single clean readings
    /// (not session averages).
    func homeAverage(now: Date = .now) -> HomeAverage.Result? {
        let samples = datedReadings().compactMap { row -> HomeAverage.Sample? in
            guard let at = row.measuredAt, MeasurementSession.canSaveToHealth(row.reading) else { return nil }
            return HomeAverage.Sample(systolic: row.systolic, diastolic: row.diastolic, at: at)
        }
        return HomeAverage.compute(samples, now: now, zone: .current)
    }

    /// Everything the chart screen and its PDF show for one period, computed once from one clock reading.
    func chartReport(days: Int, now: Date = .now) -> ChartReport {
        ChartReport(window: ChartWindow(days: days, now: now), all: chartMeasurements(), home: homeAverage(now: now))
    }
}

/// One period of measurements: what the screen shows and what goes into the PDF.
struct ChartReport: Equatable {
    let window: ChartWindow
    let points: [ChartMeasurement]
    let insights: [Insights.Insight]
    let home: HomeAverage.Result?

    init(window: ChartWindow, all: [ChartMeasurement], home: HomeAverage.Result?) {
        self.window = window
        points = all.filter { window.contains($0.date) }
        let previous = all.filter { window.containsPrevious($0.date) }
        insights = Insights.compute(points.map(\.measurement), previous: previous.map(\.measurement), zone: .current)
        self.home = home
    }

    /// The clock time alone does not count: the PDF is made again only when the period, a measurement or the
    /// home average changes (insights follow from the measurements).
    static func == (a: ChartReport, b: ChartReport) -> Bool {
        a.window.days == b.window.days && a.points == b.points && a.home?.ignoringClock == b.home?.ignoringClock
    }
}

private extension HomeAverage.Result {
    /// The same result without its period bounds, which move with the clock.
    var ignoringClock: Self {
        var r = self
        r.from = .distantPast
        r.to = .distantPast
        return r
    }
}

struct ChartScreen: View {
    @Environment(AppModel.self) private var model
    /// Nil until the screen opens: then 3D, 7D or 30D depending on the last measurement.
    @State private var chosenDays: Int?
    @State private var selected: BPCategory?
    @State private var pdfURL: URL?

    private var days: Int { chosenDays ?? ChartPeriod.fallbackDays }

    var body: some View {
        let report = model.chartReport(days: days)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Period", selection: Binding(get: { days }, set: { chosenDays = $0 })) {
                    ForEach(ChartPeriod.choices, id: \.self) { Text("\($0)D").tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Period in days")
                if report.points.isEmpty {
                    Text("No measurements with a date in this period.").font(.title3)
                } else {
                    Text("\(report.points.count) measurements").font(.headline).foregroundStyle(.secondary)
                    BPRangeBarChart(points: report.points, from: report.window.from, to: report.window.to)
                        .id(days) // a new period starts with no bar selected
                    Text("By category").font(.title2.bold())
                    CategorySummaryBar(points: report.points, selected: $selected)
                    if !report.insights.isEmpty {
                        Text("Insights").font(.title2.bold())
                        InsightsView(insights: report.insights)
                    }
                    Text("Categories: American Heart Association (2017); the higher category of the two numbers counts. Each measurement is the average of readings taken within \(MeasurementSession.gapMinutes) minutes. This is not a diagnosis.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let url = pdfURL {
                        ShareLink(item: url) { Text("Share or Email as PDF") }
                            .buttonStyle(BigButtonStyle())
                    }
                }
                Text(Disclaimer.text).font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("Chart")
        .onAppear {
            if chosenDays == nil {
                chosenDays = ChartPeriod.defaultDays(lastMeasurement: model.chartMeasurements().last?.date, now: .now)
            }
        }
        .onChange(of: report, initial: true) { _, report in
            pdfURL = ReportPDF.make(report)
        }
    }
}

// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import Foundation
import Testing
@testable import OBloodPressure

/// Chart screen and PDF data, on the demo data (10 days, morning and evening sessions).
@MainActor @Suite struct ChartReportTests {
    let model = AppModel(demo: true)

    @Test func measurementsAreOnePerSessionOldestFirst() {
        let all = model.chartMeasurements()
        #expect(!all.isEmpty)
        #expect(all.map(\.date) == all.map(\.date).sorted())
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.count == model.sessions().filter { $0.average != nil }.count)
    }

    @Test func reportShowsOnlyItsPeriod() {
        let report = model.chartReport(days: 3)
        #expect(!report.points.isEmpty)
        #expect(report.points.allSatisfy { $0.date >= report.window.from })
        #expect(report.points.count < model.chartMeasurements().count)
    }

    @Test func reportEqualityIgnoresTheClockButNotTheData() {
        let now = Date.now
        let a = model.chartReport(days: 7, now: now)
        #expect(a == model.chartReport(days: 7, now: now.addingTimeInterval(1)))
        #expect(a != model.chartReport(days: 3, now: now))
        // Same number of measurements, one value changed: the PDF must be made again.
        var changed = model.chartMeasurements()
        let last = changed.removeLast()
        changed.append(ChartMeasurement(id: last.id, measurement: Insights.Measurement(
            systolic: last.systolic + 1, diastolic: last.diastolic, at: last.date)))
        let b = ChartReport(window: a.window, all: changed, home: a.home)
        #expect(b.points.count == a.points.count)
        #expect(a != b)
    }

    @Test func pdfIsMadeOnlyWithMeasurements() throws {
        let url = try #require(ReportPDF.make(model.chartReport(days: 30)))
        #expect(try Data(contentsOf: url).starts(with: Array("%PDF".utf8)))
        let empty = ChartReport(window: ChartWindow(days: 1, now: .now), all: [], home: nil)
        #expect(ReportPDF.make(empty) == nil)
    }

    @Test func defaultPeriodForDemoDataIs3Days() {
        #expect(ChartPeriod.defaultDays(lastMeasurement: model.chartMeasurements().last?.date, now: .now) == 3)
    }
}

// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import BPKit

@Suite struct InsightsTests {
    let zone = TimeZone(identifier: "America/New_York")!
    func at(_ day: Int, _ hour: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }
    func m(_ day: Int, _ hour: Int, _ s: Int, _ d: Int) -> Insights.Measurement {
        Insights.Measurement(systolic: s, diastolic: d, at: at(day, hour))
    }

    /// 4 days: mornings 136/86 (Stage 1), evenings 124/78 (Elevated).
    var current: [Insights.Measurement] {
        (20...23).flatMap { [m($0, 7, 136, 86), m($0, 21, 124, 78)] }
    }

    @Test func morningHigherThanEvening() {
        let i = Insights.compute(current, previous: [], zone: zone)
        #expect(i.contains(.morningHigher(morning: .init(systolic: 136, diastolic: 86), evening: .init(systolic: 124, diastolic: 78))))
    }

    @Test func aboutTheSameWhenCloseTogether() {
        let close = (20...23).flatMap { [m($0, 7, 126, 80), m($0, 21, 124, 79)] }
        let i = Insights.compute(close, previous: [], zone: zone)
        #expect(i.contains(.morningEveningSimilar))
    }

    @Test func notEnoughMorningsSaysNothing() {
        let few = [m(20, 7, 136, 86), m(21, 7, 136, 86), m(20, 21, 124, 78), m(21, 21, 124, 78), m(22, 21, 124, 78)]
        let i = Insights.compute(few, previous: [], zone: zone)
        #expect(!i.contains { if case .morningHigher = $0 { true } else { false } })
        #expect(!i.contains(.morningEveningSimilar))
    }

    @Test func usualCategoryTiesGoToTheHigher() {
        let i = Insights.compute(current, previous: [], zone: zone)
        // 4 Stage 1, 4 Elevated: the higher category is reported.
        #expect(i.contains(.usualCategory(.stage1, count: 4, total: 8)))
    }

    @Test func stage2MostlyInTheMorning() {
        let data = current + [m(22, 8, 145, 92), m(23, 8, 150, 95), m(23, 20, 142, 88)]
        let i = Insights.compute(data, previous: [], zone: zone)
        #expect(i.contains(.stage2(count: 3, total: 11, mostly: .morning)))
    }

    @Test func trendAgainstThePreviousPeriod() {
        let previous = (13...16).flatMap { [m($0, 7, 140, 88), m($0, 21, 132, 84)] }
        let i = Insights.compute(current, previous: previous, zone: zone)
        // current avg 130/82, previous 136/86
        #expect(i.contains(.trend(lower: true, now: .init(systolic: 130, diastolic: 82), before: .init(systolic: 136, diastolic: 86))))
    }

    @Test func noTrendWhenChangeIsSmall() {
        let previous = (13...16).flatMap { [m($0, 7, 134, 85), m($0, 21, 128, 80)] }
        let i = Insights.compute(current, previous: previous, zone: zone)
        #expect(!i.contains { if case .trend = $0 { true } else { false } })
    }

    @Test func textsArePlainAndNeverDiagnose() {
        let data = current + [m(22, 8, 145, 92), m(23, 8, 150, 95)]
        let texts = Insights.compute(data, previous: [], zone: zone).map(\.text)
        #expect(!texts.isEmpty)
        for t in texts {
            for word in ["hypertension", "diagnos", "dangerous", "normal blood pressure"] {
                #expect(!t.lowercased().contains(word), "\(t)")
            }
        }
    }
}

// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import BPKit

// ESH 2021 home BP position (PMC9904446): 7 days (not fewer than 3), duplicate morning and evening readings,
// average of all measurements. Thresholds: AHA/ACC home 130/80 (= office 130/80), ESH home 135/85.
@Suite struct HomeAverageTests {
    let zone = TimeZone(identifier: "America/New_York")!
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    /// 7 days, 2 morning (7:00) + 2 evening (21:00) readings each day.
    var week: [HomeAverage.Sample] {
        (17...23).flatMap { day in [
            HomeAverage.Sample(systolic: 136, diastolic: 86, at: at(day, 7, 0)),
            HomeAverage.Sample(systolic: 134, diastolic: 84, at: at(day, 7, 1)),
            HomeAverage.Sample(systolic: 126, diastolic: 80, at: at(day, 21, 0)),
            HomeAverage.Sample(systolic: 124, diastolic: 78, at: at(day, 21, 1)),
        ] }
    }

    @Test func weekAverageMorningEvening() throws {
        let r = try #require(HomeAverage.compute(week, now: at(23, 22), zone: zone))
        #expect(r.readingCount == 28)
        #expect(r.dayCount == 7)
        #expect((r.overall.systolic, r.overall.diastolic) == (130, 82))
        #expect((r.morning?.systolic, r.morning?.diastolic) == (135, 85))
        #expect((r.evening?.systolic, r.evening?.diastolic) == (125, 79))
        #expect(r.atOrAboveAHA)       // 130/82 ≥ 130/80
        #expect(!r.atOrAboveESH)      // below 135/85
    }

    @Test func fewerThan3DaysIsNotEnough() {
        let two = week.filter { calendar.component(.day, from: $0.at) >= 22 }
        #expect(HomeAverage.compute(two, now: at(23, 22), zone: zone) == nil)
    }

    @Test func readingsOlderThan7DaysAreLeftOut() throws {
        let old = HomeAverage.Sample(systolic: 190, diastolic: 120, at: at(10, 7))
        let r = try #require(HomeAverage.compute(week + [old], now: at(23, 22), zone: zone))
        #expect(r.readingCount == 28)
        #expect(r.overall.systolic == 130)
    }

    @Test func middayReadingsCountOverallOnly() throws {
        let noon = HomeAverage.Sample(systolic: 130, diastolic: 82, at: at(23, 13))
        let r = try #require(HomeAverage.compute(week + [noon], now: at(23, 22), zone: zone))
        #expect(r.readingCount == 29)
        #expect(r.morningCount == 14)
        #expect(r.eveningCount == 14)
    }
}

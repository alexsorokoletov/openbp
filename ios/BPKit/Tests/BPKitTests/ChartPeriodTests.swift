// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import BPKit

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private let newYork: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func date(_ cal: Calendar, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

private func point(_ id: String, _ at: Date, _ sys: Int = 120, _ dia: Int = 80) -> ChartMeasurement {
    ChartMeasurement(id: id, measurement: Insights.Measurement(systolic: sys, diastolic: dia, at: at))
}

@Suite struct ChartPeriodTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    @Test(arguments: [
        (1.0, 3), (2.9, 3),      // something in the last 3 days → 3D
        (3.5, 7), (6.9, 7),      // nothing in 3 days, something in 7 → 7D
        (10.0, 30), (40.0, 30),  // older → 30D
        (-0.5, 3),               // clock ahead: a future measurement still counts as recent
    ])
    func defaultDays(lastAgo: Double, expected: Int) {
        #expect(ChartPeriod.defaultDays(lastMeasurement: daysAgo(lastAgo), now: now, calendar: utc) == expected)
    }

    @Test func noMeasurementsShows7Days() {
        #expect(ChartPeriod.defaultDays(lastMeasurement: nil, now: now, calendar: utc) == 7)
    }

    @Test func exactBoundaryIsInsideTheWindow() {
        let edge = ChartWindow(days: 3, now: now, calendar: utc).from
        #expect(ChartPeriod.defaultDays(lastMeasurement: edge, now: now, calendar: utc) == 3)
        #expect(ChartPeriod.defaultDays(lastMeasurement: edge.addingTimeInterval(-1), now: now, calendar: utc) == 7)
    }

    /// US clocks moved forward on 2026-03-08. At noon on March 9 the 3-day chart starts at noon on March 6,
    /// so a measurement at 11:30 on March 6 (71.5 hours ago) is not on it: the default must be 7D, not an empty 3D.
    @Test func defaultUsesTheSameCalendarDaysAsTheChart() {
        let now = date(newYork, 2026, 3, 9, 12)
        let last = date(newYork, 2026, 3, 6, 11, 30)
        #expect(now.timeIntervalSince(last) < 72 * 3600)
        let days = ChartPeriod.defaultDays(lastMeasurement: last, now: now, calendar: newYork)
        #expect(days == 7)
        #expect(ChartWindow(days: days, now: now, calendar: newYork).contains(last))
    }

    @Test func windowAndPreviousWindowSplitByCalendarDays() {
        let now = date(newYork, 2026, 3, 9, 12)
        let w = ChartWindow(days: 3, now: now, calendar: newYork)
        #expect(w.from == date(newYork, 2026, 3, 6, 12))
        #expect(w.previousFrom == date(newYork, 2026, 3, 3, 12))
        #expect(w.contains(w.from))
        #expect(!w.containsPrevious(w.from))
        #expect(w.containsPrevious(w.previousFrom))
    }

    @Test func choicesContainTheDefaults() {
        for days in [3, 7, 30, ChartPeriod.fallbackDays] { #expect(ChartPeriod.choices.contains(days)) }
    }

    // MARK: Tap a bar

    @Test func nearestPicksTheClosestBar() {
        let points = [point("a", now), point("b", now.addingTimeInterval(3600)), point("c", now.addingTimeInterval(7200))]
        #expect(ChartPeriod.nearest(to: now.addingTimeInterval(4000), in: points)?.id == "b")
        #expect(ChartPeriod.nearest(to: now.addingTimeInterval(-99_999), in: points)?.id == "a")
        #expect(ChartPeriod.nearest(to: now, in: []) == nil)
    }

    @Test func nearestTieGoesToTheEarlierBar() {
        let points = [point("a", now), point("b", now.addingTimeInterval(3600))]
        #expect(ChartPeriod.nearest(to: now.addingTimeInterval(1800), in: points)?.id == "a")
    }

    @Test func tappingTheSelectedBarAgainClearsIt() {
        let points = [point("a", now), point("b", now.addingTimeInterval(3600))]
        let first = ChartPeriod.selection(afterTapAt: now, current: nil, in: points)
        #expect(first == "a")
        #expect(ChartPeriod.selection(afterTapAt: now.addingTimeInterval(60), current: first, in: points) == nil)
        #expect(ChartPeriod.selection(afterTapAt: now.addingTimeInterval(3600), current: first, in: points) == "b")
        #expect(ChartPeriod.selection(afterTapAt: now, current: "a", in: []) == nil)
    }

    // MARK: Numbers printed on the bars

    @Test func valuesShownForFewWellSpacedBars() {
        let from = now, to = now.addingTimeInterval(3 * 86_400)
        let daily = (0..<3).map { from.addingTimeInterval(Double($0) * 86_400 + 3600) }
        #expect(ChartPeriod.showsValues(daily, from: from, to: to, minGapFraction: 0.1))
    }

    @Test func valuesHiddenWhenTwoBarsAreTooClose() {
        // Two measurements an hour apart in a 3-day chart: the numbers would cover each other.
        let from = now, to = now.addingTimeInterval(3 * 86_400)
        let close = [from.addingTimeInterval(3600), from.addingTimeInterval(7200), from.addingTimeInterval(86_400)]
        #expect(!ChartPeriod.showsValues(close.shuffled(), from: from, to: to, minGapFraction: 0.1))
    }

    @Test func valuesHiddenForManyBarsOrNone() {
        let from = now, to = now.addingTimeInterval(30 * 86_400)
        let nine = (0..<9).map { from.addingTimeInterval(Double($0) * 3 * 86_400) }
        #expect(!ChartPeriod.showsValues(nine, from: from, to: to, minGapFraction: 0.01))
        #expect(ChartPeriod.showsValues(Array(nine.prefix(8)), from: from, to: to, minGapFraction: 0.01))
        #expect(!ChartPeriod.showsValues([], from: from, to: to, minGapFraction: 0.01))
        #expect(ChartPeriod.showsValues([from], from: from, to: to, minGapFraction: 0.5))
    }
}

@Suite struct ChartMeasurementTests {
    private func r(_ h: Int, _ mi: Int, _ sys: Int, _ dia: Int, _ flags: Reading.Flags = []) -> Reading {
        Reading(deviceID: "dev", user: 1, systolic: sys, diastolic: dia, pulse: 70,
                deviceTime: LocalDateTime(year: 2026, month: 11, day: 23, hour: h, minute: mi, second: 0),
                flags: flags, raw: [UInt8(h), UInt8(mi)])
    }

    @Test func oneMeasurementPerSessionAtTheFirstReadingInstantOldestFirst() {
        let readings = [r(20, 0, 120, 80), r(8, 0, 130, 86), r(8, 2, 126, 84)]
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var instants: [String: Date] = [:]
        for reading in readings {
            let time: LocalDateTime = reading.deviceTime!
            let seconds: Int = time.hour * 3600 + time.minute * 60
            instants[reading.storageKey] = base.addingTimeInterval(TimeInterval(seconds))
        }
        let sessions = MeasurementSession.group(readings) { instants[$0.storageKey] }.reversed()
        let points = ChartMeasurement.from(sessions: Array(sessions)) { instants[$0.storageKey] }
        #expect(points.map(\.systolic) == [128, 120])
        #expect(points.map(\.diastolic) == [85, 80])
        #expect(points[0].date == base.addingTimeInterval(8 * 3600))
        #expect(points[0].id == MeasurementSession.group(readings).first?.sessionID)
        #expect(points[0].category == BPCategory(systolic: 128, diastolic: 85))
    }

    @Test func sessionsWithoutCleanReadingsOrInstantAreLeftOut() {
        let bad = r(8, 0, 130, 86, .bodyMovement)
        let undated = r(20, 0, 120, 80)
        let sessions = MeasurementSession.group([bad, undated])
        let points = ChartMeasurement.from(sessions: sessions) { $0 == bad ? Date() : nil }
        #expect(points.isEmpty)
    }
}

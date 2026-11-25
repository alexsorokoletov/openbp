// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// The chart's period: `days` calendar days back from `now` (so "3 days" means the same clock time 3 days ago,
/// also across a daylight-saving change), and the same length before it for comparisons.
public struct ChartWindow: Equatable, Sendable {
    public let days: Int
    public let from: Date
    public let to: Date
    public let previousFrom: Date

    public init(days: Int, now: Date, calendar: Calendar = .current) {
        self.days = days
        to = now
        from = calendar.date(byAdding: .day, value: -days, to: now) ?? now
        previousFrom = calendar.date(byAdding: .day, value: -days, to: from) ?? from
    }

    /// On the chart: from the start on (a measurement after `now`, from a clock set ahead, is kept).
    public func contains(_ date: Date) -> Bool { date >= from }
    /// In the period before, for comparisons.
    public func containsPrevious(_ date: Date) -> Bool { date >= previousFrom && date < from }
}

public enum ChartPeriod {
    public static let choices = [1, 3, 7, 30]
    /// Shown before anything is measured.
    public static let fallbackDays = 7
    /// With more bars than this, numbers are shown only for the tapped bar.
    public static let maxLabeledBars = 8

    /// 3 days if the last measurement is on the 3-day chart, else 7 if on the 7-day chart, else 30.
    public static func defaultDays(lastMeasurement: Date?, now: Date, calendar: Calendar = .current) -> Int {
        guard let last = lastMeasurement else { return fallbackDays }
        return [3, 7].first { ChartWindow(days: $0, now: now, calendar: calendar).contains(last) } ?? 30
    }

    /// The bar closest in time to `date`; on a tie, the earlier one (points are oldest first).
    public static func nearest(to date: Date, in points: [ChartMeasurement]) -> ChartMeasurement? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// The selected bar after a tap at `date`: the nearest bar, or none when that bar was already selected.
    public static func selection(afterTapAt date: Date, current: String?, in points: [ChartMeasurement]) -> String? {
        guard let id = nearest(to: date, in: points)?.id else { return nil }
        return id == current ? nil : id
    }

    /// True when the numbers can be printed on every bar: few bars, and no two closer than `minGapFraction`
    /// of the period (a label's width over the plot's width), so the numbers do not cover each other.
    public static func showsValues(_ dates: [Date], from: Date, to: Date, minGapFraction: Double) -> Bool {
        guard (1...maxLabeledBars).contains(dates.count) else { return false }
        let minGap = to.timeIntervalSince(from) * minGapFraction
        let sorted = dates.sorted()
        return zip(sorted, sorted.dropFirst()).allSatisfy { $1.timeIntervalSince($0) >= minGap }
    }
}

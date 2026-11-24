// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Home blood pressure average for a doctor.
/// ESH 2021 position paper (PMC9904446): "Seven-day monitoring (not fewer than 3 days)", "Duplicate morning and
/// evening measurements", "Calculate the average of all measurements (the need of discarding the first day is
/// matter of debate)" — so day 1 is kept. Thresholds: AHA/ACC 2017 home 130/80 (= office 130/80, PMC6392041
/// Table 2) and ESH home 135/85.
public enum HomeAverage {
    public struct Sample: Sendable, Equatable {
        public var systolic: Int
        public var diastolic: Int
        public var at: Date
        public init(systolic: Int, diastolic: Int, at: Date) {
            self.systolic = systolic
            self.diastolic = diastolic
            self.at = at
        }
    }

    public struct Value: Sendable, Equatable {
        public var systolic: Int
        public var diastolic: Int
    }

    public struct Result: Sendable, Equatable {
        public var overall: Value
        public var morning: Value?
        public var evening: Value?
        public var readingCount: Int
        public var morningCount: Int
        public var eveningCount: Int
        public var dayCount: Int
        public var from: Date
        public var to: Date
        /// At or above the AHA/ACC home threshold 130/80.
        public var atOrAboveAHA: Bool { overall.systolic >= 130 || overall.diastolic >= 80 }
        /// At or above the ESH home threshold 135/85.
        public var atOrAboveESH: Bool { overall.systolic >= 135 || overall.diastolic >= 85 }
    }

    public static let days = 7
    public static let minimumDays = 3
    /// Morning 04:00–11:59, evening 16:00–23:59 (local time).
    public static let morningHours = 4..<12
    public static let eveningHours = 16..<24

    /// Nil when the last 7 days have readings on fewer than 3 days.
    public static func compute(_ samples: [Sample], now: Date, zone: TimeZone) -> Result? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let from = now.addingTimeInterval(-Double(days) * 86_400)
        let window = samples.filter { $0.at > from && $0.at <= now }
        let dayCount = Set(window.map { calendar.startOfDay(for: $0.at) }).count
        guard dayCount >= minimumDays, !window.isEmpty else { return nil }
        func mean(_ s: [Sample]) -> Value? {
            guard !s.isEmpty else { return nil }
            func avg(_ v: [Int]) -> Int { Int((Double(v.reduce(0, +)) / Double(v.count)).rounded()) }
            return Value(systolic: avg(s.map(\.systolic)), diastolic: avg(s.map(\.diastolic)))
        }
        let morning = window.filter { morningHours.contains(calendar.component(.hour, from: $0.at)) }
        let evening = window.filter { eveningHours.contains(calendar.component(.hour, from: $0.at)) }
        return Result(overall: mean(window)!, morning: mean(morning), evening: mean(evening),
                      readingCount: window.count, morningCount: morning.count, eveningCount: evening.count,
                      dayCount: dayCount, from: from, to: now)
    }
}

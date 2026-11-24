// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Plain-words observations about a period of measurements. Descriptive only: they never diagnose.
public enum Insights {
    public struct Measurement: Sendable, Equatable {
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
        public init(systolic: Int, diastolic: Int) {
            self.systolic = systolic
            self.diastolic = diastolic
        }
        var text: String { "\(systolic)/\(diastolic)" }
    }

    public enum TimeOfDay: Sendable, Equatable { case morning, evening }

    public enum Insight: Sendable, Equatable {
        case morningHigher(morning: Value, evening: Value)
        case eveningHigher(morning: Value, evening: Value)
        case morningEveningSimilar
        case usualCategory(BPCategory, count: Int, total: Int)
        case stage2(count: Int, total: Int, mostly: TimeOfDay?)
        case trend(lower: Bool, now: Value, before: Value)

        public var text: String {
            switch self {
            case let .morningHigher(m, e):
                "Your morning (wake-up) readings are usually higher than in the evening: \(m.text) vs \(e.text)."
            case let .eveningHigher(m, e):
                "Your evening readings are usually higher than in the morning: \(e.text) vs \(m.text)."
            case .morningEveningSimilar:
                "Your morning and evening readings are about the same."
            case let .usualCategory(c, count, total):
                "Most of your measurements are \(c.name) (\(count) of \(total))."
            case let .stage2(count, total, mostly):
                "Stage 2 in \(count) of \(total) measurements" + (mostly.map { $0 == .morning ? ", mostly in the morning" : ", mostly in the evening" } ?? "") + "."
            case let .trend(lower, now, before):
                "\(lower ? "Lower" : "Higher") than the period before: \(now.text) vs \(before.text)."
            }
        }
    }

    /// Minimum measurements for a statement, and the smallest top-number difference worth mentioning.
    public static let minimum = 3
    public static let meaningfulDifference = 5

    public static func compute(_ current: [Measurement], previous: [Measurement], zone: TimeZone) -> [Insight] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func timeOfDay(_ m: Measurement) -> TimeOfDay? {
            let hour = calendar.component(.hour, from: m.at)
            if HomeAverage.morningHours.contains(hour) { return .morning }
            if HomeAverage.eveningHours.contains(hour) { return .evening }
            return nil
        }
        func mean(_ ms: [Measurement]) -> Value {
            func avg(_ v: [Int]) -> Int { Int((Double(v.reduce(0, +)) / Double(v.count)).rounded()) }
            return Value(systolic: avg(ms.map(\.systolic)), diastolic: avg(ms.map(\.diastolic)))
        }
        var out: [Insight] = []

        // Morning vs evening.
        let mornings = current.filter { timeOfDay($0) == .morning }
        let evenings = current.filter { timeOfDay($0) == .evening }
        if mornings.count >= minimum && evenings.count >= minimum {
            let m = mean(mornings), e = mean(evenings)
            if m.systolic - e.systolic >= meaningfulDifference {
                out.append(.morningHigher(morning: m, evening: e))
            } else if e.systolic - m.systolic >= meaningfulDifference {
                out.append(.eveningHigher(morning: m, evening: e))
            } else {
                out.append(.morningEveningSimilar)
            }
        }

        // Usual category (a tie goes to the higher category).
        let categories = current.map { BPCategory(systolic: $0.systolic, diastolic: $0.diastolic) }
        if categories.count >= minimum {
            let stats = BPCategory.Stats(categories)
            if let usual = BPCategory.allCases.reversed().max(by: { stats.count($0) < stats.count($1) }) {
                out.append(.usualCategory(usual, count: stats.count(usual), total: categories.count))
            }
        }

        // Stage 2: how often, and mostly when (at least 2, and 2 of 3 at one time of day).
        let stage2 = current.filter { BPCategory(systolic: $0.systolic, diastolic: $0.diastolic) == .stage2 }
        if !stage2.isEmpty {
            var mostly: TimeOfDay?
            if stage2.count >= 2 {
                for t in [TimeOfDay.morning, .evening] where Double(stage2.filter { timeOfDay($0) == t }.count) >= Double(stage2.count) * 2 / 3 {
                    mostly = t
                }
            }
            out.append(.stage2(count: stage2.count, total: current.count, mostly: mostly))
        }

        // Trend against the period before.
        if current.count >= minimum && previous.count >= minimum {
            let now = mean(current), before = mean(previous)
            if abs(now.systolic - before.systolic) >= meaningfulDifference {
                out.append(.trend(lower: now.systolic < before.systolic, now: now, before: before))
            }
        }
        return out
    }
}

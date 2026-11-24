// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0

/// Blood pressure categories of the American Heart Association (2017), for display only (not a diagnosis).
public enum BPCategory: Int, CaseIterable, Sendable, Comparable {
    case normal, elevated, stage1, stage2

    /// Stage 2: ≥140 or ≥90. Stage 1: 130–139 or 80–89. Elevated: 120–129 and <80. Normal: <120 and <80.
    public init(systolic: Int, diastolic: Int) {
        if systolic >= 140 || diastolic >= 90 {
            self = .stage2
        } else if systolic >= 130 || diastolic >= 80 {
            self = .stage1
        } else if systolic >= 120 {
            self = .elevated
        } else {
            self = .normal
        }
    }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var name: String {
        switch self {
        case .normal: "Normal"
        case .elevated: "Elevated"
        case .stage1: "Stage 1"
        case .stage2: "Stage 2"
        }
    }

    public struct Stats: Sendable {
        public let total: Int
        private let counts: [BPCategory: Int]

        public init(_ categories: [BPCategory]) {
            total = categories.count
            counts = Dictionary(grouping: categories, by: { $0 }).mapValues(\.count)
        }

        public func count(_ c: BPCategory) -> Int { counts[c, default: 0] }
        public func outside(_ c: BPCategory) -> Int { total - count(c) }
        /// Rounded to a whole percent; 0 when there are no measurements.
        public func percent(_ c: BPCategory) -> Int {
            total == 0 ? 0 : Int((Double(count(c)) * 100 / Double(total)).rounded())
        }
    }
}

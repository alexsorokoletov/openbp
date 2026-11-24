// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0

/// A wall-clock date and time from a device. Devices store no time zone.
public struct LocalDateTime: Hashable, Sendable, Comparable, CustomStringConvertible {
    public var year, month, day, hour, minute, second: Int

    public init(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) {
        (self.year, self.month, self.day, self.hour, self.minute, self.second) = (year, month, day, hour, minute, second)
    }

    /// True if all fields are in range (the day is checked against the month and leap years).
    public var isValid: Bool {
        guard (1...12).contains(month), (0...23).contains(hour), (0...59).contains(minute),
              (0...59).contains(second), day >= 1 else { return false }
        return day <= Self.daysIn(month: month, year: year)
    }

    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    private var key: [Int] { [year, month, day, hour, minute, second] }
    public static func < (l: Self, r: Self) -> Bool { l.key.lexicographicallyPrecedes(r.key) }

    /// ISO 8601 without a zone, for example `2026-11-23T08:15:42`.
    public var description: String {
        func p(_ v: Int, _ w: Int = 2) -> String { String(repeating: "0", count: max(0, w - String(v).count)) + String(v) }
        return "\(p(year, 4))-\(p(month))-\(p(day))T\(p(hour)):\(p(minute)):\(p(second))"
    }
}

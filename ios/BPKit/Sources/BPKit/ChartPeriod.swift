// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

public enum ChartPeriod {
    public static let choices = [1, 3, 7, 30]

    /// 3 days if there is a measurement in the last 3 days, else 7 if in the last 7, else 30.
    public static func defaultDays(lastMeasurement: Date?, now: Date) -> Int {
        guard let last = lastMeasurement else { return 7 }
        let age = now.timeIntervalSince(last)
        if age <= 3 * 86_400 { return 3 }
        if age <= 7 * 86_400 { return 7 }
        return 30
    }
}

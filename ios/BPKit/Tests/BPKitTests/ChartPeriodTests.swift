// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import BPKit

@Suite struct ChartPeriodTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    @Test(arguments: [
        (1.0, 3), (2.9, 3),      // something in the last 3 days → 3D
        (3.5, 7), (6.9, 7),      // nothing in 3 days, something in 7 → 7D
        (10.0, 30), (40.0, 30),  // older → 30D
    ])
    func defaultDays(lastAgo: Double, expected: Int) {
        #expect(ChartPeriod.defaultDays(lastMeasurement: daysAgo(lastAgo), now: now) == expected)
    }

    @Test func noMeasurementsShows7Days() {
        #expect(ChartPeriod.defaultDays(lastMeasurement: nil, now: now) == 7)
    }
}

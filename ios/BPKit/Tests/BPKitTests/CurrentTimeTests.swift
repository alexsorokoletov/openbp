// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Testing
@testable import BPKit

@Suite struct CurrentTimeTests {
    @Test(arguments: [
        (2026, 11, 23, 1), // Monday
        (2026, 11, 29, 7), // Sunday
        (2024, 2, 29, 4),  // Thursday, leap day
        (2000, 1, 1, 6),   // Saturday
    ])
    func dayOfWeek(year: Int, month: Int, day: Int, expected: Int) {
        let t = LocalDateTime(year: year, month: month, day: day, hour: 0, minute: 0, second: 0)
        #expect(t.isoDayOfWeek == expected)
    }

    @Test func decodesCurrentTime() {
        let t = LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 5, second: 30)
        #expect(CurrentTimeService.decode(CurrentTimeService.encode(t)) == t)
        #expect(CurrentTimeService.decode([0, 0, 0, 0, 0, 0, 0, 0, 0, 0]) == nil) // year 0 = unknown
        #expect(CurrentTimeService.decode([0xEA, 0x07]) == nil)
    }

    @Test func encodesCurrentTime() {
        let t = LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 5, second: 30)
        let expected: [UInt8] = [0xEA, 0x07, 11, 23, 21, 5, 30, 1, 0, 0x01]
        #expect(CurrentTimeService.encode(t) == expected)
    }
}

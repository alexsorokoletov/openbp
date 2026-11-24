// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import BPKit

private func t(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 8, _ mi: Int = 0, _ s: Int = 0) -> LocalDateTime {
    LocalDateTime(year: y, month: mo, day: d, hour: h, minute: mi, second: s)
}

private func reading(_ time: LocalDateTime?, user: Int = 1, sys: Int = 120, raw: [UInt8] = [], slot: Int? = nil) -> Reading {
    Reading(deviceID: "BLEsmart_00000119AA0119000001", user: user, systolic: sys, diastolic: 80, pulse: 70,
            deviceTime: time, flags: [], raw: raw, slot: slot)
}

@Suite struct DatingRuleTests {
    static let now = t(2026, 11, 23, 22, 0)

    @Test func normalReadingIsDated() {
        let r = DatingRule.classify([reading(t(2026, 11, 23, 21, 0))], frozenClock: nil, now: Self.now)
        #expect(r.map(\.isDated) == [true])
    }

    @Test func missingTimeIsUndated() {
        let r = DatingRule.classify([reading(nil)], frozenClock: nil, now: Self.now)
        #expect(r.map(\.isDated) == [false])
    }

    // Ground truth: the BP654 had a frozen clock at 2017-05-13 10:31:59 before the app set it.
    @Test func frozenClockValueIsUndated() {
        let frozen = t(2017, 5, 13, 10, 31, 59)
        let r = DatingRule.classify([reading(frozen), reading(t(2026, 11, 23, 21, 0))], frozenClock: frozen, now: Self.now)
        #expect(r.map(\.isDated) == [false, true])
    }

    @Test func manyReadingsWithTheSameTimeAreUndated() {
        let same = t(2019, 1, 1, 0, 0)
        let readings = (0..<3).map { reading(same, sys: 120 + $0) } + [reading(t(2026, 11, 20))]
        let r = DatingRule.classify(readings, frozenClock: nil, now: Self.now)
        #expect(r.map(\.isDated) == [false, false, false, true])
    }

    @Test func twoReadingsInTheSameSecondStayDated() {
        // Possible after a quick re-measure; only 3 or more identical times mean a frozen clock.
        let same = t(2026, 11, 22, 9, 0)
        let r = DatingRule.classify([reading(same), reading(same, sys: 130)], frozenClock: nil, now: Self.now)
        #expect(r.map(\.isDated) == [true, true])
    }

    // Review #2: a reading's status is decided once and never flips later.
    @Test func statusIsStickyWhenMoreReadingsArrive() {
        let same = t(2026, 11, 22, 9, 0)
        let first = DatingRule.classify([reading(same), reading(same, sys: 130)], frozenClock: nil, now: Self.now)
        #expect(first.map(\.isDated) == [true, true])
        let later = DatingRule.classifyNew([reading(same, sys: 140)], known: first, frozenClock: nil, now: Self.now)
        // The third reading at the same time is suspicious; the first two keep their status.
        #expect(later.map(\.isDated) == [false])
    }

    @Test func knownFrozenClockStillCatchesReadingsAfterRingBufferDrops() {
        // Only 2 frozen readings left (below the 3-same-time rule), but the saved frozen clock catches them.
        let frozen = t(2017, 5, 13, 10, 31, 59)
        let r = DatingRule.classifyNew([reading(frozen), reading(frozen, sys: 130)], known: [], frozenClock: frozen, now: Self.now)
        #expect(r.map(\.isDated) == [false, false])
    }

    @Test func futureTimeIsUndated() {
        let r = DatingRule.classify([reading(t(2026, 11, 25))], frozenClock: nil, now: Self.now)
        #expect(r.map(\.isDated) == [false])
    }

    // Ground truth: all 100 records in the real BP654 capture share the frozen time.
    @Test func realBP654CaptureIsAllUndated() throws {
        let url = Fixtures.root.deletingLastPathComponent().appendingPathComponent("captures/hem-6320t-bp654/ringbuffer-user1.hex")
        let raw = bytes(hex: try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        let user = OmronSession.decodeRingBuffer(raw, user: 1, layout: .c)
        let readings = user.entries.map { Reading(omron: $0, deviceID: "BLEsmart_00000119AA0119000001", user: 1) }
        let r = DatingRule.classify(readings, frozenClock: nil, now: Self.now)
        #expect(r.count == 100)
        #expect(r.allSatisfy { !$0.isDated })
        // All 100 share one time, but each is stored once: raw bytes keep them apart.
        #expect(ReadingStoreLogic.merge(existing: [], incoming: readings).added.count == 100)
        #expect(ReadingStoreLogic.merge(existing: readings, incoming: readings).added.isEmpty)
        #expect(user.entries.map(\.slot) == Array(0..<100))
    }
}

@Suite struct ReadingMergeTests {
    @Test func sameReadingTwiceIsStoredOnce() {
        let a = reading(t(2026, 11, 23, 8, 0))
        let merged = ReadingStoreLogic.merge(existing: [a], incoming: [a, reading(t(2026, 11, 23, 9, 0))])
        #expect(merged.added.count == 1)
        #expect(merged.all.count == 2)
    }

    @Test func undatedReadingsAreKeyedByRawBytes() {
        let frozen = t(2017, 5, 13, 10, 31, 59)
        let a = reading(frozen, raw: [1, 2, 3])
        let b = reading(frozen, raw: [1, 2, 4])
        let merged = ReadingStoreLogic.merge(existing: [a], incoming: [a, b])
        #expect(merged.added == [b])
    }

    // Review #4: without raw bytes, values keep same-second readings apart.
    @Test func noRawBytesSameSecondDifferentValuesAreTwo() {
        let time = t(2026, 11, 23, 8, 0)
        let merged = ReadingStoreLogic.merge(existing: [], incoming: [reading(time), reading(time, sys: 150)])
        #expect(merged.added.count == 2)
    }

    // Review #5: identical bytes on a frozen clock in two memory slots are two readings.
    @Test func identicalRawInTwoSlotsIsTwoReadings() {
        let frozen = t(2017, 5, 13, 10, 31, 59)
        let raw: [UInt8] = [1, 2, 3]
        let merged = ReadingStoreLogic.merge(existing: [], incoming: [reading(frozen, raw: raw, slot: 4), reading(frozen, raw: raw, slot: 5)])
        #expect(merged.added.count == 2)
        // Re-reading the same slots adds nothing.
        #expect(ReadingStoreLogic.merge(existing: merged.all, incoming: merged.all).added.isEmpty)
    }

    @Test func sameTimeOnTwoUsersIsTwoReadings() {
        let time = t(2026, 11, 23, 8, 0)
        let merged = ReadingStoreLogic.merge(existing: [], incoming: [reading(time, user: 1), reading(time, user: 2)])
        #expect(merged.added.count == 2)
    }
}

@Suite struct HealthPolicyTests {
    static let enabledAt = t(2026, 11, 23, 12, 0)
    static let policy = HealthPolicy(ownerUser: 1, enabledAt: enabledAt)

    func dated(_ r: Reading) -> DatedReading { DatedReading(reading: r, isDated: true) }

    static let zone = TimeZone(identifier: "America/New_York")!

    @Test func newDatedOwnReadingIsSent() {
        #expect(Self.policy.shouldWrite(dated(reading(t(2026, 11, 23, 13, 0))), zone: Self.zone))
    }

    // Review #6: a wall time that does not exist (spring-forward gap) has no real date: not written.
    @Test func timeInDSTGapIsNotSent() {
        let policy = HealthPolicy(ownerUser: 1, enabledAt: t(2026, 1, 1))
        #expect(!policy.shouldWrite(dated(reading(t(2026, 3, 8, 2, 30))), zone: Self.zone))
    }

    @Test func undatedIsNeverSent() {
        #expect(!Self.policy.shouldWrite(DatedReading(reading: reading(t(2026, 11, 23, 13, 0)), isDated: false), zone: Self.zone))
    }

    @Test func otherUserIsNeverSent() {
        #expect(!Self.policy.shouldWrite(dated(reading(t(2026, 11, 23, 13, 0), user: 2)), zone: Self.zone))
    }

    @Test func olderReadingNeedsTheOneTimeImport() {
        let old = dated(reading(t(2026, 11, 1, 8, 0)))
        #expect(!Self.policy.shouldWrite(old, zone: Self.zone))
        #expect(Self.policy.shouldWrite(old, zone: Self.zone, includeOlder: true))
    }

    @Test func syncIdentifierIsStableAndUnique() {
        let a = reading(t(2026, 11, 23, 8, 5, 9))
        #expect(a.syncIdentifier == "openbp:BLEsmart_00000119AA0119000001:u1:2026-11-23T08:05:09:120/80/70")
        #expect(a.syncIdentifier == reading(t(2026, 11, 23, 8, 5, 9)).syncIdentifier) // stable on re-read
        // Two different readings in the same second must not share one Apple Health entry.
        #expect(a.syncIdentifier != reading(t(2026, 11, 23, 8, 5, 9), sys: 150).syncIdentifier)
        #expect(a.syncIdentifier != reading(t(2026, 11, 23, 8, 5, 9), user: 2).syncIdentifier)
    }

    @Test func wallTimeToDateUsesTheGivenZone() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let date = try #require(t(2026, 11, 23, 8, 0).date(in: zone))
        // 08:00 EST = 13:00 UTC
        #expect(date.timeIntervalSince1970 == 1_795_438_800)
    }
}

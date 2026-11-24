// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing
@testable import BPKit

private func t(_ h: Int, _ mi: Int, _ s: Int = 0, day: Int = 23) -> LocalDateTime {
    LocalDateTime(year: 2026, month: 11, day: day, hour: h, minute: mi, second: s)
}

private func r(_ time: LocalDateTime, _ sys: Int, _ dia: Int, _ pulse: Int?, _ flags: Reading.Flags = [], user: Int = 1) -> Reading {
    Reading(deviceID: "BLEsmart_0000011FAA011F000001", user: user, systolic: sys, diastolic: dia, pulse: pulse,
            deviceTime: time, flags: flags, raw: [UInt8(time.minute), UInt8(sys)], slot: nil)
}

@Suite struct SessionTests {
    @Test func readingsWithin10MinutesFormOneSession() {
        let readings = [r(t(8, 14), 132, 86, 70), r(t(8, 16), 128, 84, 68), r(t(8, 19), 125, 82, 66),
                        r(t(20, 5), 120, 80, 64)]
        let sessions = MeasurementSession.group(readings.shuffled())
        #expect(sessions.map(\.readings.count) == [3, 1])
        #expect(sessions[0].start == t(8, 14))
        #expect(sessions[0].end == t(8, 19))
    }

    @Test func gapIsMeasuredFromThePreviousReading() {
        // 8:00, 8:09, 8:18: each gap is 9 minutes, so one session even though it spans 18 minutes.
        let sessions = MeasurementSession.group([r(t(8, 0), 120, 80, 60), r(t(8, 9), 121, 80, 60), r(t(8, 18), 122, 80, 60)])
        #expect(sessions.count == 1)
    }

    @Test func differentUsersOrDevicesAreSeparateSessions() {
        let a = r(t(8, 0), 120, 80, 60)
        var b = r(t(8, 1), 121, 80, 60)
        b.user = 2
        var c = r(t(8, 2), 122, 80, 60)
        c.deviceID = "BLEsmart_00000119AA0119000001"
        #expect(MeasurementSession.group([a, b, c]).count == 3)
    }

    // Codex: after a time-zone change, device wall times are not comparable; group by the stored instants.
    @Test func groupsByStoredInstantsWhenGiven() {
        // Wall times 08:00 and 08:05 look close, but the second was taken in another zone 3 hours later.
        let a = r(t(8, 0), 120, 80, 60)
        let b = r(t(8, 5), 121, 80, 60)
        let instants: [String: Date] = [a.storageKey: Date(timeIntervalSince1970: 0),
                                        b.storageKey: Date(timeIntervalSince1970: 3 * 3600 + 300)]
        let sessions = MeasurementSession.group([a, b]) { instants[$0.storageKey] }
        #expect(sessions.count == 2)
    }

    @Test func instantsDecideTheOrderInsideASession() {
        let a = r(t(8, 5), 120, 80, 60) // wall time later…
        let b = r(t(8, 0), 121, 80, 60) // …but measured first (clock was moved back)
        let instants: [String: Date] = [a.storageKey: Date(timeIntervalSince1970: 120),
                                        b.storageKey: Date(timeIntervalSince1970: 0)]
        let sessions = MeasurementSession.group([a, b]) { instants[$0.storageKey] }
        #expect(sessions.count == 1)
        #expect(sessions.first?.readings.map(\.systolic) == [121, 120])
    }

    @Test func averageRoundsAndSkipsFlaggedReadings() throws {
        let s = try #require(MeasurementSession.group([
            r(t(8, 14), 132, 86, 70), r(t(8, 16), 129, 85, 69), r(t(8, 18), 150, 95, 90, .bodyMovement),
        ]).first)
        let avg = try #require(s.average)
        #expect(avg.systolic == 131)   // (132 + 129) / 2 = 130.5 → 131
        #expect(avg.diastolic == 86)   // 85.5 → 86
        #expect(avg.pulse == 70)       // 69.5 → 70
        #expect(avg.count == 2)
        #expect(s.cleanReadings.count == 2)
        #expect(s.flaggedReadings.count == 1)
    }

    @Test func allFlaggedSessionHasNoAverage() throws {
        let s = try #require(MeasurementSession.group([r(t(8, 14), 150, 95, 90, .cuffTooLoose)]).first)
        #expect(s.average == nil)
        #expect(s.last == nil)
    }

    @Test func lastIsTheLastCleanReading() throws {
        let s = try #require(MeasurementSession.group([
            r(t(8, 14), 132, 86, 70), r(t(8, 16), 128, 84, 68), r(t(8, 18), 150, 95, 90, .improperPosition),
        ]).first)
        #expect(s.last?.systolic == 128)
    }

    @Test func flaggedReadingsCanNeverBeSavedToHealth() {
        #expect(!MeasurementSession.canSaveToHealth(r(t(8, 0), 150, 95, 90, .bodyMovement)))
        #expect(!MeasurementSession.canSaveToHealth(r(t(8, 0), 150, 95, 90, .cuffTooLoose)))
        #expect(!MeasurementSession.canSaveToHealth(r(t(8, 0), 150, 95, 90, .improperPosition)))
        // Irregular heartbeat is information, not a bad measurement: the reading itself is valid.
        #expect(MeasurementSession.canSaveToHealth(r(t(8, 0), 130, 85, 90, .irregularHeartbeat)))
        #expect(MeasurementSession.canSaveToHealth(r(t(8, 0), 130, 85, 70)))
    }

    @Test func averageKeepsOneHealthIdentityAsTheSessionGrows() throws {
        let two = try #require(MeasurementSession.group([r(t(8, 14), 132, 86, 70), r(t(8, 16), 128, 84, 68)]).first)
        let three = try #require(MeasurementSession.group([r(t(8, 14), 132, 86, 70), r(t(8, 16), 128, 84, 68),
                                                          r(t(8, 19), 125, 82, 66)]).first)
        let a2 = try #require(two.average)
        let a3 = try #require(three.average)
        #expect(a2.syncIdentifier == a3.syncIdentifier)
        // A higher version replaces the older sample in Apple Health.
        #expect(a3.syncVersion > a2.syncVersion)
        #expect(a2.syncIdentifier == "openbp:BLEsmart_0000011FAA011F000001:u1:session:2026-11-23T08:14:00")
    }
}

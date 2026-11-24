// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Testing
@testable import BPKit

@Suite struct StandardBLSTests {
    @Test func decodesFixtures() throws {
        let fx = try Fixtures.load("bls/measurements.json", as: BLSFixtures.self)
        #expect(!fx.cases.isEmpty)
        for c in fx.cases {
            let raw = bytes(hex: c.hex)
            if c.error == "truncated" {
                #expect(throws: BLSDecodeError.truncated, "\(c.name)") { try StandardBLS.decodeMeasurement(raw) }
                continue
            }
            let e = try #require(c.expected)
            let m = try StandardBLS.decodeMeasurement(raw)
            #expect(m.unit.rawValue == e.unit, "\(c.name) unit")
            #expect(m.systolic == e.systolic, "\(c.name) systolic")
            #expect(m.diastolic == e.diastolic, "\(c.name) diastolic")
            #expect(m.meanArterialPressure == e.map, "\(c.name) map")
            #expect(m.timestamp?.description == e.timestamp, "\(c.name) timestamp")
            #expect(m.pulse == e.pulse, "\(c.name) pulse")
            #expect(m.userID == e.userId, "\(c.name) userID")
            if let s = e.status {
                let got = try #require(m.status, "\(c.name) status")
                #expect(got.bodyMovement == s.bodyMovement, "\(c.name)")
                #expect(got.cuffTooLoose == s.cuffTooLoose, "\(c.name)")
                #expect(got.irregularPulse == s.irregularPulse, "\(c.name)")
                #expect(got.improperPosition == s.improperPosition, "\(c.name)")
                #expect(got.pulseRange.rawValue == s.pulseRange, "\(c.name)")
            } else {
                #expect(m.status == nil, "\(c.name) status")
            }
        }
    }

    @Test func nanSystolicThrows() {
        // flags 0, systolic NaN, diastolic 80, MAP 93
        let raw: [UInt8] = [0x00, 0xFF, 0x07, 0x50, 0x00, 0x5D, 0x00]
        #expect(throws: BLSDecodeError.missingPressure) { try StandardBLS.decodeMeasurement(raw) }
    }

    @Test func emptyPacketIsTruncated() {
        #expect(throws: BLSDecodeError.truncated) { try StandardBLS.decodeMeasurement([]) }
    }
}

@Suite struct LocalDateTimeTests {
    @Test(arguments: [
        (2024, 2, 29, true), (2025, 2, 29, false), (1900, 2, 29, false), (2000, 2, 29, true),
        (2026, 4, 31, false), (2026, 12, 31, true), (2026, 0, 1, false), (2026, 1, 0, false),
    ])
    func validity(year: Int, month: Int, day: Int, valid: Bool) {
        #expect(LocalDateTime(year: year, month: month, day: day, hour: 0, minute: 0, second: 0).isValid == valid)
    }

    @Test func ordering() {
        let a = LocalDateTime(year: 2026, month: 1, day: 2, hour: 3, minute: 4, second: 5)
        let b = LocalDateTime(year: 2026, month: 1, day: 2, hour: 3, minute: 4, second: 6)
        #expect(a < b)
        #expect(a.description == "2026-01-02T03:04:05")
    }
}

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
            #expect(try StandardBLS.decodeMeasurement(raw) == Self.measurement(e), "\(c.name)")
        }
    }

    /// Fixture JSON → the value the decoder must return. One comparison per case keeps type-checking fast.
    static func measurement(_ e: BLSFixtures.Expected) -> BLSMeasurement {
        var status: BLSMeasurementStatus?
        if let s = e.status {
            status = BLSMeasurementStatus(bodyMovement: s.bodyMovement, cuffTooLoose: s.cuffTooLoose,
                                          irregularPulse: s.irregularPulse,
                                          pulseRange: PulseRange(rawValue: s.pulseRange) ?? .reserved,
                                          improperPosition: s.improperPosition)
        }
        let timestamp = e.timestamp.map(Self.parseTimestamp)
        return BLSMeasurement(unit: PressureUnit(rawValue: e.unit) ?? .mmHg, systolic: e.systolic,
                              diastolic: e.diastolic, meanArterialPressure: e.map, timestamp: timestamp,
                              pulse: e.pulse, userID: e.userId, status: status)
    }

    /// `2026-11-23T08:15:42` → LocalDateTime
    static func parseTimestamp(_ text: String) -> LocalDateTime {
        let n = text.split(whereSeparator: { "-T:".contains($0) }).map { Int($0)! }
        return LocalDateTime(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4], second: n[5])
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

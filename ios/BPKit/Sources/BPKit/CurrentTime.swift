// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Bluetooth SIG Current Time Service (0x1805), Current Time characteristic (0x2A2B). Spec: protocol/standard-bls.md

public enum CurrentTimeService {
    public static let serviceUUID = "1805"
    public static let currentTimeUUID = "2A2B"

    /// 10 bytes: year (u16 LE), month, day, hours, minutes, seconds, day of week (1 = Monday … 7 = Sunday),
    /// fractions256 (0), adjust reason (bit 0 = manual time update).
    public static func encode(_ time: LocalDateTime) -> [UInt8] {
        [UInt8(time.year & 0xFF), UInt8(time.year >> 8), UInt8(time.month), UInt8(time.day), UInt8(time.hour),
         UInt8(time.minute), UInt8(time.second), UInt8(time.isoDayOfWeek), 0, 0x01]
    }
}

extension CurrentTimeService {
    /// Nil if the value is too short or not a valid date (year 0 means unknown).
    public static func decode(_ bytes: [UInt8]) -> LocalDateTime? {
        guard bytes.count >= 7 else { return nil }
        let t = LocalDateTime(year: Int(bytes[0]) | Int(bytes[1]) << 8, month: Int(bytes[2]), day: Int(bytes[3]),
                              hour: Int(bytes[4]), minute: Int(bytes[5]), second: Int(bytes[6]))
        return t.year == 0 || !t.isValid ? nil : t
    }
}

extension LocalDateTime {
    /// ISO day of week: 1 = Monday … 7 = Sunday (Gregorian).
    public var isoDayOfWeek: Int {
        // Sakamoto's method: 0 = Sunday … 6 = Saturday.
        let offsets = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
        let y = month < 3 ? year - 1 : year
        let sundayBased = (y + y / 4 - y / 100 + y / 400 + offsets[month - 1] + day) % 7
        return sundayBased == 0 ? 7 : sundayBased
    }
}

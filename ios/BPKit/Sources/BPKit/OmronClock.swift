// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Spec: protocol/omron.md ("Time")

/// The device clock in the settings area: 10 bytes at settings offset 0x14.
/// Bytes: 2 kept bytes, month, year - 2000, hour, day, second, minute, 1 kept byte, checksum (sum of bytes 0-7, low 8 bits).
/// Byte 8 is not in the checksum and the device changes it by itself (captures: 0x95, then 0xFC). Keep it.
public enum OmronClock {
    public static let offset = 0x14
    public static let size = 10

    public static func decode(_ section: [UInt8]) -> LocalDateTime? {
        guard section.count == size else { return nil }
        let time = LocalDateTime(year: 2000 + Int(section[3]), month: Int(section[2]), day: Int(section[5]),
                                 hour: Int(section[4]), minute: Int(section[7]), second: min(Int(section[6]), 59))
        return time.isValid ? time : nil
    }

    /// `first2` are bytes 0-1 read from the device; `byte8` is byte 8. They are written back unchanged.
    public static func encode(_ time: LocalDateTime, keeping first2: [UInt8], byte8: UInt8 = 0x00) -> [UInt8] {
        precondition(first2.count == 2 && (2000...2255).contains(time.year), "bad clock input")
        let body = first2 + [UInt8(time.month), UInt8(time.year - 2000), UInt8(time.hour), UInt8(time.day),
                             UInt8(time.second), UInt8(time.minute)]
        let checksum = UInt8(body.reduce(0) { $0 + Int($1) } & 0xFF)
        return body + [byte8, checksum]
    }

    /// Encode a new time into a section read from the device, keeping the bytes we do not own.
    public static func update(_ section: [UInt8], to time: LocalDateTime) -> [UInt8] {
        precondition(section.count == size, "clock section must be \(size) bytes")
        return encode(time, keeping: Array(section.prefix(2)), byte8: section[8])
    }
}

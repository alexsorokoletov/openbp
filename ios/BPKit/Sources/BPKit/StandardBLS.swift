// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Spec: protocol/standard-bls.md

import Foundation

public enum PressureUnit: String, Sendable { case mmHg, kPa }

public enum PulseRange: String, Sendable { case inRange, aboveUpper, belowLower, reserved }

public struct BLSMeasurementStatus: Equatable, Sendable {
    public var bodyMovement: Bool
    public var cuffTooLoose: Bool
    public var irregularPulse: Bool
    public var pulseRange: PulseRange
    public var improperPosition: Bool
}

/// Decoded 0x2A35 Blood Pressure Measurement. Pressures are in mmHg (converted from kPa if needed).
public struct BLSMeasurement: Equatable, Sendable {
    public var unit: PressureUnit
    public var systolic: Int
    public var diastolic: Int
    public var meanArterialPressure: Int?
    public var timestamp: LocalDateTime?
    public var pulse: Int?
    public var userID: Int?
    public var status: BLSMeasurementStatus?
}

public enum BLSDecodeError: Error, Equatable {
    case truncated
    case missingPressure
}

public enum StandardBLS {
    public static let serviceUUID = "1810"
    public static let measurementUUID = "2A35"
    public static let featureUUID = "2A49"

    public static let kPaToMmHg = 7.50062

    public static func decodeMeasurement(_ bytes: [UInt8]) throws -> BLSMeasurement {
        var r = Reader(bytes: bytes)
        let flags = try r.u8()
        let unit: PressureUnit = flags & 0x01 == 0 ? .mmHg : .kPa
        func pressure(_ raw: UInt16) -> Int? {
            guard let v = sfloat(raw) else { return nil }
            return Int((unit == .kPa ? v * kPaToMmHg : v).rounded())
        }
        let sys = pressure(try r.u16()), dia = pressure(try r.u16()), map = pressure(try r.u16())

        var timestamp: LocalDateTime?
        if flags & 0x02 != 0 {
            let time = LocalDateTime(year: Int(try r.u16()), month: Int(try r.u8()), day: Int(try r.u8()),
                                  hour: Int(try r.u8()), minute: Int(try r.u8()), second: Int(try r.u8()))
            timestamp = time.year == 0 || time.month == 0 || time.day == 0 ? nil : time
        }
        let pulse = flags & 0x04 != 0 ? sfloat(try r.u16()).map { Int($0.rounded()) } : nil
        var userID: Int?
        if flags & 0x08 != 0 {
            let rawUser = try r.u8()
            userID = rawUser == 0xFF ? nil : Int(rawUser)
        }
        var status: BLSMeasurementStatus?
        if flags & 0x10 != 0 {
            let rawStatus = try r.u16()
            let range: PulseRange = switch (rawStatus >> 3) & 0x3 {
            case 0: .inRange
            case 1: .aboveUpper
            case 2: .belowLower
            default: .reserved
            }
            status = BLSMeasurementStatus(bodyMovement: rawStatus & 0x01 != 0, cuffTooLoose: rawStatus & 0x02 != 0,
                                          irregularPulse: rawStatus & 0x04 != 0, pulseRange: range,
                                          improperPosition: rawStatus & 0x20 != 0)
        }
        guard let sys, let dia else { throw BLSDecodeError.missingPressure }
        return BLSMeasurement(unit: unit, systolic: sys, diastolic: dia, meanArterialPressure: map,
                              timestamp: timestamp, pulse: pulse, userID: userID, status: status)
    }

    /// IEEE 11073 16-bit SFLOAT. Returns nil for NaN, NRes, ±INFINITY and the reserved value.
    public static func sfloat(_ raw: UInt16) -> Double? {
        if [0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801].contains(raw) { return nil }
        var mantissa = Int(raw & 0x0FFF)
        if mantissa >= 0x0800 { mantissa -= 0x1000 }
        var exponent = Int(raw >> 12)
        if exponent >= 0x8 { exponent -= 0x10 }
        return Double(mantissa) * pow(10, Double(exponent))
    }

    struct Reader {
        let bytes: [UInt8]
        var i = 0
        mutating func u8() throws -> UInt8 {
            guard i < bytes.count else { throw BLSDecodeError.truncated }
            defer { i += 1 }
            return bytes[i]
        }
        mutating func u16() throws -> UInt16 {
            let low = try u8()
            let high = try u8()
            return UInt16(low) | UInt16(high) << 8
        }
    }
}

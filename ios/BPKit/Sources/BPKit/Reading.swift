// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// One blood pressure reading, from any source (Omron memory or standard BLS).
public struct Reading: Hashable, Sendable, Codable {
    public struct Flags: OptionSet, Hashable, Sendable, Codable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bodyMovement = Flags(rawValue: 1 << 0)
        public static let irregularHeartbeat = Flags(rawValue: 1 << 1)
        public static let cuffTooLoose = Flags(rawValue: 1 << 2)
        public static let improperPosition = Flags(rawValue: 1 << 3)
    }

    /// Stable device ID, for example the advertised name `BLEsmart_00000119AA0119000001`.
    public var deviceID: String
    /// User slot on the device (1 or 2).
    public var user: Int
    public var systolic: Int
    public var diastolic: Int
    public var pulse: Int?
    /// Wall-clock time from the device (no zone). Nil if the device sent none.
    public var deviceTime: LocalDateTime?
    public var flags: Flags
    /// Raw record bytes, part of the storage identity.
    public var raw: [UInt8]
    /// Memory slot on the device (Omron memory reads). Nil for readings pushed over standard BLS.
    public var slot: Int?

    public init(deviceID: String, user: Int, systolic: Int, diastolic: Int, pulse: Int?, deviceTime: LocalDateTime?,
                flags: Flags, raw: [UInt8], slot: Int? = nil) {
        self.deviceID = deviceID
        self.user = user
        self.systolic = systolic
        self.diastolic = diastolic
        self.pulse = pulse
        self.deviceTime = deviceTime
        self.flags = flags
        self.raw = raw
        self.slot = slot
    }

    /// Storage identity for duplicate detection: device + user + raw bytes. Raw bytes stay unique even when a
    /// stopped clock gives many readings the same time. Falls back to the time when there are no raw bytes.
    /// Parts: device, user, time (or "no-time"), values, slot, raw bytes. Values keep same-second readings apart
    /// when there are no raw bytes; the slot keeps identical bytes in two slots apart (stopped clock).
    public var storageKey: String {
        var key = "openbp:\(deviceID):u\(user):\(deviceTime?.description ?? "no-time"):\(valuesText)"
        if let slot { key += ":s\(slot)" }
        if !raw.isEmpty { key += ":raw:" + raw.map { String(format: "%02x", $0) }.joined() }
        return key
    }

    var valuesText: String { "\(systolic)/\(diastolic)/\(pulse.map(String.init) ?? "-")" }

    /// Apple Health sync identifier: device + user + time. Use only for dated readings
    /// (HealthPolicy never writes undated ones).
    /// The values are part of it, so two different readings in the same second stay two entries.
    public var syncIdentifier: String {
        "openbp:\(deviceID):u\(user):\(deviceTime?.description ?? "undated"):\(valuesText)"
    }
}

/// A reading after the dating rule: `isDated` false means its time must not be trusted.
public struct DatedReading: Hashable, Sendable {
    public var reading: Reading
    public var isDated: Bool
    public init(reading: Reading, isDated: Bool) {
        self.reading = reading
        self.isDated = isDated
    }
}

/// Decides which device times can be trusted.
public enum DatingRule {
    /// A reading is undated if it has no time, carries the frozen clock value, is more than a day in the future,
    /// or shares its exact time with 2 or more other readings of the same device and user (a stopped clock).
    /// - Parameter frozenClock: the device clock value read before the app first set it (a frozen clock stamps
    ///   every reading with this value).
    public static func classify(_ readings: [Reading], frozenClock: LocalDateTime?, now: LocalDateTime) -> [DatedReading] {
        classifyNew(readings, known: [], frozenClock: frozenClock, now: now)
    }

    /// Classifies new readings only. `known` readings keep their status (sticky): a reading never flips from dated
    /// to undated (or back) later, because it may already be in Apple Health. Same-time counts include `known`.
    public static func classifyNew(_ readings: [Reading], known: [DatedReading], frozenClock: LocalDateTime?,
                                   now: LocalDateTime) -> [DatedReading] {
        var counts: [String: Int] = [:]
        for r in known.map(\.reading) + readings {
            guard let time = r.deviceTime else { continue }
            counts[sameTimeKey(r, time), default: 0] += 1
        }
        return readings.map { r in
            guard let time = r.deviceTime else { return DatedReading(reading: r, isDated: false) }
            let frozen = time == frozenClock
            let future = time.seconds(since: now) > 86_400
            let stoppedClock = counts[sameTimeKey(r, time), default: 0] >= minimumSameTime
            return DatedReading(reading: r, isDated: !(frozen || future || stoppedClock))
        }
    }

    static let minimumSameTime = 3

    private static func sameTimeKey(_ r: Reading, _ time: LocalDateTime) -> String {
        "\(r.deviceID)|\(r.user)|\(time)"
    }
}

public enum ReadingStoreLogic {
    /// Adds the incoming readings that are not stored yet (same `storageKey`).
    public static func merge(existing: [Reading], incoming: [Reading]) -> (added: [Reading], all: [Reading]) {
        var known = Set(existing.map(\.storageKey))
        var added: [Reading] = []
        for r in incoming where known.insert(r.storageKey).inserted {
            added.append(r)
        }
        return (added, existing + added)
    }
}

/// Which readings go to Apple Health.
public struct HealthPolicy: Sendable {
    public var ownerUser: Int
    /// Phone time when the user turned Apple Health on. Older readings need the one-time import.
    public var enabledAt: LocalDateTime

    public init(ownerUser: Int, enabledAt: LocalDateTime) {
        self.ownerUser = ownerUser
        self.enabledAt = enabledAt
    }

    /// - Parameter zone: the zone the device time is in (the phone's zone). A wall time that does not exist there
    ///   (spring-forward gap) has no real date and is not written.
    public func shouldWrite(_ reading: DatedReading, zone: TimeZone, includeOlder: Bool = false) -> Bool {
        guard reading.isDated, let time = reading.reading.deviceTime, reading.reading.user == ownerUser,
              time.date(in: zone) != nil else {
            return false
        }
        return includeOlder || time >= enabledAt
    }
}

extension Reading {
    /// From an Omron memory entry: raw bytes and slot are always kept (they are part of the identity).
    public init(omron entry: OmronEntry, deviceID: String, user: Int) {
        let record = entry.record
        var flags: Flags = []
        if record.bodyMovement { flags.insert(.bodyMovement) }
        if record.irregularHeartbeat { flags.insert(.irregularHeartbeat) }
        self.init(deviceID: deviceID, user: user, systolic: record.systolic, diastolic: record.diastolic,
                  pulse: record.pulse, deviceTime: record.timestamp, flags: flags, raw: entry.raw, slot: entry.slot)
    }
}

extension LocalDateTime {
    /// The moment this wall-clock time names in `zone`. Nil if it does not exist there (DST gap).
    public func date(in zone: TimeZone) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let date = calendar.date(from: components) else { return nil }
        // A wall time in a DST gap is moved by Calendar; reject it instead of shifting the reading.
        let back = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return back == components ? date : nil
    }
}

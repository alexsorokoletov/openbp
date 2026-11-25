// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Readings of one person on one device taken close together (each within `gap` of the previous one).
/// Guidance (for example AHA) is to take 2–3 readings and use the average.
public struct MeasurementSession: Hashable, Sendable {
    public struct Average: Hashable, Sendable {
        public var systolic: Int
        public var diastolic: Int
        public var pulse: Int?
        /// Number of clean readings in the average.
        public var count: Int
        /// Same for the whole session, so saving again replaces the earlier average in Apple Health.
        public var syncIdentifier: String
        /// Grows with the session, so the newer average wins.
        public var syncVersion: Int
    }

    public static let gap = 10 * 60
    public static var gapMinutes: Int { gap / 60 }

    public var readings: [Reading]

    public var start: LocalDateTime { readings.first?.deviceTime ?? LocalDateTime(year: 2000, month: 1, day: 1, hour: 0, minute: 0, second: 0) }
    public var end: LocalDateTime { readings.last?.deviceTime ?? start }

    /// Stable for the session (the same as the average's sync identifier).
    public var sessionID: String? {
        readings.first.map { "openbp:\($0.deviceID):u\($0.user):session:\(start)" }
    }

    public var cleanReadings: [Reading] { readings.filter(Self.canSaveToHealth) }
    public var flaggedReadings: [Reading] { readings.filter { !Self.canSaveToHealth($0) } }
    public var last: Reading? { cleanReadings.last }

    public var average: Average? {
        let clean = cleanReadings
        guard let first = readings.first, !clean.isEmpty else { return nil }
        func mean(_ values: [Int]) -> Int { Int((Double(values.reduce(0, +)) / Double(values.count)).rounded()) }
        let pulses = clean.compactMap(\.pulse)
        return Average(systolic: mean(clean.map(\.systolic)), diastolic: mean(clean.map(\.diastolic)),
                       pulse: pulses.isEmpty ? nil : mean(pulses), count: clean.count,
                       syncIdentifier: sessionID ?? "openbp:\(first.deviceID)",
                       syncVersion: readings.count)
    }

    /// Groups dated readings, oldest session first. Readings without a time are ignored.
    /// - Parameter instant: the real moment of each reading, when known (stored at import). Order and gaps use it,
    ///   so a time-zone change or a clock moved back between imports cannot merge or reorder measurements.
    ///   Without it, the device wall time is used.
    public static func group(_ readings: [Reading], instant: (Reading) -> Date? = { _ in nil }) -> [MeasurementSession] {
        // Seconds on one scale per reading: the instant if known, else the wall time.
        func when(_ r: Reading) -> Double? {
            if let date = instant(r) { return date.timeIntervalSince1970 }
            return r.deviceTime.map { Double($0.secondsSinceEpoch) }
        }
        let timed = readings.compactMap { r in when(r).map { (reading: r, at: $0) } }
        let byPerson = Dictionary(grouping: timed) { "\($0.reading.deviceID)|\($0.reading.user)" }
        var sessions: [(session: MeasurementSession, at: Double)] = []
        for group in byPerson.values {
            let sorted = group.sorted { $0.at < $1.at }
            var current: [Reading] = []
            var startAt = 0.0
            var previousAt: Double?
            for item in sorted {
                if let previousAt, item.at - previousAt > Double(gap) {
                    sessions.append((MeasurementSession(readings: current), startAt))
                    current = []
                }
                if current.isEmpty { startAt = item.at }
                current.append(item.reading)
                previousAt = item.at
            }
            if !current.isEmpty { sessions.append((MeasurementSession(readings: current), startAt)) }
        }
        return sessions.sorted { $0.at < $1.at }.map(\.session)
    }

    /// A reading flagged as a bad measurement (movement, loose cuff, wrong position) never goes to Apple Health.
    /// Irregular heartbeat is information about the heart, not a bad measurement.
    public static func canSaveToHealth(_ reading: Reading) -> Bool {
        reading.flags.isDisjoint(with: [.bodyMovement, .cuffTooLoose, .improperPosition])
    }
}

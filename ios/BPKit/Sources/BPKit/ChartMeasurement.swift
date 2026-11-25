// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// One measurement on a chart: the clean average of a session, at the moment of its first reading.
public struct ChartMeasurement: Identifiable, Hashable, Sendable {
    public let id: String
    public let measurement: Insights.Measurement

    public init(id: String, measurement: Insights.Measurement) {
        self.id = id
        self.measurement = measurement
    }

    public var systolic: Int { measurement.systolic }
    public var diastolic: Int { measurement.diastolic }
    public var date: Date { measurement.at }
    public var category: BPCategory { BPCategory(systolic: systolic, diastolic: diastolic) }

    /// One per session with clean readings and a known instant, oldest first.
    /// - Parameter instant: the moment stored at import for a reading.
    public static func from(sessions: [MeasurementSession], instant: (Reading) -> Date?) -> [ChartMeasurement] {
        sessions.compactMap { s in
            guard let avg = s.average, let first = s.readings.first, let at = instant(first) else { return nil }
            return ChartMeasurement(id: s.sessionID ?? "\(at)",
                                    measurement: Insights.Measurement(systolic: avg.systolic, diastolic: avg.diastolic, at: at))
        }
        .sorted { $0.date < $1.date }
    }
}

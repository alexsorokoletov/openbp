// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import Foundation
import SwiftData

/// A monitor that the user set up in this app.
@Model
final class Monitor {
    /// The advertised name, for example `BLEsmart_00000119AA0119000001`. Stable per device.
    @Attribute(.unique) var deviceID: String
    /// iOS identifier of the peripheral (used to reconnect without scanning).
    var peripheralID: UUID
    var modelID: String
    /// The user button on the monitor that belongs to the owner of this phone (1 or 2).
    var ownerUser: Int
    var pairedAt: Date
    /// The device clock value read before this app first set it. A stopped clock stamps readings with it.
    var frozenClock: LocalDateTime?
    var lastReadAt: Date?

    init(deviceID: String, peripheralID: UUID, modelID: String, ownerUser: Int, pairedAt: Date) {
        self.deviceID = deviceID
        self.peripheralID = peripheralID
        self.modelID = modelID
        self.ownerUser = ownerUser
        self.pairedAt = pairedAt
    }

    var model: OmronModel? { OmronModel.all.first { $0.id == modelID } }
    var displayName: String { model?.displayName ?? "Blood pressure monitor" }
    var isWrist: Bool { model?.isWrist ?? false }
}

/// One stored reading. `isDated` is decided once when the reading arrives (DatingRule, sticky).
@Model
final class StoredReading {
    @Attribute(.unique) var storageKey: String
    var deviceID: String
    var user: Int
    var systolic: Int
    var diastolic: Int
    var pulse: Int?
    var deviceTime: LocalDateTime?
    var flagsRaw: Int
    var raw: [UInt8]
    var slot: Int?
    var isDated: Bool
    /// The real moment, from `deviceTime` in the phone's zone at import. Nil when undated or in a DST gap.
    var measuredAt: Date?
    var savedToHealth: Bool
    var addedAt: Date
    /// Undated readings: the date the user set by hand (saved to Apple Health as "entered by user").
    var manualDate: Date?
    /// HealthKit sync version of the hand-dated entry; each change writes a higher one.
    var manualHealthVersion: Int = 0

    init(_ dated: DatedReading, zone: TimeZone, addedAt: Date) {
        let r = dated.reading
        storageKey = r.storageKey
        deviceID = r.deviceID
        user = r.user
        systolic = r.systolic
        diastolic = r.diastolic
        pulse = r.pulse
        deviceTime = r.deviceTime
        flagsRaw = r.flags.rawValue
        raw = r.raw
        slot = r.slot
        let instant = dated.isDated ? r.deviceTime?.date(in: zone) : nil
        // A wall time that does not exist in this zone (spring-forward gap) has no instant: treat it as undated,
        // so it stays visible and can get a date by hand.
        isDated = instant != nil
        measuredAt = instant
        savedToHealth = false
        self.addedAt = addedAt
    }

    var reading: Reading {
        Reading(deviceID: deviceID, user: user, systolic: systolic, diastolic: diastolic, pulse: pulse,
                deviceTime: deviceTime, flags: Reading.Flags(rawValue: flagsRaw), raw: raw, slot: slot)
    }

    var dated: DatedReading { DatedReading(reading: reading, isDated: isDated) }
    var flags: Reading.Flags { Reading.Flags(rawValue: flagsRaw) }
}

/// What the user decided for one measurement session (Apple Health review).
@Model
final class SessionDecision {
    enum Choice: String, Codable { case average, last, single, skip }

    /// `MeasurementSession.Average.syncIdentifier`: stable for the session.
    @Attribute(.unique) var sessionID: String
    var choiceRaw: String
    /// How many readings the session had when the user decided. A newer reading in the session asks again.
    var readingCount: Int
    var decidedAt: Date
    /// Apple Health sync identifier of what was written (nil for skip).
    var healthSyncID: String?
    /// HealthKit sync version of the written entry. Each new decision writes a higher one.
    var healthVersion: Int = 0
    /// Storage keys of the session's readings, so the decision is found again if the session is regrouped
    /// (for example a reading with an earlier time arrives and changes the session's first reading).
    var memberKeys: [String] = []

    init(sessionID: String, choice: Choice, readingCount: Int, healthSyncID: String?, healthVersion: Int) {
        self.sessionID = sessionID
        choiceRaw = choice.rawValue
        self.readingCount = readingCount
        decidedAt = .now
        self.healthSyncID = healthSyncID
        self.healthVersion = healthVersion
    }

    var choice: Choice { Choice(rawValue: choiceRaw) ?? .skip }
}

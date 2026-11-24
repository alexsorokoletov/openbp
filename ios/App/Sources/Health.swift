// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import Foundation
import HealthKit

/// Writes readings to Apple Health. Duplicates are prevented by HealthKit's sync identifier:
/// a sample with the same `HKMetadataKeySyncIdentifier` and version from this app replaces the old one.
actor HealthWriter {
    private let store = HKHealthStore()

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var shareTypes: Set<HKSampleType> {
        [HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic), HKQuantityType(.heartRate)]
    }

    /// Shows Apple's permission sheet (only the first time).
    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: shareTypes, read: [])
    }

    /// True if the user allowed saving blood pressure. (Read permission can never be checked.)
    var canWrite: Bool {
        store.authorizationStatus(for: HKQuantityType(.bloodPressureSystolic)) == .sharingAuthorized
    }

    /// One Health entry per session: whatever the user chose (average, last, one reading) is written under the
    /// session's sync identifier. A higher `version` replaces the earlier entry instead of adding a second one.
    func writeSession(syncID: String, version: Int, systolic: Int, diastolic: Int, pulse: Int?, start: Date, end: Date,
                      readingCount: Int, deviceName: String, modelID: String, deviceID: String,
                      userEnteredDate: Bool = false) async throws {
        try await write(systolic: systolic, diastolic: diastolic, pulse: pulse, start: start, end: end, syncID: syncID,
                        version: version, readingCount: readingCount, deviceName: deviceName, modelID: modelID,
                        deviceID: deviceID, userEnteredDate: userEnteredDate)
    }

    /// Deletes the entry written under `syncID` (correlation and its samples).
    func delete(syncID: String) async throws {
        let ids = [syncID, syncID + ":sys", syncID + ":dia", syncID + ":hr"]
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ids)
        for type in Self.allTypes {
            _ = try await store.deleteObjects(of: type, predicate: predicate)
        }
    }

    private static let allTypes: [HKObjectType] = [HKCorrelationType(.bloodPressure), HKQuantityType(.bloodPressureSystolic),
                                                   HKQuantityType(.bloodPressureDiastolic), HKQuantityType(.heartRate)]

    private func write(systolic sysValue: Int, diastolic diaValue: Int, pulse: Int?, start: Date, end date: Date,
                       syncID id: String, version: Int, readingCount: Int, deviceName: String, modelID: String,
                       deviceID: String, userEnteredDate: Bool = false) async throws {
        let device = HKDevice(name: deviceName, manufacturer: "Omron", model: modelID, hardwareVersion: nil,
                              firmwareVersion: nil, softwareVersion: nil, localIdentifier: deviceID,
                              udiDeviceIdentifier: nil)
        func metadata(_ suffix: String) -> [String: Any] {
            [HKMetadataKeySyncIdentifier: id + suffix, HKMetadataKeySyncVersion: version,
             // A date set by hand is marked as entered by the user.
             HKMetadataKeyWasUserEntered: userEnteredDate, "OBloodPressureReadingCount": readingCount]
        }
        let mmHg = HKUnit.millimeterOfMercury()
        let systolic = HKQuantitySample(type: HKQuantityType(.bloodPressureSystolic),
                                        quantity: HKQuantity(unit: mmHg, doubleValue: Double(sysValue)),
                                        start: start, end: date, device: device, metadata: metadata(":sys"))
        let diastolic = HKQuantitySample(type: HKQuantityType(.bloodPressureDiastolic),
                                         quantity: HKQuantity(unit: mmHg, doubleValue: Double(diaValue)),
                                         start: start, end: date, device: device, metadata: metadata(":dia"))
        let correlation = HKCorrelation(type: HKCorrelationType(.bloodPressure), start: start, end: date,
                                        objects: [systolic, diastolic], device: device, metadata: metadata(""))
        var objects: [HKObject] = [correlation]
        // HealthKit rejects the whole batch if one object is not allowed: add the pulse only with Heart Rate permission.
        if let pulse, store.authorizationStatus(for: HKQuantityType(.heartRate)) == .sharingAuthorized {
            let bpm = HKUnit.count().unitDivided(by: .minute())
            objects.append(HKQuantitySample(type: HKQuantityType(.heartRate),
                                            quantity: HKQuantity(unit: bpm, doubleValue: Double(pulse)),
                                            start: start, end: date, device: device, metadata: metadata(":hr")))
        }
        try await store.save(objects)
    }

    /// Deletes every sample this app saved.
    func removeAll() async throws {
        let predicate = HKQuery.predicateForObjects(from: HKSource.default())
        for type in Self.allTypes {
            _ = try await store.deleteObjects(of: type, predicate: predicate)
        }
    }
}

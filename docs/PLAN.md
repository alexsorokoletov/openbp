# Plan

## Goal

Read blood pressure records from Bluetooth monitors without vendor apps. Keep the data on the device. Support more brands through a driver layer.

## Scope (phase 1: iOS)

1. **Protocol spec** (`protocol/`)
   - Standard BLS: service 0x1810, Blood Pressure Measurement 0x2A35, Feature 0x2A49, Record Access Control Point (if the device has it).
   - Omron: pairing key write, memory (EEPROM) read, record format for HEM-7600T and HEM-6232T, user slots 1 and 2, new-record counter, time sync.
   - Byte-level fixtures: recorded raw bytes and the expected decoded records.
2. **BPKit** (Swift package, `ios/BPKit`)
   - `Transport`: CoreBluetooth scan, connect, pair, read, write, notify.
   - `Driver` protocol: `canHandle(advertisement)`, `pair()`, `fetchRecords(since:)`, `syncTime()`.
   - `StandardBLSDriver` and `OmronDriver`.
   - Tests first (red, then green) against the fixtures.
3. **App** (SwiftUI, `ios/App`)
   - Profiles (family members). Each profile maps to a device and a user slot.
   - Local storage (SwiftData). Do not add a duplicate when you sync again.
   - Apple Health write (systolic, diastolic, pulse), only for the profile of the phone owner.
   - CSV export. PDF report later.

## Phase 2: Android

Same layers in Kotlin. Use the same `protocol/` fixtures. Write to Health Connect.

## Phase 3: Publish

- App Store and Google Play. F-Droid for Android.
- Privacy label: "Data not collected". No backend.
- Make no diagnosis claims. The app only shows and exports values from the monitor.
- Make the repo public.

## Constraints and risks

- The monitor bonds to one phone. Remove it from the Omron Connect app and from iOS Bluetooth settings first.
- Some newer Omron models encrypt traffic (for example M2+ Connect, M4 Connect AFib). We cannot support them now.
- omblepy has no license. Use it only as documentation. Do not copy code.
- BLE does not work in the iOS Simulator. Test on a real iPhone.
- An Apple developer account is necessary for the HealthKit entitlement.

## Success criteria

| Case | How to check |
|---|---|
| Decoders are correct | Unit tests on fixtures pass |
| Pairing works | Pair each monitor from the app. The `-P-` on the monitor display changes to a square. |
| Full readout | Number of synced records equals the number in the monitor memory |
| Values are correct | The last 3 records match the monitor display |
| No duplicates | Sync two times. The record count does not change. |
| Health write | The records show in the Health app |
| CSV | The file opens in Numbers with correct columns |

# Protocol specs

These specs describe how openbp talks to blood pressure monitors over Bluetooth Low Energy (BLE). The iOS and Android code use the same specs and the same test fixtures.

| File | Contents |
|---|---|
| [standard-bls.md](standard-bls.md) | Bluetooth SIG Blood Pressure Service (0x1810). Many brands use it. |
| [omron.md](omron.md) | Omron vendor protocol: pairing key, memory read, record format. |
| [fixtures/](fixtures/) | Raw bytes and the expected decoded values. Unit tests on both platforms use them. |
| [tools/MakeFixtures.swift](tools/MakeFixtures.swift) | Makes the synthetic fixtures from the spec. Run `swift protocol/tools/MakeFixtures.swift` from the repo root. |

## Fixture rules

- Each fixture file has a `source` field: `synthetic` (made from the spec) or `capture` (recorded from a real device).
- Synthetic fixtures only prove that the code agrees with the spec. Capture fixtures prove that the spec agrees with the device. Add a capture fixture for each supported model before you mark the model as supported.
- Remove personal data from captures before you commit them. Change the timestamps if necessary. Keep the bytes valid (checksums too).

## Sources

- Bluetooth SIG: Blood Pressure Profile 1.1 and Blood Pressure Service 1.1 specifications, and GATT Specification Supplement (characteristic formats).
- Omron: community research, mainly [omblepy](https://github.com/userx14/omblepy) (device table, issues #21, #58, #66) and [UBPM](https://codeberg.org/LazyT/ubpm). omblepy has no license. We use it only as a description of the protocol. We do not copy its code.

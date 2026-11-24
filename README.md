# openbp

Open, vendor-neutral apps for Bluetooth blood pressure monitors.

- No vendor account. No cloud. The app does not collect or sell data.
- Readings stay on the phone. You can write them to Apple Health or Health Connect, and export them to CSV (PDF report is planned).
- Drivers for the standard Bluetooth Blood Pressure Service (0x1810) and for vendor-specific protocols.

Status: early work. Not a medical device. The app shows the values that the monitor measured. It does not diagnose.

## Layout

| Path | Contents |
|---|---|
| `protocol/` | Protocol specs and byte-level test fixtures. iOS and Android use the same fixtures. |
| `ios/BPKit` | Swift package: protocol decoders, framing, read plans. Run `swift test` in this folder. |
| `ios/` | SwiftUI app (planned). |
| `android/` | Kotlin library and app (planned). |
| `docs/` | Plan and design notes. |

## Supported devices (target)

| Device | Model | Driver | Status |
|---|---|---|---|
| Omron Evolv (BP7000) | HEM-7600T | Omron | planned |
| Omron 7 Series Wrist (BP654) | HEM-6232T (to verify) | Omron | planned |
| Any monitor with standard BLS (0x1810) | — | Standard | planned |

## License

Apache-2.0. See [LICENSE](LICENSE).

Vendor protocol support is a clean-room implementation. Community research (for example [omblepy](https://github.com/userx14/omblepy)) is used only as protocol documentation. We do not copy code from it.

# openbp

Your blood pressure readings belong to you. openbp reads your monitor over Bluetooth and saves the readings to Apple Health, with no manufacturer account and no cloud.

Open, vendor-neutral apps for Bluetooth blood pressure monitors.

- No vendor account. No cloud. The app does not collect, send or sell data.
- Readings stay on the phone. You can save them to Apple Health and share a PDF report with your doctor. CSV export is planned.
- Drivers for the standard Bluetooth Blood Pressure Service (0x1810) and for vendor-specific protocols.

Status: early work. iOS app works with the devices below. Android is planned.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/demo-dark.png">
  <img alt="OBloodPressure on iPhone: home, chart, review and save, all readings" src="docs/screenshots/demo-light.png">
</picture>

<sub>Sample data from the app's demo mode, not a real person. Update with <code>scripts/update-screenshots.sh</code>.</sub>

> **Not a medical device.** The app shows the values that the monitor measured. It does not diagnose, and it does not give medical advice. Talk to your doctor about your readings.

## Privacy

- The app has no server and no analytics. It does not connect to the internet.
- Readings are stored on the phone only (app storage, with iOS file protection).
- Apple Health: off by default. When you turn it on, the app writes only the readings that you choose to save.
- Logs on the phone do not contain readings or the pairing key. A diagnostics report is made only when you tap to share it.

## Supported devices

| Device | Model | Driver | Status |
|---|---|---|---|
| Omron Evolv (BP7000) | HEM-7600T | Omron pairing + standard BLS | Tested on one unit |
| Omron 7 Series Wrist (BP654) | HEM-6320T | Omron | Tested on one unit |
| Any monitor with standard BLS (0x1810) | — | Standard | Should work, not tested |

Do you have another monitor? Open a "Device support" issue.

## Layout

| Path | Contents |
|---|---|
| `protocol/` | Protocol specs, redacted device captures and byte-level test fixtures. iOS and Android use the same fixtures. |
| `ios/BPKit` | Swift package: protocol decoders, framing, read plans, chart and reading logic. |
| `ios/App` | OBloodPressure, the SwiftUI app. |
| `ios/Probe` | BP Probe, a developer tool that records device traffic. |
| `android/` | Kotlin library and app (planned). |
| `docs/` | Plan, design notes and README screenshots. |

## Build

Needs Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
cd ios/BPKit && swift test                      # library tests, no device needed
cp ios/Config/Local.xcconfig.example ios/Config/Local.xcconfig   # set your team ID and bundle ID prefix
cd ios/App && xcodegen && open OBloodPressure.xcodeproj
```

Without `Local.xcconfig` the app builds and runs in the simulator (`-demo` shows sample data). A real iPhone needs your Apple team ID. Bluetooth and Apple Health need a real iPhone.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Security or privacy problem? See [SECURITY.md](SECURITY.md).

## License

Apache-2.0. See [LICENSE](LICENSE).

Vendor protocol support is a clean-room implementation. Community research (for example [omblepy](https://github.com/userx14/omblepy)) is used only as protocol documentation. We do not copy code from it.

## Trademarks

Omron, Evolv and other product names are trademarks of their owners. openbp is not affiliated with, endorsed by or supported by Omron Healthcare or any device maker. Names are used only to identify compatible devices.

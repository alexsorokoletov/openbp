# Device captures (ground truth)

Real traffic recorded with the BP Probe app on an iPhone (iOS), 2026-11-23. The folders per device hold the parts of the probe logs that matter.

> **Redacted.** Device IDs, the phone-side peripheral IDs and the pairing key are fake. All blood pressure and pulse values are synthetic, and bytes 12–13 of each Omron record are scrambled. The byte layout, times, flags and frame checksums are real and valid. Made with `protocol/tools/redact_captures.py`.
>
> To add a capture: pull the log with `scripts/pull-probe-log.sh` (it goes to a private captures repo, not to this one), copy the part that matters into a file here, run `python3 protocol/tools/redact_captures.py <file>`, and read the result before you commit it.

| Device | Model | Name prefix | Firmware | Services |
|---|---|---|---|---|
| Omron 7 Series Wrist (BP654) | HEM-6320T | `BLEsmart_00000119…` | C.00.79G-02 | 180A, Omron |
| Omron Evolv (BP7000) | HEM-7600T | `BLEsmart_0000011F…` | D.00.7FA-12 | 180A, Omron, 1810 (BLS), 180F (battery), 1805 (current time) |

## Findings

1. **Pairing works on iOS** for both devices (`02…` → `82 0F` once, then `82 00`; key write → `80 00`). The macOS risk from omblepy #66 did not happen.
2. **Model code in the name.** `BLEsmart_0000` + 4 hex digits: `0119` = HEM-6320T, `011F` = HEM-7600T. The same bytes appear in the start-session reply (`…94 01 19 …` / `…94 01 1F …`).
3. **Model name.** HEM-7600T reports `BP7000` in 0x2A24. HEM-6320T reports only `BLEsmart`.
4. **HEM-6320T records** (`hem-6320t-bp654/ringbuffer-user1.hex`, 100 records): systolic, diastolic and pulse decoded with layout C to plausible values in the original capture (the values here are synthetic). All 100 records have the same time bytes (`…51 15 aa 17 ff…` → 2017-05-13 10:31:59). The device clock was not set; this is a placeholder, not a time.
5. **HEM-7600T standard BLS** (`hem-7600t-bp7000/listen-bls.txt`): 33 stored records sent as indications (the file has 36 `2A35` lines; 3 are headers), flags `0x16` (timestamp, pulse, status), timestamp all zero = "unknown". The device clock was not set.
6. Start session needed one resend on both devices (first reply came after the 1 s timeout).

## To verify

- Values in `ringbuffer-user1.hex` against the device display (memory view).
- Records after a clock set get correct times (HEM-6320T: Omron clock area; HEM-7600T: 0x2A2B).

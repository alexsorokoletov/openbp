# Device captures (ground truth)

Real traffic recorded with the BP Probe app on an iPhone 17 Pro (iOS), 2026-11-23.
`raw/` holds the full probe logs (`scripts/pull-probe-log.sh` adds a new one). The folders per device hold the parts of those logs that matter.

> ⚠️ PRIVATE DATA. These files contain real blood pressure readings, the pairing key that this app wrote (`00112233…`) and device IDs. Redact them before the repo becomes public.

| Device | Model | Name prefix | Firmware | Services |
|---|---|---|---|---|
| Omron 7 Series Wrist (BP654) | HEM-6320T | `BLEsmart_00000119…` | C.00.79G-02 | 180A, Omron |
| Omron Evolv (BP7000) | HEM-7600T | `BLEsmart_0000011F…` | D.00.7FA-12 | 180A, Omron, 1810 (BLS), 180F (battery), 1805 (current time) |

## Findings

1. **Pairing works on iOS** for both devices (`02…` → `82 0F` once, then `82 00`; key write → `80 00`). The macOS risk from omblepy #66 did not happen.
2. **Model code in the name.** `BLEsmart_0000` + 4 hex digits: `0119` = HEM-6320T, `011F` = HEM-7600T. The same bytes appear in the start-session reply (`…94 01 19 …` / `…94 01 1F …`).
3. **Model name.** HEM-7600T reports `BP7000` in 0x2A24. HEM-6320T reports only `BLEsmart`.
4. **HEM-6320T records** (`hem-6320t-bp654/ringbuffer-user1.hex`, 100 records): systolic, diastolic and pulse decode with layout C to plausible values. All 100 records have the same time bytes (`…51 15 aa 17 ff…` → 2017-05-13 10:31:59). The device clock was not set; this is a placeholder, not a time.
5. **HEM-7600T standard BLS** (`hem-7600t-bp7000/listen-bls.txt`): 33 stored records sent as indications (the file has 36 `2A35` lines; 3 are headers), flags `0x16` (timestamp, pulse, status), timestamp all zero = "unknown". The device clock was not set.
6. Start session needed one resend on both devices (first reply came after the 1 s timeout).

## To verify

- Values in `ringbuffer-user1.hex` against the device display (memory view).
- Records after a clock set get correct times (HEM-6320T: Omron clock area; HEM-7600T: 0x2A2B).

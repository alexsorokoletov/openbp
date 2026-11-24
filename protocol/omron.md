# Omron vendor protocol

This spec describes the protocol that older Omron "Connect" monitors use. We wrote it from community research (see [README](README.md#sources)). Items marked **unverified** need a test on a real device.

Newer models (for example HEM-7188T M2+ Connect, HEM-7196T M4 Connect AFib) encrypt the traffic. This spec does not apply to them.

## Model table

| Model | Sold as | Users × records | User 1 start | User 2 start | Settings read | Settings write | Record layout |
|---|---|---|---|---|---|---|---|
| HEM-7600T | Evolv, BP7000 | 1 × 100 | 0x02AC | — | 0x0260 | 0x0286 | Layout A |
| HEM-6232T | RS7 Intelli IT | 2 × 100 | 0x02E8 | 0x0860 | 0x0260 | 0x02A4 | Layout B |
| HEM-6320T (-Z) | BP654 (7 Series Wrist) | 1 × 100 | 0x0370 | — | 0x0F74 | 0x0F9A | Layout C |

Record size is 14 bytes. Read block size: 0x38 (56) bytes for HEM-7600T and HEM-6232T, 0x2C (44) bytes for HEM-6320T.

HEM-6320T values come from [hass-omron](https://github.com/eigger/hass-omron) (MIT), `device_catalog.py` and `model_aliases.py` (BP654 → HEM-6320T-Z). **Unverified** on our device.

## Model detection

The advertised name is `BLEsmart_0000` + a 4-digit model code + a device ID. Known codes (from [captures](captures/README.md)): `0119` = HEM-6320T, `011F` = HEM-7600T. For an unknown code, ask the user for the model.

## GATT

| UUID | Role |
|---|---|
| `ecbe3980-c9a2-11e1-b1bd-0002a5d5c51b` | Omron service. Use it to detect an Omron device. |
| `b305b680-aee7-11e1-a730-0002a5d5c51b` | Unlock / pairing key characteristic (write with response, notify) |
| `db5b55e0-aee7-11e1-965e-0002a5d5c51b` | TX channel 0 (phone → device) |
| `e0b8a060-aee7-11e1-92f4-0002a5d5c51b` | TX channel 1 |
| `0ae12b00-aee8-11e1-a192-0002a5d5c51b` | TX channel 2 |
| `10e1ba60-aee8-11e1-89e5-0002a5d5c51b` | TX channel 3 |
| `49123040-aee8-11e1-a74d-0002a5d5c51b` | RX channel 0 (device → phone, notify) |
| `4d0bf320-aee8-11e1-a0d9-0002a5d5c51b` | RX channel 1 |
| `5128ce60-aee8-11e1-b84b-0002a5d5c51b` | RX channel 2 |
| `560f1420-aee8-11e1-8184-0002a5d5c51b` | RX channel 3 |

## Framing

A frame can be longer than one BLE write. Split it into 16-byte chunks. Send chunk *n* on channel *n* (TX), or receive it on channel *n* (RX). Number of chunks = ceil(frame length / 16). The maximum is 4 chunks (64 bytes).

Frame layout:

| Offset | Size | Field |
|---|---|---|
| 0 | 1 | Frame length L, all bytes included |
| 1 | 2 | Type |
| 3 | 2 | Memory address (big-endian) |
| 5 | 1 | Data length N |
| 6 | N | Data |
| 6+N | 1 | 0x00 |
| 7+N | 1 | Checksum: XOR of bytes 0 … 6+N |

So L = N + 8, and the XOR of all L bytes is 0. Reject an RX frame if the XOR is not 0.

To join RX chunks: keep the last chunk from each channel. When chunk 0 is present, read L from byte 0. When chunks 0 … ceil(L/16)−1 are all present, join them, cut to L bytes, and clear the buffers.

### Commands

| Command | Type | Address | N | Data | Expected reply type |
|---|---|---|---|---|---|
| Start session | `00 00` | `00 00` | 0x10 | — (see note) | `80 00` |
| Read memory | `01 00` | addr | size (≤ 0x38) | — | `81 00` |
| Write memory | `01 C0` | addr | size | bytes | `81 C0` |
| End session | `0F 00` | `00 00` | 0x00 | — | `8F 00` |

Note: start and read requests have no data bytes. The N field holds the number of bytes requested, and L is 8. Fixed frames:

- Start session: `08 00 00 00 00 10 00 18`
- End session: `08 0F 00 00 00 00 00 07`
- Read 0x38 bytes from 0x02AC: `08 01 00 02 AC 38 00 9F`

Reply checks:

- The reply type must match the table.
- For read and write, the reply address must equal the request address.
- End session: the byte at offset 6 is a status code. 0 = OK. Any other value is an error.
- Read reply: if N is larger than the received data, treat the block as empty (all 0xFF).

Timeout: 1 s for each request. Send again up to 5 times, then stop with an error.

## Pairing key

The device stores a 16-byte key. The phone must send the same key at each connection. The key is not secret from the device. It only binds the device to an app. Make a random key for each app install and store it in the Keychain (iOS) or Keystore (Android).

### First pairing (device shows a blinking `-P-`)

The user holds the Bluetooth button until `-P-` blinks.

1. Connect. Discover the Omron service.
2. Enable notify on RX channel 0. This makes the device ask for OS-level bonding (BLE SMP). The OS shows a pairing dialog. The user must accept it quickly.
3. Enable notify on the unlock characteristic.
4. Write `02` + 16 × `00` to the unlock characteristic. Wait for a notify. If it starts with `82 00`, the device is in key programming mode. If not, wait 1 s and try again (up to 10 times). Bonding can complete during these attempts.
5. Write `00` + key (17 bytes). The notify must start with `80 00`.
6. Enable notify on all 4 RX channels. Do Start session, then End session. Disconnect.

   The Start session reply can be longer than 16 bytes, so it can come on more than one RX channel.

The `-P-` on the display changes to a small square when the pairing is successful.

### Each later connection (normal mode)

1. Connect. Enable notify on the unlock characteristic.
2. Write `01` + key. The notify must start with `81 00`. Any other reply means a wrong key: tell the user to pair again.
3. Enable notify on all 4 RX channels. Start session. Do the reads and writes. End session.

### Apple platform risk (**unverified**)

omblepy issue #66 reports that key programming failed on macOS (CoreBluetooth) for HEM-7600T. A user captured the key that the vendor app wrote and used it. Then the connection worked on macOS. iOS also uses CoreBluetooth. Test pairing on a real iPhone first, before other app work.

## Settings area

Read from `settings read` address. Write to `settings write` address. The offsets below are the same for read and write.

### Record counters: offset 0x00, 8 bytes

All values are u16 big-endian. Only the low byte is used.

| Offset | Field |
|---|---|
| 0 + 2u | Next write slot, user u (0-based). The newest record is in slot `next − 1` (slot 99 if `next` is 0). |
| 4 + 2u | Number of unread records, user u |

To mark all records as read: write `0x8000` to both unread counters. Keep bytes 0–3.

### Time: offset 0x14, 10 bytes (HEM-7600T only; HEM-6232T **unverified**)

| Byte | Field |
|---|---|
| 0–1 | Keep the value that you read |
| 2 | Month |
| 3 | Year − 2000 |
| 4 | Hour |
| 5 | Day |
| 6 | Second |
| 7 | Minute |
| 8 | 0x00 |
| 9 | Sum of bytes 0–7, low 8 bits |

Write it in one write frame (N = 10).

## Records

Each user has a ring buffer of 100 slots × 14 bytes. An empty slot is 14 × `FF`.

To read all records: read the full buffer (1400 bytes) in blocks of 0x38. Skip empty slots. Sort by timestamp. Do not use the slot order as time order.

To read only new records: use the counters. Let `next` = next write slot, `n` = unread count. The new records are the `n` slots before `next`, with wrap-around.
- If `next ≥ n`: read `n` records from slot `next − n`.
- If `next < n`: read `next` records from slot 0, and `n − next` records from slot `100 + next − n`.

Example: `next` = 10, `n` = 3. Read slots 7, 8 and 9.

### Bit numbering

Read the 14 bytes as one big-endian number. Bit 0 is the most significant bit of byte 0. Bit 111 is the least significant bit of byte 13. A field "bits a–b" is the unsigned integer made from bits a to b (a is the most significant bit).

### Layout A (HEM-7600T)

| Bits | Field |
|---|---|
| 0–7 | Diastolic (mmHg) |
| 8–15 | Systolic − 25 (mmHg) |
| 16–23 | Year − 2000 |
| 24–31 | Pulse (beats/min) |
| 32 | Body movement |
| 33 | Irregular heartbeat |
| 34–37 | Month |
| 38–42 | Day |
| 43–47 | Hour |
| 48–51 | Unknown. Bit 51 = 0 can mean wrong cuff position (**unverified**, issue #21) |
| 52–57 | Minute |
| 58–63 | Second. Values 60–63 occur: use 59. |
| 64–71 | Irregular heartbeat counter (**unverified**, issue #21) |
| 72–111 | Unknown |

Issue #21 also reports bit 62 = cuff or movement problem and bit 63 = low battery. These bits are in the seconds field, so we do not use them.

### Layout B (HEM-6232T)

Same as layout A, with these differences:

| Bits | Field |
|---|---|
| 16–17 | Unknown |
| 18–23 | Year − 2000 |
| 32 | Irregular heartbeat (swapped with A) |
| 33 | Body movement (swapped with A) |

### Layout C (HEM-6320T)

Same as layout A, with this difference:

| Bits | Field |
|---|---|
| 16–17 | Unknown (not part of the year) |
| 18–23 | Year − 2000 |

hass-omron calls this layout "classic vital 14 bitpacked" and also uses it for HEM-7322T. It also reads bits 48–49 as measurement position and bit 51 as cuff fit (**unverified**).

### Validation

Reject a record (log it and skip it) if the date is not valid (month 1–12, day 1–31 for that month, hour 0–23, minute 0–59).

## Duplicate detection

Key for one reading: device identifier + user slot + timestamp. The device clock has no time zone. Use the phone time zone at sync time, and store it with the record.

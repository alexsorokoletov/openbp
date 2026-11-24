# Standard Blood Pressure Service (BLS)

Bluetooth SIG service **0x1810**. A monitor that uses it works with the `StandardBLSDriver`. No vendor code is necessary.

## Characteristics

| UUID | Name | Properties | Use |
|---|---|---|---|
| 0x2A35 | Blood Pressure Measurement | Indicate | One stored or new measurement per indication |
| 0x2A36 | Intermediate Cuff Pressure | Notify | Live cuff pressure during a measurement (optional) |
| 0x2A49 | Blood Pressure Feature | Read | Feature bits (body movement, cuff fit, irregular pulse, multiple bond, ...) |
| 0x2A52 | Record Access Control Point (RACP) | Write, Indicate | Optional. Request stored records ("all", "greater than or equal to sequence number"). |

Most monitors send all stored records that the phone did not receive yet, when you enable indications on 0x2A35. The monitor usually requires an encrypted (bonded) link for this.

Also read Device Information (0x180A: manufacturer 0x2A29, model 0x2A24, serial 0x2A25, firmware 0x2A26) and Current Time (0x1805 / 0x2A2B) if they are available.

## 0x2A35 format

All multi-byte fields are little-endian.

| Offset | Size | Field | Present if |
|---|---|---|---|
| 0 | 1 | Flags | always |
| 1 | 2 | Systolic (SFLOAT) | always |
| 3 | 2 | Diastolic (SFLOAT) | always |
| 5 | 2 | Mean arterial pressure (SFLOAT) | always |
| next | 7 | Timestamp: year u16, month, day, hours, minutes, seconds | flags bit 1 |
| next | 2 | Pulse rate (SFLOAT, beats/min) | flags bit 2 |
| next | 1 | User ID (0xFF = unknown user) | flags bit 3 |
| next | 2 | Measurement status (u16) | flags bit 4 |

Flags:

| Bit | Meaning |
|---|---|
| 0 | Unit: 0 = mmHg, 1 = kPa |
| 1 | Timestamp present |
| 2 | Pulse rate present |
| 3 | User ID present |
| 4 | Measurement status present |
| 5–7 | Reserved |

Measurement status bits:

| Bit(s) | Meaning |
|---|---|
| 0 | Body movement detected |
| 1 | Cuff too loose |
| 2 | Irregular pulse detected |
| 3–4 | Pulse rate range: 0 = in range, 1 = above upper limit, 2 = below lower limit |
| 5 | Improper measurement position |

A timestamp field of 0 (year, month or day) means "not known".

## SFLOAT (IEEE 11073 16-bit)

- Bits 15–12: exponent, 4-bit signed (two's complement).
- Bits 11–0: mantissa, 12-bit signed (two's complement).
- Value = mantissa × 10^exponent.

Special values (raw u16):

| Raw | Meaning |
|---|---|
| 0x07FF | NaN |
| 0x0800 | NRes (not at this resolution) |
| 0x07FE | +INFINITY |
| 0x0802 | −INFINITY |
| 0x0801 | Reserved |

The decoder must return "no value" for these. It must not return a number.

kPa to mmHg: multiply by 7.50062. Store mmHg, rounded to the nearest integer.

## Device support (from captures)

| Model | 0x1810 | 0x1805 Current Time |
|---|---|---|
| HEM-7600T (BP7000) | yes | yes (write) |
| HEM-6320T (BP654) | no | no |

See [captures/README.md](captures/README.md).

## Current Time (0x1805 / 0x2A2B)

Write 10 bytes to set the device clock: year (u16 LE), month, day, hours, minutes, seconds, day of week (1 = Monday … 7 = Sunday), fractions256 (0), adjust reason (0x01 = manual update). Set it before you read, so that new measurements get a valid timestamp.

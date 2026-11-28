#!/usr/bin/env python3
# Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
"""Redact BP Probe captures before they go into the public repo.

Usage: python3 protocol/tools/redact_captures.py <file>...   (rewrites the files in place)

What changes (everything else, including byte layout and frame checksums, stays valid):
- Device IDs: `BLEsmart_0000<model code><12 hex>` keeps the model code; the 12 hex digits become a fake ID,
  in the names and inside start-session reply frames.
- Phone-side peripheral ID (8 hex digits after the name): fake.
- Pairing key in unlock frames (`> unlock 00…` / `01…`): a fake key.
- Readings: systolic, diastolic and pulse in Omron records (14-byte records in read-memory replies) and in
  standard BLS 0x2A35 indications become synthetic values; bytes 12–13 of each Omron record (unknown, may
  depend on the values) are scrambled. Times, flags and all other bytes are kept.

Fails closed: a line in an unknown format, or a read-memory reply from a device whose ring buffer is not in
RING, stops the tool with an error and writes nothing. Add the format or the model before you redact.
"""
import re
import sys

FAKE_KEY = "00112233445566778899aabbccddeeff"
OMRON_RECORD = 14
# User 1 ring buffers per model code (protocol/omron.md, model table).
RING = {"0119": (0x0370, 100), "011F": (0x02AC, 100)}

NAME = re.compile(r"BLEsmart_0000([0-9A-Fa-f]{4})([0-9A-Fa-f]{12})")
HEADER = re.compile(r"^(\S+ == .*? on BLEsmart_0000([0-9A-Fa-f]{4})[0-9A-Fa-f]{12}) ([0-9A-F]{8}) ")
UNLOCK = re.compile(r"^(\S+ > unlock 0[01])([0-9a-f]{32})$")
CHUNK = re.compile(r"^(\S+ ([<>]) (tx|rx)(\d)) ([0-9a-f]+)$")
BLS = re.compile(r"^(\S+ 2A35 )([0-9a-f]+)( → .*)$")
# Lines with no readings and no keys. Everything else must match a pattern above, or the tool stops.
SAFE = re.compile(
    r"^\S+ (connected|disconnected|unlocked|indications on; .*|waiting up to \d+ s for the device.*"
    r"|enable RX notify.*|PAIRED\..*|GATT dump done: .*|service [0-9A-F-]+|  char [0-9A-F-]+ \[[a-zA-Z,]*\]"
    r"|(MANUFACTURER|MODEL|HARDWARE|FIRMWARE|SOFTWARE): .*|SERIAL: ?|user \d+: \d+ records, \d+ rejected"
    r"|device clock: \S+, phone: \S+|[<>] unlock [0-9a-f]+)$")


class UnknownLine(Exception):
    pass


def fake_id(code: str) -> str:
    """12 hex digits, clearly fake: AA + model code + 000001."""
    return "AA" + code.upper() + "000001"


def synthetic(i: int):
    """Plausible, clearly made-up values: systolic 110–154, diastolic 70–84, pulse 60–84."""
    dia = 70 + (i * 3) % 15
    sys_ = dia + 40 + (i * 7) % 15
    pulse = 60 + (i * 5) % 25
    return sys_, dia, pulse


def xor(bs) -> int:
    x = 0
    for b in bs:
        x ^= b
    return x


def redact_record(rec: bytearray, i: int) -> None:
    if all(b == 0xFF for b in rec):
        return  # empty slot
    s, d, p = synthetic(i)
    rec[0], rec[1], rec[3] = d, s - 25, p
    rec[12], rec[13] = (0x5A + 17 * i) & 0xFF, (0xA5 + 29 * i) & 0xFF


def redact_ring_hex(text: str, code: str) -> str:
    raw = bytearray.fromhex(text.strip())
    for i in range(len(raw) // OMRON_RECORD):
        rec = raw[i * OMRON_RECORD:(i + 1) * OMRON_RECORD]
        redact_record(rec, i)
        raw[i * OMRON_RECORD:(i + 1) * OMRON_RECORD] = rec
    return raw.hex() + "\n"


def sfloat(v: int) -> bytes:
    return bytes([v & 0xFF, (v >> 8) & 0x0F])


def check_formats(lines):
    """Every line must be in a known format, before anything is redacted (frame assembly skips lines)."""
    for n, raw in enumerate(lines, 1):
        line = raw.rstrip("\n")
        if line.strip() and not any(p.match(line) for p in (HEADER, UNLOCK, BLS, CHUNK, SAFE)):
            raise UnknownLine(f"line {n}: unknown format, not redacted: {line[:60]}")


def redact_lines(lines):
    check_formats(lines)
    out = list(lines)
    code = None
    serials = {}  # real 12-hex ID (lower) → fake (lower)
    for m in NAME.finditer("".join(lines)):
        serials[m.group(2).lower()] = fake_id(m.group(1)).lower()
    bls_index = 0
    i = 0
    while i < len(out):
        line = out[i].rstrip("\n")
        h = HEADER.match(line)
        if h:
            code = h.group(2).upper()
            line = line.replace(h.group(3), "0000" + code)
        u = UNLOCK.match(line)
        if u:
            line = u.group(1) + FAKE_KEY
        b = BLS.match(line)
        if b:
            data = bytearray.fromhex(b.group(2))
            s, d, p = synthetic(bls_index)
            bls_index += 1
            data[1:3], data[3:5], data[5:7] = sfloat(s), sfloat(d), sfloat((s + 2 * d) // 3)
            data[14:16] = sfloat(p)
            rest = re.sub(r"\d+/\d+ pulse \d+", f"{s}/{d} pulse {p}", b.group(3))
            line = b.group(1) + data.hex() + rest
        c = CHUNK.match(line)
        if c and c.group(4) == "0":
            # Join the chunks of one frame (chunk 0 starts it; L = byte 0).
            idx = [i]
            frame = bytearray.fromhex(c.group(5))
            length = frame[0]
            j = i + 1
            while len(frame) < length and j < len(out):
                cj = CHUNK.match(out[j].rstrip("\n"))
                if cj and cj.group(3) == c.group(3):
                    frame += bytearray.fromhex(cj.group(5))
                    idx.append(j)
                j += 1
            padded = len(frame)
            body = frame[:length]
            changed = False
            hexbody = body.hex()
            for real, fake in serials.items():
                if real in hexbody:
                    hexbody = hexbody.replace(real, fake)
                    changed = True
            body = bytearray.fromhex(hexbody)
            # Read-memory reply inside a user ring buffer: collect whole records first (they span frames),
            # rewrite in the second pass.
            if c.group(3) == "rx" and length > 8 and body[1:3] == b"\x81\x00" and code not in RING:
                raise UnknownLine(f"line {i + 1}: read-memory reply from model code {code!r}, not in RING")
            if c.group(3) == "rx" and length > 8 and body[1:3] == b"\x81\x00" and code in RING:
                for slot, off, k in ring_bytes(code, body):
                    RECORDS.setdefault((code, slot), bytearray(b"\xff" * OMRON_RECORD))[off] = body[6 + k]
                PENDING.append((code, idx, body, padded))
                i = idx[-1] + 1
                continue
            if changed:
                body[length - 1] = 0
                body[length - 1] = xor(body)
                write_frame(out, idx, body, padded)
                line = out[i].rstrip("\n")
        out[i] = line + "\n"
        i += 1
    # Second pass: readings in read-memory replies, now that whole records are known.
    for (code, slot), rec in RECORDS.items():
        redact_record(rec, slot)
    for code, idx, body, padded in PENDING:
        for slot, off, k in ring_bytes(code, body):
            body[6 + k] = RECORDS[(code, slot)][off]
        hexbody = body.hex()
        for real, fake in serials.items():
            hexbody = hexbody.replace(real, fake)
        body = bytearray.fromhex(hexbody)
        body[len(body) - 1] = 0
        body[len(body) - 1] = xor(body)
        write_frame(out, idx, body, padded)
    text = "".join(out)
    for real, fake in serials.items():
        text = re.sub(real, fake.upper(), text, flags=re.IGNORECASE)
    return text


def ring_bytes(code, body):
    """(slot, offset in record, offset in data) for each data byte of a read reply inside the ring buffer."""
    base, count = RING[code]
    addr, n = int.from_bytes(body[3:5], "big"), body[5]
    for k in range(n):
        a = addr + k
        if base <= a < base + count * OMRON_RECORD:
            slot, off = divmod(a - base, OMRON_RECORD)
            yield slot, off, k


def write_frame(out, idx, body, padded):
    full = body + bytearray(padded - len(body))
    for n, li in enumerate(idx):
        m = CHUNK.match(out[li].rstrip("\n"))
        out[li] = m.group(1) + " " + full[n * 16:(n + 1) * 16].hex() + "\n"


RECORDS = {}
PENDING = []


def redact_text(path: str, text: str) -> str:
    """Redacted contents of one capture file (`.hex` ring buffer, or a probe/app log excerpt)."""
    RECORDS.clear()
    PENDING.clear()
    if path.endswith(".hex"):
        return redact_ring_hex(text, "0119" if "6320" in path else "011F")
    return redact_lines(text.splitlines(keepends=True))


if __name__ == "__main__":
    for path in sys.argv[1:]:
        with open(path) as f:
            try:
                new = redact_text(path, f.read())
            except UnknownLine as e:
                sys.exit(f"{path}: {e}")
        with open(path, "w") as f:
            f.write(new)
        print("redacted", path)

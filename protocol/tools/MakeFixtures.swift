// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
//
// Makes synthetic test fixtures from protocol/omron.md and protocol/standard-bls.md.
// Usage (from the repo root): swift protocol/tools/MakeFixtures.swift
// Writes JSON files to protocol/fixtures/. Output is deterministic.

import Foundation

// MARK: - Minimal ordered JSON

indirect enum JSON {
    case null
    case bool(Bool)
    case int(Int)
    case string(String)
    case array([JSON])
    case object([(String, JSON)])

    func render(_ indent: Int = 0) -> String {
        let pad = String(repeating: "  ", count: indent)
        let inner = String(repeating: "  ", count: indent + 1)
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .int(let i): return String(i)
        case .string(let s): return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        case .array(let a):
            if a.isEmpty { return "[]" }
            return "[\n" + a.map { inner + $0.render(indent + 1) }.joined(separator: ",\n") + "\n" + pad + "]"
        case .object(let o):
            if o.isEmpty { return "{}" }
            return "{\n" + o.map { inner + JSON.string($0.0).render() + ": " + $0.1.render(indent + 1) }
                .joined(separator: ",\n") + "\n" + pad + "}"
        }
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByArrayLiteral, ExpressibleByNilLiteral
{
    init(stringLiteral v: String) { self = .string(v) }
    init(integerLiteral v: Int) { self = .int(v) }
    init(booleanLiteral v: Bool) { self = .bool(v) }
    init(arrayLiteral v: JSON...) { self = .array(v) }
    init(nilLiteral: ()) { self = .null }
}

func obj(_ pairs: (String, JSON)...) -> JSON { .object(pairs) }

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

// MARK: - Omron records

/// Bit 0 is the most significant bit of byte 0 (see omron.md "Bit numbering").
func putBits(_ bytes: inout [UInt8], _ first: Int, _ last: Int, _ value: UInt64) {
    let width = last - first + 1
    precondition(width == 64 || value < (UInt64(1) << UInt64(width)), "value \(value) does not fit bits \(first)-\(last)")
    for i in 0..<width {
        let bit = (value >> UInt64(width - 1 - i)) & 1
        let pos = first + i
        let mask = UInt8(0x80) >> UInt8(pos % 8)
        if bit == 1 { bytes[pos / 8] |= mask } else { bytes[pos / 8] &= ~mask }
    }
}

enum Layout { case a, b, c }

struct Reading {
    var systolic, diastolic, pulse, year, month, day, hour, minute, second: Int
    var bodyMovement = 0
    var irregularHeartbeat = 0

    var json: JSON {
        obj(("systolic", .int(systolic)), ("diastolic", .int(diastolic)), ("pulse", .int(pulse)),
            ("year", .int(year)), ("month", .int(month)), ("day", .int(day)), ("hour", .int(hour)),
            ("minute", .int(minute)), ("second", .int(second)),
            ("bodyMovement", .int(bodyMovement)), ("irregularHeartbeat", .int(irregularHeartbeat)))
    }
}

func omronRecord(_ layout: Layout, _ r: Reading, rawSecond: Int? = nil,
                 extraBits: [(Int, Int, UInt64)] = []) -> [UInt8] {
    var b = [UInt8](repeating: 0, count: 14)
    putBits(&b, 0, 7, UInt64(r.diastolic))
    putBits(&b, 8, 15, UInt64(r.systolic - 25))
    switch layout {
    case .a:
        putBits(&b, 16, 23, UInt64(r.year - 2000))
        putBits(&b, 32, 32, UInt64(r.bodyMovement))
        putBits(&b, 33, 33, UInt64(r.irregularHeartbeat))
    case .c:
        putBits(&b, 18, 23, UInt64(r.year - 2000))
        putBits(&b, 32, 32, UInt64(r.bodyMovement))
        putBits(&b, 33, 33, UInt64(r.irregularHeartbeat))
    case .b:
        putBits(&b, 18, 23, UInt64(r.year - 2000))
        putBits(&b, 32, 32, UInt64(r.irregularHeartbeat))
        putBits(&b, 33, 33, UInt64(r.bodyMovement))
    }
    putBits(&b, 24, 31, UInt64(r.pulse))
    putBits(&b, 34, 37, UInt64(r.month))
    putBits(&b, 38, 42, UInt64(r.day))
    putBits(&b, 43, 47, UInt64(r.hour))
    putBits(&b, 52, 57, UInt64(r.minute))
    putBits(&b, 58, 63, UInt64(rawSecond ?? r.second))
    for (first, last, value) in extraBits { putBits(&b, first, last, value) }
    return b
}

func rec(_ s: Int, _ d: Int, _ p: Int, _ y: Int, _ mo: Int, _ day: Int, _ h: Int, _ mi: Int, _ sec: Int,
         mov: Int = 0, ihb: Int = 0) -> Reading {
    Reading(systolic: s, diastolic: d, pulse: p, year: y, month: mo, day: day, hour: h, minute: mi,
            second: sec, bodyMovement: mov, irregularHeartbeat: ihb)
}

func recordCases(_ layout: Layout) -> JSON {
    var cases: [JSON] = []
    func ok(_ name: String, _ r: Reading, rawSecond: Int? = nil, extraBits: [(Int, Int, UInt64)] = []) {
        cases.append(obj(("name", .string(name)),
                         ("hex", .string(omronRecord(layout, r, rawSecond: rawSecond, extraBits: extraBits).hex)),
                         ("expected", r.json)))
    }
    func invalid(_ name: String, _ r: Reading) {
        cases.append(obj(("name", .string(name)), ("hex", .string(omronRecord(layout, r).hex)),
                         ("expected", nil), ("invalid", true)))
    }
    ok("typical", rec(128, 82, 67, 2026, 11, 23, 8, 15, 42))
    ok("min systolic offset", rec(25, 40, 40, 2026, 1, 1, 0, 0, 0))
    ok("max systolic", rec(280, 200, 200, 2026, 12, 31, 23, 59, 59))
    ok("movement flag", rec(135, 88, 72, 2025, 6, 15, 12, 30, 5, mov: 1))
    ok("irregular heartbeat flag", rec(141, 90, 95, 2025, 6, 15, 12, 31, 5, ihb: 1))
    ok("both flags", rec(150, 95, 101, 2024, 2, 29, 21, 5, 0, mov: 1, ihb: 1))
    ok("unknown bits set are ignored", rec(120, 80, 60, 2026, 3, 4, 5, 6, 7),
       extraBits: [(48, 51, 0xF), (64, 71, 0x03), (72, 111, (UInt64(1) << 40) - 1)])
    if layout != .a {
        ok("bits 16-17 are not part of the year", rec(118, 77, 70, 2026, 7, 8, 9, 10, 11), extraBits: [(16, 17, 0x3)])
    }
    ok("second 63 clamps to 59", rec(122, 79, 64, 2026, 5, 6, 7, 8, 59), rawSecond: 63)
    cases.append(obj(("name", "empty slot"), ("hex", .string([UInt8](repeating: 0xFF, count: 14).hex)),
                     ("expected", nil), ("empty", true)))
    invalid("invalid month is rejected", rec(120, 80, 60, 2026, 13, 1, 0, 0, 0))
    invalid("invalid day is rejected", rec(120, 80, 60, 2026, 2, 30, 0, 0, 0))
    invalid("invalid hour is rejected", rec(120, 80, 60, 2026, 2, 3, 24, 0, 0))
    return .array(cases)
}

// MARK: - Omron frames

func xor(_ bytes: [UInt8]) -> UInt8 { bytes.reduce(0, ^) }

/// Frame layout from omron.md "Framing". `n` is the N field; for reads it is the requested size.
func frame(_ type: [UInt8], _ address: Int, _ n: Int, _ data: [UInt8] = []) -> [UInt8] {
    let body = [UInt8(data.count + 8)] + type + [UInt8(address >> 8), UInt8(address & 0xFF), UInt8(n)] + data + [0]
    return body + [xor(body)]
}

func chunks(_ f: [UInt8]) -> JSON {
    .array(stride(from: 0, to: f.count, by: 16).map { .string(Array(f[$0..<min($0 + 16, f.count)]).hex) })
}

func frameCases() -> [(String, JSON)] {
    let data56 = omronRecord(.a, rec(128, 82, 67, 2026, 11, 23, 8, 15, 42)) + [UInt8](repeating: 0xFF, count: 42)
    let readReply = frame([0x81, 0x00], 0x02AC, 0x38, data56)
    let writeData: [UInt8] = Array(0..<10)
    let writeFrame = frame([0x01, 0xC0], 0x029A, 10, writeData)
    var bad = frame([0x81, 0x00], 0x02AC, 4, [1, 2, 3, 4])
    bad[bad.count - 1] ^= 0x01
    let tx: JSON = [
        obj(("name", "start session"), ("hex", "0800000000100018")),
        obj(("name", "end session"), ("hex", "080f000000000007")),
        obj(("name", "read 0x38 at 0x02ac"),
            ("command", obj(("op", "read"), ("address", .int(0x02AC)), ("size", .int(0x38)))),
            ("hex", .string(frame([0x01, 0x00], 0x02AC, 0x38).hex))),
        obj(("name", "write 10 bytes at 0x029a"),
            ("command", obj(("op", "write"), ("address", .int(0x029A)), ("data", .string(writeData.hex)))),
            ("hex", .string(writeFrame.hex)), ("chunks", chunks(writeFrame))),
    ]
    let rx: JSON = [
        obj(("name", "read reply, 64 bytes over 4 channels"), ("chunks", chunks(readReply)),
            ("expected", obj(("type", "8100"), ("address", .int(0x02AC)), ("data", .string(data56.hex))))),
        obj(("name", "end session reply OK"), ("chunks", chunks(frame([0x8F, 0x00], 0, 0))),
            ("expected", obj(("type", "8f00"), ("address", 0), ("status", 0)))),
        obj(("name", "bad checksum is rejected"), ("chunks", chunks(bad)), ("error", "checksum")),
    ]
    return [("tx", tx), ("rx", rx)]
}

// MARK: - Ring buffer read plan

func ringPlan(start: Int, count: Int, next: Int, unread: Int, size: Int = 14) -> [(address: Int, size: Int)] {
    if unread == 0 { return [] }
    if next >= unread { return [(start + size * (next - unread), size * unread)] }
    return [(start, size * next), (start + size * (count + next - unread), size * (unread - next))]
        .filter { $0.size > 0 }
}

func ringCases() -> JSON {
    .array([(10, 3), (10, 10), (2, 5), (0, 4), (0, 100), (50, 0)].map { next, unread in
        obj(("userStart", .int(0x02AC)), ("recordsPerUser", 100), ("nextWriteSlot", .int(next)),
            ("unread", .int(unread)),
            ("expected", .array(ringPlan(start: 0x02AC, count: 100, next: next, unread: unread).map {
                obj(("address", .int($0.address)), ("size", .int($0.size)))
            })))
    })
}

// MARK: - Standard BLS

func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }

func sfloat(_ mantissa: Int, _ exponent: Int = 0) -> [UInt8] {
    le16(((exponent & 0xF) << 12) | (mantissa & 0xFFF))
}

func status(movement: Bool = false, loose: Bool = false, irregular: Bool = false,
            range: String = "inRange", position: Bool = false) -> JSON {
    obj(("bodyMovement", .bool(movement)), ("cuffTooLoose", .bool(loose)), ("irregularPulse", .bool(irregular)),
        ("pulseRange", .string(range)), ("improperPosition", .bool(position)))
}

func blsExpected(unit: String = "mmHg", _ sys: Int, _ dia: Int, map: JSON, ts: JSON = nil,
                 pulse: JSON = nil, user: JSON = nil, status: JSON = nil) -> JSON {
    obj(("unit", .string(unit)), ("systolic", .int(sys)), ("diastolic", .int(dia)), ("map", map),
        ("timestamp", ts), ("pulse", pulse), ("userId", user), ("status", status))
}

func blsCases() -> JSON {
    let ts = le16(2026) + [11, 23, 8, 15, 42]
    let tsText: JSON = "2026-11-23T08:15:42"
    func add(_ name: String, _ data: [UInt8], _ expected: JSON) -> JSON {
        obj(("name", .string(name)), ("hex", .string(data.hex)), ("expected", expected))
    }
    return [
        add("mmHg, all fields",
            [0x1E] + sfloat(128) + sfloat(82) + sfloat(97) + ts + sfloat(67) + [1] + le16(0x0005),
            blsExpected(128, 82, map: 97, ts: tsText, pulse: 67, user: 1,
                        status: status(movement: true, irregular: true))),
        add("mmHg, no optional fields", [0x00] + sfloat(120) + sfloat(80) + sfloat(93),
            blsExpected(120, 80, map: 93)),
        add("kPa with exponent -1 converts to mmHg",
            [0x07] + sfloat(171, -1) + sfloat(109, -1) + sfloat(130, -1) + ts + sfloat(70),
            blsExpected(unit: "kPa", 128, 82, map: 98, ts: tsText, pulse: 70)),
        add("pulse NaN is no value", [0x04] + sfloat(118) + sfloat(76) + sfloat(90) + le16(0x07FF),
            blsExpected(118, 76, map: 90)),
        add("MAP NRes is no value; unknown user 0xFF",
            [0x08] + sfloat(118) + sfloat(76) + le16(0x0800) + [0xFF], blsExpected(118, 76, map: nil)),
        add("pulse above range", [0x10] + sfloat(118) + sfloat(76) + sfloat(90) + le16(0x0008),
            blsExpected(118, 76, map: 90, status: status(range: "aboveUpper"))),
        add("zero year means unknown timestamp",
            [0x02] + sfloat(118) + sfloat(76) + sfloat(90) + [UInt8](repeating: 0, count: 7),
            blsExpected(118, 76, map: 90)),
        obj(("name", "truncated packet is rejected"), ("hex", .string(([0x06] + sfloat(118) + sfloat(76)).hex)),
            ("expected", nil), ("error", "truncated")),
    ]
}

// MARK: - Main

let out = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("fixtures")
let note: JSON = "Made by protocol/tools/MakeFixtures.swift from the spec. Not a device capture."

func write(_ path: String, _ pairs: [(String, JSON)]) throws {
    let url = out.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (JSON.object([("source", "synthetic"), ("note", note)] + pairs).render() + "\n")
        .write(to: url, atomically: true, encoding: .utf8)
}

try write("omron/records-layout-a.json", [("models", ["HEM-7600T"]), ("cases", recordCases(.a))])
try write("omron/records-layout-b.json", [("models", ["HEM-6232T"]), ("cases", recordCases(.b))])
try write("omron/records-layout-c.json", [("models", ["HEM-6320T"]), ("cases", recordCases(.c))])
try write("omron/frames.json", frameCases())
try write("omron/ring-buffer.json", [("cases", ringCases())])
try write("bls/measurements.json", [("cases", blsCases())])

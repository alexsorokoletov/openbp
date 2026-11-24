// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Testing
@testable import BPKit

@Suite struct OmronRecordTests {
    static let layouts: [(String, OmronRecordLayout)] = [
        ("omron/records-layout-a.json", .a),
        ("omron/records-layout-b.json", .b),
        ("omron/records-layout-c.json", .c),
    ]

    @Test(arguments: layouts.map(\.0))
    func decodesFixtures(path: String) throws {
        let layout = Self.layouts.first { $0.0 == path }!.1
        let fx = try Fixtures.load(path, as: OmronRecordFixtures.self)
        #expect(!fx.cases.isEmpty)
        for c in fx.cases {
            let raw = bytes(hex: c.hex)
            if c.empty == true {
                #expect(try OmronRecordDecoder.decode(raw, layout: layout) == nil, "\(c.name)")
            } else if c.invalid == true {
                #expect(throws: OmronRecordError.self, "\(c.name)") {
                    try OmronRecordDecoder.decode(raw, layout: layout)
                }
            } else {
                let e = try #require(c.expected)
                let want = OmronRecord(
                    systolic: e.systolic, diastolic: e.diastolic, pulse: e.pulse,
                    timestamp: LocalDateTime(year: e.year, month: e.month, day: e.day, hour: e.hour,
                                             minute: e.minute, second: e.second),
                    bodyMovement: e.bodyMovement == 1, irregularHeartbeat: e.irregularHeartbeat == 1)
                #expect(try OmronRecordDecoder.decode(raw, layout: layout) == want, "\(c.name)")
            }
        }
    }

    @Test func wrongSizeThrows() {
        #expect(throws: OmronRecordError.wrongSize(13)) {
            try OmronRecordDecoder.decode([UInt8](repeating: 0, count: 13), layout: .a)
        }
    }

    @Test func layoutsDifferForSameBytes() throws {
        // Year bits 16-17 and the flag order differ between layouts.
        let fx = try Fixtures.load("omron/records-layout-a.json", as: OmronRecordFixtures.self)
        let raw = bytes(hex: fx.cases.first { $0.name == "movement flag" }!.hex)
        let a = try #require(try OmronRecordDecoder.decode(raw, layout: .a))
        let b = try #require(try OmronRecordDecoder.decode(raw, layout: .b))
        #expect(a.bodyMovement && !a.irregularHeartbeat)
        #expect(!b.bodyMovement && b.irregularHeartbeat)
    }
}

@Suite struct OmronFrameTests {
    let fx: OmronFrameFixtures

    init() throws { fx = try Fixtures.load("omron/frames.json") }

    @Test func encodesTXFrames() throws {
        for t in fx.tx {
            let got: [UInt8]
            switch (t.name, t.command?.op) {
            case ("start session", _): got = OmronCommand.startSession()
            case ("end session", _): got = OmronCommand.endSession()
            case (_, "read"): got = OmronCommand.read(address: t.command!.address, size: t.command!.size!)
            case (_, "write"): got = OmronCommand.write(address: t.command!.address, data: bytes(hex: t.command!.data!))
            default: Issue.record("unknown tx fixture \(t.name)"); continue
            }
            #expect(got == bytes(hex: t.hex), "\(t.name)")
            if let chunks = t.chunks {
                #expect(OmronCommand.chunks(got) == chunks.map { bytes(hex: $0) }, "\(t.name) chunks")
            }
        }
    }

    @Test func assemblesRXFrames() throws {
        for r in fx.rx {
            var asm = OmronFrameAssembler()
            var frame: OmronFrame?
            var error: Error?
            do {
                for (i, chunk) in r.chunks.enumerated() {
                    let f = try asm.receive(channel: i, bytes: bytes(hex: chunk))
                    if i < r.chunks.count - 1 { #expect(f == nil, "\(r.name): frame before last chunk") }
                    frame = f
                }
            } catch let e { error = e }

            if r.error == "checksum" {
                #expect(error as? OmronFrameError == .badChecksum, "\(r.name)")
                continue
            }
            #expect(error == nil, "\(r.name)")
            let e = try #require(r.expected)
            let f = try #require(frame, "\(r.name)")
            #expect(f.type == UInt16(e.type, radix: 16), "\(r.name) type")
            #expect(f.address == e.address, "\(r.name) address")
            if let data = e.data { #expect(f.data == bytes(hex: data), "\(r.name) data") }
            if let status = e.status { #expect(Int(f.statusByte) == status, "\(r.name) status") }
        }
    }

    @Test func chunksArriveOutOfOrder() throws {
        let r = try #require(fx.rx.first { $0.chunks.count == 4 })
        var asm = OmronFrameAssembler()
        for i in [3, 1, 2] { #expect(try asm.receive(channel: i, bytes: bytes(hex: r.chunks[i])) == nil) }
        let f = try #require(try asm.receive(channel: 0, bytes: bytes(hex: r.chunks[0])))
        #expect(f.data == bytes(hex: r.expected!.data!))
    }

    @Test func assemblerResetsAfterFrame() throws {
        let r = try #require(fx.rx.first { $0.chunks.count == 4 })
        var asm = OmronFrameAssembler()
        for _ in 0..<2 {
            var last: OmronFrame?
            for (i, c) in r.chunks.enumerated() { last = try asm.receive(channel: i, bytes: bytes(hex: c)) }
            #expect(last != nil)
        }
    }
}

@Suite struct OmronRingBufferTests {
    @Test func readPlansMatchFixtures() throws {
        let fx = try Fixtures.load("omron/ring-buffer.json", as: RingBufferFixtures.self)
        for c in fx.cases {
            let got = OmronRingBuffer.readPlan(userStart: c.userStart, recordsPerUser: c.recordsPerUser,
                                               nextWriteSlot: c.nextWriteSlot, unread: c.unread)
            #expect(got == c.expected.map { OmronMemoryRead(address: $0.address, size: $0.size) },
                    "next=\(c.nextWriteSlot) unread=\(c.unread)")
        }
    }
}

// Ground truth: protocol/captures/hem-6320t-bp654/ringbuffer-user1.hex (real BP654 memory layout, readings redacted, 100 records).
@Suite struct OmronCaptureTests {
    @Test func decodesRealHEM6320TRingBuffer() throws {
        let url = Fixtures.root.deletingLastPathComponent().appendingPathComponent("captures/hem-6320t-bp654/ringbuffer-user1.hex")
        let raw = bytes(hex: try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        let user = OmronSession.decodeRingBuffer(raw, user: 1, layout: OmronModel.hem6320T.layout)
        #expect(user.records.count == 100)
        #expect(user.rejected.isEmpty)
        for r in user.records {
            // Physical limits, not "normal": the capture's readings are made up (protocol/tools/redact_captures.py).
            #expect((60...260).contains(r.systolic) && (30...160).contains(r.diastolic) && (30...200).contains(r.pulse),
                    "implausible \(r)")
            #expect(r.systolic > r.diastolic)
        }
        // Slot 0, decoded by layout C (not yet compared with the device display).
        let slot0 = try #require(try OmronRecordDecoder.decode(Array(raw[0..<14]), layout: .c))
        #expect((slot0.systolic, slot0.diastolic, slot0.pulse) == (110, 70, 60))
    }
}

@Suite struct OmronModelDetectionTests {
    // Ground truth: protocol/captures/README.md
    @Test(arguments: [
        ("BLEsmart_00000119AA0119000001", "HEM-6320T"),
        ("BLEsmart_0000011FAA011F000001", "HEM-7600T"),
        ("blesmart_0000011faa011f000001", "HEM-7600T"),
    ])
    func detectsKnownCodes(name: String, modelID: String) {
        #expect(OmronModel.detect(advertisedName: name)?.id == modelID)
    }

    @Test(arguments: ["BLEsmart_00000999AABBCCDDEEFF", "BLEsmart_", "Living Room TV", ""])
    func unknownNamesGiveNil(name: String) {
        #expect(OmronModel.detect(advertisedName: name) == nil)
    }

    @Test func modelCodeIsParsed() {
        #expect(OmronModel.modelCode(advertisedName: "BLEsmart_00000119AA0119000001") == "0119")
        #expect(OmronModel.modelCode(advertisedName: "Other") == nil)
    }
}

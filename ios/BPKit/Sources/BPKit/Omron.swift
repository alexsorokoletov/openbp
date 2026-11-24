// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Spec: protocol/omron.md

/// One stored Omron record. Pressures in mmHg, pulse in beats/min.
public struct OmronRecord: Equatable, Sendable {
    public var systolic: Int
    public var diastolic: Int
    public var pulse: Int
    public var timestamp: LocalDateTime
    public var bodyMovement: Bool
    public var irregularHeartbeat: Bool
}

public enum OmronRecordLayout: Sendable {
    /// HEM-7600T
    case a
    /// HEM-6232T
    case b
    /// HEM-6320T: as A, but the year is bits 18-23 only
    case c
}

public enum OmronRecordError: Error, Equatable {
    case wrongSize(Int)
    case invalidDate(LocalDateTime)
}

public struct OmronModel: Sendable, Equatable {
    public var id: String
    public var marketingNames: [String]
    public var userStartAddresses: [Int]
    public var recordsPerUser: Int
    public var settingsReadAddress: Int
    public var settingsWriteAddress: Int
    public var layout: OmronRecordLayout
    public var supportsTimeSync: Bool
    public var readBlockSize = maxReadBlockSize
    /// Where the cuff goes. Only for display.
    public var isWrist = false

    public static let recordSize = 14
    /// The largest read that fits in one 64-byte reply frame.
    public static let maxReadBlockSize = 0x38

    public static let hem7600T = OmronModel(
        id: "HEM-7600T", marketingNames: ["BP7000", "Evolv"], userStartAddresses: [0x02AC], recordsPerUser: 100,
        settingsReadAddress: 0x0260, settingsWriteAddress: 0x0286, layout: .a, supportsTimeSync: true)
    public static let hem6232T = OmronModel(
        id: "HEM-6232T", marketingNames: ["RS7 Intelli IT"], userStartAddresses: [0x02E8, 0x0860],
        recordsPerUser: 100, settingsReadAddress: 0x0260, settingsWriteAddress: 0x02A4, layout: .b,
        supportsTimeSync: false, isWrist: true)
    /// Values from hass-omron (MIT); BP654 is HEM-6320T-Z there. Unverified on our device.
    public static let hem6320T = OmronModel(
        id: "HEM-6320T", marketingNames: ["BP654", "7 Series Wrist"], userStartAddresses: [0x0370],
        recordsPerUser: 100, settingsReadAddress: 0x0F74, settingsWriteAddress: 0x0F9A, layout: .c,
        supportsTimeSync: true, readBlockSize: 0x2C, isWrist: true)
    public static let all = [hem7600T, hem6232T, hem6320T]

    // MARK: Detection (protocol/omron.md "Model detection")

    /// Model codes seen in `BLEsmart_0000<code>…` names. Ground truth: protocol/captures/README.md.
    public static let knownModelCodes: [String: OmronModel] = ["0119": hem6320T, "011F": hem7600T]

    /// The 4-digit model code from an advertised name like `BLEsmart_00000119AA0119000001`.
    public static func modelCode(advertisedName: String) -> String? {
        let prefix = "BLESMART_0000"
        let upper = advertisedName.uppercased()
        guard upper.hasPrefix(prefix) else { return nil }
        let code = upper.dropFirst(prefix.count).prefix(4)
        guard code.count == 4, code.allSatisfy(\.isHexDigit) else { return nil }
        return String(code)
    }

    public static func detect(advertisedName: String) -> OmronModel? {
        modelCode(advertisedName: advertisedName).flatMap { knownModelCodes[$0] }
    }

    /// A name for people, for example "Omron BP7000".
    public var displayName: String {
        let extra = marketingNames.dropFirst().first.map { " (\($0))" } ?? ""
        return "Omron " + (marketingNames.first ?? id) + extra
    }
}

public enum OmronRecordDecoder {
    /// Returns nil for an empty slot (14 × 0xFF).
    public static func decode(_ bytes: [UInt8], layout: OmronRecordLayout) throws -> OmronRecord? {
        guard bytes.count == OmronModel.recordSize else { throw OmronRecordError.wrongSize(bytes.count) }
        if bytes.allSatisfy({ $0 == 0xFF }) { return nil }
        func bits(_ first: Int, _ last: Int) -> Int { readBits(bytes, first, last) }

        let year: Int
        let movement: Bool
        let irregular: Bool
        switch layout {
        case .a:
            year = 2000 + bits(16, 23)
            (movement, irregular) = (bits(32, 32) == 1, bits(33, 33) == 1)
        case .b:
            year = 2000 + bits(18, 23)
            (movement, irregular) = (bits(33, 33) == 1, bits(32, 32) == 1)
        case .c:
            year = 2000 + bits(18, 23)
            (movement, irregular) = (bits(32, 32) == 1, bits(33, 33) == 1)
        }
        let timestamp = LocalDateTime(year: year, month: bits(34, 37), day: bits(38, 42), hour: bits(43, 47),
                                      minute: bits(52, 57), second: min(bits(58, 63), 59))
        guard timestamp.isValid else { throw OmronRecordError.invalidDate(timestamp) }
        return OmronRecord(systolic: bits(8, 15) + 25, diastolic: bits(0, 7), pulse: bits(24, 31),
                           timestamp: timestamp, bodyMovement: movement, irregularHeartbeat: irregular)
    }

    /// Bits `first...last` as an unsigned integer. Bit 0 is the most significant bit of byte 0.
    static func readBits(_ bytes: [UInt8], _ first: Int, _ last: Int) -> Int {
        var v = 0
        for pos in first...last {
            v = (v << 1) | Int((bytes[pos / 8] >> (7 - pos % 8)) & 1)
        }
        return v
    }
}

// MARK: - Framing

public struct OmronFrame: Equatable, Sendable {
    public var type: UInt16
    public var address: Int
    /// The N field. For reads it is the requested size.
    public var length: Int
    public var data: [UInt8]
    /// Byte at offset 6. For the end-session reply it is the status code.
    public var statusByte: UInt8
}

public enum OmronFrameError: Error, Equatable {
    case badChecksum
    case tooShort
    /// The length byte asks for more than 4 chunks (64 bytes).
    case tooLong
}

public enum OmronCommand {
    public static let channelWidth = 16
    public static let maxChunks = 4

    public static func startSession() -> [UInt8] { frame(type: 0x0000, address: 0, length: 0x10) }
    public static func endSession() -> [UInt8] { frame(type: 0x0F00, address: 0, length: 0) }

    public static func read(address: Int, size: Int) -> [UInt8] {
        precondition((1...OmronModel.maxReadBlockSize).contains(size), "read size \(size) out of range")
        return frame(type: 0x0100, address: address, length: size)
    }

    public static func write(address: Int, data: [UInt8]) -> [UInt8] {
        precondition(!data.isEmpty && data.count + 8 <= channelWidth * maxChunks, "write size \(data.count) out of range")
        return frame(type: 0x01C0, address: address, length: data.count, data: data)
    }

    /// Splits a frame into 16-byte chunks. Chunk n goes to TX channel n.
    public static func chunks(_ frame: [UInt8]) -> [[UInt8]] {
        stride(from: 0, to: frame.count, by: channelWidth).map { Array(frame[$0..<min($0 + channelWidth, frame.count)]) }
    }

    static func frame(type: UInt16, address: Int, length: Int, data: [UInt8] = []) -> [UInt8] {
        precondition((0...0xFFFF).contains(address), "address \(address) out of range")
        var f: [UInt8] = [UInt8(data.count + 8), UInt8(type >> 8), UInt8(type & 0xFF),
                          UInt8(address >> 8), UInt8(address & 0xFF), UInt8(length)]
        f += data
        f.append(0)
        f.append(f.reduce(0, ^))
        return f
    }
}

/// Joins RX chunks from the 4 RX channels into frames.
public struct OmronFrameAssembler: Sendable {
    private var buffers: [[UInt8]?] = Array(repeating: nil, count: OmronCommand.maxChunks)

    public init() {}

    /// Feed one notification. Returns a frame when all chunks are present.
    /// Throws on a bad checksum; the buffers are cleared in that case too.
    public mutating func receive(channel: Int, bytes: [UInt8]) throws -> OmronFrame? {
        guard buffers.indices.contains(channel) else { return nil }
        buffers[channel] = bytes
        guard let first = buffers[0], let lengthByte = first.first else { return nil }
        let total = Int(lengthByte)
        let needed = (total + OmronCommand.channelWidth - 1) / OmronCommand.channelWidth
        guard needed <= buffers.count else {
            reset()
            throw OmronFrameError.tooLong
        }
        var joined: [UInt8] = []
        for i in 0..<needed {
            guard let chunk = buffers[i] else { return nil }
            joined += chunk
        }
        reset()
        return try Self.parse(joined, length: total)
    }

    public mutating func reset() {
        buffers = Array(repeating: nil, count: OmronCommand.maxChunks)
    }

    static func parse(_ joined: [UInt8], length: Int) throws -> OmronFrame {
        guard length >= 8, joined.count >= length else { throw OmronFrameError.tooShort }
        let f = Array(joined[0..<length])
        guard f.reduce(0, ^) == 0 else { throw OmronFrameError.badChecksum }
        let n = Int(f[5])
        // Spec: if N is larger than the received data, treat the block as empty (all 0xFF).
        let data = n > length - 8 ? [UInt8](repeating: 0xFF, count: n) : Array(f[6..<(6 + n)])
        return OmronFrame(type: UInt16(f[1]) << 8 | UInt16(f[2]), address: Int(f[3]) << 8 | Int(f[4]),
                          length: n, data: data, statusByte: f[6])
    }
}

// MARK: - Ring buffer

public struct OmronMemoryRead: Equatable, Sendable {
    public var address: Int
    public var size: Int
}

public enum OmronRingBuffer {
    /// Memory reads that cover the `unread` slots before `nextWriteSlot`, with wrap-around.
    public static func readPlan(userStart: Int, recordsPerUser: Int, nextWriteSlot: Int, unread: Int,
                                recordSize: Int = OmronModel.recordSize) -> [OmronMemoryRead] {
        let unread = min(max(unread, 0), recordsPerUser)
        let next = min(max(nextWriteSlot, 0), recordsPerUser)
        guard unread > 0 else { return [] }
        if next >= unread {
            return [OmronMemoryRead(address: userStart + recordSize * (next - unread), size: recordSize * unread)]
        }
        return [
            OmronMemoryRead(address: userStart, size: recordSize * next),
            OmronMemoryRead(address: userStart + recordSize * (recordsPerUser + next - unread),
                            size: recordSize * (unread - next)),
        ].filter { $0.size > 0 }
    }
}

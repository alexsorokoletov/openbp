// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Loads the shared fixtures from `protocol/fixtures/` at the repo root.
enum Fixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // BPKitTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // BPKit
        .deletingLastPathComponent() // ios
        .deletingLastPathComponent() // repo root
        .appendingPathComponent("protocol/fixtures")

    static func load<T: Decodable>(_ path: String, as: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appendingPathComponent(path)))
    }
}

func bytes(hex: String) -> [UInt8] {
    var out: [UInt8] = []
    var i = hex.startIndex
    while i < hex.endIndex {
        let j = hex.index(i, offsetBy: 2)
        out.append(UInt8(hex[i..<j], radix: 16)!)
        i = j
    }
    return out
}

// MARK: - Fixture shapes

struct OmronRecordFixtures: Decodable {
    struct Expected: Decodable {
        let systolic, diastolic, pulse, year, month, day, hour, minute, second, bodyMovement, irregularHeartbeat: Int
    }
    struct Case: Decodable {
        let name: String
        let hex: String
        let expected: Expected?
        let empty: Bool?
        let invalid: Bool?
    }
    let source: String
    let cases: [Case]
}

struct OmronFrameFixtures: Decodable {
    struct Command: Decodable {
        let op: String
        let address: Int
        let size: Int?
        let data: String?
    }
    struct TX: Decodable {
        let name: String
        let hex: String
        let command: Command?
        let chunks: [String]?
    }
    struct RXExpected: Decodable {
        let type: String
        let address: Int
        let data: String?
        let status: Int?
    }
    struct RX: Decodable {
        let name: String
        let chunks: [String]
        let expected: RXExpected?
        let error: String?
    }
    let tx: [TX]
    let rx: [RX]
}

struct RingBufferFixtures: Decodable {
    struct Read: Decodable { let address, size: Int }
    struct Case: Decodable {
        let userStart, recordsPerUser, nextWriteSlot, unread: Int
        let expected: [Read]
    }
    let cases: [Case]
}

struct BLSFixtures: Decodable {
    struct Status: Decodable {
        let bodyMovement, cuffTooLoose, irregularPulse, improperPosition: Bool
        let pulseRange: String
    }
    struct Expected: Decodable {
        let unit: String
        let systolic, diastolic: Int
        let map: Int?
        let timestamp: String?
        let pulse: Int?
        let userId: Int?
        let status: Status?
    }
    struct Case: Decodable {
        let name: String
        let hex: String
        let expected: Expected?
        let error: String?
    }
    let cases: [Case]
}

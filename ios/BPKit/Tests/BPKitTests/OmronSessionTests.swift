// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import Testing
@testable import BPKit

/// A simulated Omron device. It answers frames from a memory image, as omron.md describes.
final class FakeOmronDevice: OmronLink, @unchecked Sendable {
    var memory = [UInt8](repeating: 0xFF, count: 0x1000)
    var storedKey: [UInt8]?
    var inPairingMode = false
    /// Number of `02 00…` writes to refuse before the device enters key programming mode (simulates slow bonding).
    var refuseProgrammingModeTimes = 0
    var endStatus: UInt8 = 0
    /// Answer reads at this address with one byte less than asked (a valid but short frame).
    var shortReplyAddress: Int?
    var log: [String] = []
    private var programming = false
    private var unlocked = false

    func unlockExchange(_ payload: [UInt8]) async throws -> [UInt8] {
        switch payload.first {
        case 0x02 where inPairingMode:
            if refuseProgrammingModeTimes > 0 {
                refuseProgrammingModeTimes -= 1
                return [0x82, 0x0F]
            }
            programming = true
            return [0x82, 0x00]
        case 0x00 where programming:
            storedKey = Array(payload.dropFirst())
            programming = false
            unlocked = true
            return [0x80, 0x00]
        case 0x01:
            unlocked = storedKey == Array(payload.dropFirst())
            return unlocked ? [0x81, 0x00] : [0x81, 0x01]
        default:
            return [0xFF, 0xFF]
        }
    }

    func exchange(_ request: [UInt8]) async throws -> OmronFrame {
        let type = UInt16(request[1]) << 8 | UInt16(request[2])
        let address = Int(request[3]) << 8 | Int(request[4])
        let n = Int(request[5])
        log.append(String(format: "%04x@%04x/%d", type, address, n))
        let reply: [UInt8]
        switch type {
        case 0x01C0:
            let data = Array(request[6..<(6 + n)])
            memory.replaceSubrange(address..<address + n, with: data)
            reply = OmronCommand.frame(type: 0x81C0, address: address, length: n)
        case 0x0000: reply = OmronCommand.frame(type: 0x8000, address: 0, length: 0)
        case 0x0F00:
            reply = Array(OmronCommand.frame(type: 0x8F00, address: 0, length: 0).dropLast(2)) + [endStatus]
            return try OmronFrameAssembler.parse(reply + [reply.reduce(0, ^)], length: reply.count + 1)
        case 0x0100 where address == shortReplyAddress:
            reply = OmronCommand.frame(type: 0x8100, address: address, length: n - 1,
                                       data: Array(memory[address..<address + n - 1]))
        case 0x0100:
            reply = OmronCommand.frame(type: 0x8100, address: address, length: n, data: Array(memory[address..<address + n]))
        default: reply = OmronCommand.frame(type: 0xFFFF, address: 0, length: 0)
        }
        return try OmronFrameAssembler.parse(reply, length: reply.count)
    }
}

@Suite struct OmronSessionTests {
    let key: [UInt8] = Array(0x10..<0x20)

    func recordHex(_ name: String, layout: String = "a") throws -> [UInt8] {
        let fx = try Fixtures.load("omron/records-layout-\(layout).json", as: OmronRecordFixtures.self)
        return bytes(hex: try #require(fx.cases.first { $0.name == name }).hex)
    }

    @Test func programKeyThenUnlock() async throws {
        let device = FakeOmronDevice()
        device.inPairingMode = true
        device.refuseProgrammingModeTimes = 3
        var session = OmronSession(link: device, model: .hem7600T)
        session.keyProgrammingRetryDelay = .zero
        try await session.programKey(key)
        #expect(device.storedKey == key)
        #expect(device.log == ["0000@0000/16", "0f00@0000/0"])
        try await session.unlock(key)
    }

    @Test func programKeyGivesUpAfterAttempts() async throws {
        let device = FakeOmronDevice()
        device.inPairingMode = true
        device.refuseProgrammingModeTimes = 100
        var session = OmronSession(link: device, model: .hem7600T)
        session.keyProgrammingRetryDelay = .zero
        await #expect(throws: OmronSessionError.keyProgrammingModeNotEntered(lastReply: [0x82, 0x0F])) {
            try await session.programKey(key)
        }
        #expect(device.refuseProgrammingModeTimes == 90)
    }

    @Test func wrongKeyIsRejected() async throws {
        let device = FakeOmronDevice()
        device.storedKey = key
        let session = OmronSession(link: device, model: .hem7600T)
        await #expect(throws: OmronSessionError.keyRejected(reply: [0x81, 0x01])) {
            try await session.unlock([UInt8](repeating: 0, count: 16))
        }
        await #expect(throws: OmronSessionError.keyMustBe16Bytes) { try await session.unlock([1, 2, 3]) }
    }

    @Test func readsAllRecordsSortedAcrossRingWrap() async throws {
        let device = FakeOmronDevice()
        let model = OmronModel.hem7600T
        let newer = try recordHex("typical")           // 2026-11-23
        let older = try recordHex("both flags")        // 2024-02-29
        let invalid = try recordHex("invalid month is rejected")
        let start = model.userStartAddresses[0]
        device.memory.replaceSubrange(start..<start + 14, with: newer)              // slot 0 (after wrap)
        device.memory.replaceSubrange(start + 14 * 99..<start + 14 * 100, with: older) // slot 99
        device.memory.replaceSubrange(start + 14 * 50..<start + 14 * 51, with: invalid)

        let users = try await OmronSession(link: device, model: model).readAllRecords()

        #expect(users.count == 1)
        let user = try #require(users.first)
        #expect(user.user == 1)
        #expect(user.records.map(\.timestamp.year) == [2024, 2026])
        #expect(user.rejected == [invalid])
        #expect(user.raw.count == 1400)
        // start + 25 block reads (1400 / 56) + end
        #expect(device.log.count == 27)
        #expect(device.log.first == "0000@0000/16")
        #expect(device.log[1] == String(format: "0100@%04x/56", start))
        #expect(device.log.last == "0f00@0000/0")
    }

    @Test func readsBothUsersOfTwoUserModel() async throws {
        let device = FakeOmronDevice()
        let model = OmronModel.hem6232T
        device.memory.replaceSubrange(model.userStartAddresses[1]..<model.userStartAddresses[1] + 14,
                                      with: try recordHex("typical", layout: "b"))
        let users = try await OmronSession(link: device, model: model).readAllRecords()
        #expect(users.map(\.user) == [1, 2])
        #expect(users.map(\.records.count) == [0, 1])
    }

    @Test func hem6320TReadsWith44ByteBlocks() async throws {
        let device = FakeOmronDevice()
        let model = OmronModel.hem6320T
        let start = model.userStartAddresses[0]
        device.memory.replaceSubrange(start..<start + 14, with: try recordHex("typical", layout: "c"))
        let users = try await OmronSession(link: device, model: model).readAllRecords()
        #expect(users.map(\.records.count) == [1])
        // start + ceil(1400 / 44) = 32 block reads + end
        #expect(device.log.count == 34)
        #expect(device.log[1] == String(format: "0100@%04x/44", start))
    }

    // Clock: protocol/omron.md "Time" (month, year-2000, hour, day, second, minute, 0x00, sum).
    @Test func clockEncodeDecodeRoundTrip() throws {
        let now = LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 5, second: 30)
        let section = OmronClock.encode(now, keeping: [0xAB, 0xCD])
        // Checksum: (0xAB + 0xCD + 11 + 26 + 21 + 23 + 30 + 5) & 0xFF = 492 & 0xFF = 0xEC
        let expected: [UInt8] = [0xAB, 0xCD, 11, 26, 21, 23, 30, 5, 0x00, 0xEC]
        #expect(section == expected)
        #expect(OmronClock.decode(section) == now)
        #expect(OmronClock.decode([0, 0, 13, 26, 0, 1, 0, 0, 0, 0]) == nil) // invalid month
        #expect(OmronClock.decode([1, 2, 3]) == nil)
    }

    @Test func setClockWritesSectionAndVerifies() async throws {
        let device = FakeOmronDevice()
        let model = OmronModel.hem6320T
        // Old clock: 2017-05-13 10:31:59, kept bytes 0x12 0x34.
        let old: [UInt8] = OmronClock.encode(LocalDateTime(year: 2017, month: 5, day: 13, hour: 10, minute: 31, second: 59),
                                             keeping: [0x12, 0x34])
        let readAt = model.settingsReadAddress + OmronClock.offset
        device.memory.replaceSubrange(readAt..<readAt + 10, with: old)
        let session = OmronSession(link: device, model: model)

        #expect(try await session.readClock() == LocalDateTime(year: 2017, month: 5, day: 13, hour: 10, minute: 31, second: 59))

        let now = LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 5, second: 30)
        try await session.setClock(now)
        let writeAt = model.settingsWriteAddress + OmronClock.offset
        #expect(Array(device.memory[writeAt..<writeAt + 10]) == OmronClock.encode(now, keeping: [0x12, 0x34]))
        #expect(device.log.contains(String(format: "01c0@%04x/10", writeAt)))
        #expect(device.log.last == "0f00@0000/0")
    }

    @Test func readAllRecordsCanSetClockInSameSession() async throws {
        let device = FakeOmronDevice()
        let model = OmronModel.hem6320T
        let now = LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 5, second: 30)
        _ = try await OmronSession(link: device, model: model).readAllRecords(setClockTo: now)
        let writeAt = model.settingsWriteAddress + OmronClock.offset
        #expect(OmronClock.decode(Array(device.memory[writeAt..<writeAt + 10])) == now)
        #expect(device.log.filter { $0.hasPrefix("0000@") }.count == 1) // one session
        #expect(device.log.last == "0f00@0000/0")
    }

    // MARK: Clock check and resync

    func deviceWithClock(_ t: LocalDateTime?, model: OmronModel) -> FakeOmronDevice {
        let device = FakeOmronDevice()
        let at = model.settingsReadAddress + OmronClock.offset
        let bytes = t.map { OmronClock.encode($0, keeping: [0, 0]) } ?? [UInt8](repeating: 0xFF, count: 10)
        device.memory.replaceSubrange(at..<at + 10, with: bytes)
        return device
    }

    static let now = LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 30, second: 0)

    @Test(arguments: [
        (LocalDateTime(year: 2017, month: 5, day: 13, hour: 10, minute: 31, second: 59), true),  // years off
        (LocalDateTime(year: 2026, month: 11, day: 16, hour: 21, minute: 30, second: 0), true),  // a week off
        (LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 28, second: 0), true),  // 2 minutes off
        (LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 29, second: 20), false), // 40 s off
        (LocalDateTime(year: 2026, month: 11, day: 23, hour: 21, minute: 30, second: 50), false), // 50 s ahead
    ])
    func syncClockIfNeeded(before: LocalDateTime, expectWrite: Bool) async throws {
        let model = OmronModel.hem6320T
        let device = deviceWithClock(before, model: model)
        let result = try await OmronSession(link: device, model: model).syncClockIfNeeded(now: Self.now, tolerance: 60)
        #expect(result.before == before)
        #expect(result.wrote == expectWrite)
        let writeAt = model.settingsWriteAddress + OmronClock.offset
        let written = OmronClock.decode(Array(device.memory[writeAt..<writeAt + 10]))
        #expect(written == (expectWrite ? Self.now : nil))
    }

    @Test func syncClockWritesWhenClockInvalid() async throws {
        let model = OmronModel.hem6320T
        let device = deviceWithClock(nil, model: model)
        let result = try await OmronSession(link: device, model: model).syncClockIfNeeded(now: Self.now, tolerance: 60)
        #expect(result.before == nil)
        #expect(result.wrote)
    }

    @Test func secondsBetweenDates() {
        let a = LocalDateTime(year: 2024, month: 2, day: 28, hour: 23, minute: 59, second: 30)
        let b = LocalDateTime(year: 2024, month: 3, day: 1, hour: 0, minute: 0, second: 30)
        #expect(b.seconds(since: a) == 86_400 + 60) // leap day in between
        #expect(a.seconds(since: b) == -(86_400 + 60))
    }

    // Ground truth: protocol/captures/hem-6320t-bp654/read-clock.txt. Byte 8 (0x95) is not in the checksum
    // and the device changes it by itself; a clock write must keep it.
    @Test func clockWriteKeepsByte8FromDevice() async throws {
        let captured: [UInt8] = [0x00, 0xC0, 0x05, 0x11, 0x0A, 0x0D, 0x3F, 0x1F, 0x95, 0x4B]
        #expect(OmronClock.decode(captured) == LocalDateTime(year: 2017, month: 5, day: 13, hour: 10, minute: 31, second: 59))
        let model = OmronModel.hem6320T
        let device = FakeOmronDevice()
        let readAt = model.settingsReadAddress + OmronClock.offset
        device.memory.replaceSubrange(readAt..<readAt + 10, with: captured)
        _ = try await OmronSession(link: device, model: model).syncClockIfNeeded(now: Self.now)
        let writeAt = model.settingsWriteAddress + OmronClock.offset
        let written = Array(device.memory[writeAt..<writeAt + 10])
        #expect(Array(written.prefix(2)) == [0x00, 0xC0])
        #expect(written[8] == 0x95)
        #expect(OmronClock.decode(written) == Self.now)
    }

    @Test func setClockRefusedForModelWithoutTimeSync() async throws {
        let session = OmronSession(link: FakeOmronDevice(), model: .hem6232T)
        await #expect(throws: OmronSessionError.timeSyncNotSupported) {
            try await session.setClock(LocalDateTime(year: 2026, month: 1, day: 1, hour: 0, minute: 0, second: 0))
        }
    }

    @Test func readAllRecordsReportsProgressPerBlock() async throws {
        let device = FakeOmronDevice()
        let model = OmronModel.hem7600T
        let progress = ProgressLog()
        _ = try await OmronSession(link: device, model: model).readAllRecords { done, total in progress.add(done, total) }
        let steps = progress.values
        // 1400 bytes in 56-byte blocks = 25 steps, counted in records (100 per user).
        #expect(steps.count == 25)
        #expect(steps.first?.total == 100)
        #expect(steps.last?.done == 100)
        #expect(steps.map(\.done) == steps.map(\.done).sorted())
    }

    @Test func endSessionErrorStatusThrows() async throws {
        let device = FakeOmronDevice()
        device.endStatus = 3
        await #expect(throws: OmronSessionError.deviceStatus(3)) {
            try await OmronSession(link: device, model: .hem7600T).endSession()
        }
    }

    @Test func shortReadReplyThrows() async throws {
        let device = FakeOmronDevice()
        device.shortReplyAddress = 0x100
        await #expect(throws: OmronSessionError.shortRead(address: 0x100, expected: 56, got: 55)) {
            _ = try await OmronSession(link: device, model: .hem7600T).readMemory(address: 0x100, size: 112)
        }
    }

    @Test func readMemorySplitsBlocks() async throws {
        let device = FakeOmronDevice()
        for i in 0..<100 { device.memory[0x100 + i] = UInt8(i) }
        let data = try await OmronSession(link: device, model: .hem7600T).readMemory(address: 0x100, size: 100)
        #expect(data == (0..<100).map { UInt8($0) })
        #expect(device.log == ["0100@0100/56", "0100@0138/44"])
    }
}

final class ProgressLog: @unchecked Sendable {
    private(set) var values: [(done: Int, total: Int)] = []
    func add(_ done: Int, _ total: Int) { values.append((done, total)) }
}

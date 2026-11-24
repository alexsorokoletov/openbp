// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Spec: protocol/omron.md ("Pairing key", "Commands", "Records")

/// The transport under an Omron session. `BPKitBLE` implements it with CoreBluetooth; tests use a fake device.
public protocol OmronLink: Sendable {
    /// Write `payload` to the unlock characteristic and return the next notification from it.
    func unlockExchange(_ payload: [UInt8]) async throws -> [UInt8]
    /// Send one request frame on the TX channels and return the assembled reply frame.
    /// The link handles chunking, timeouts and resends.
    func exchange(_ request: [UInt8]) async throws -> OmronFrame
}

public enum OmronSessionError: Error, Equatable {
    case keyMustBe16Bytes
    case keyRejected(reply: [UInt8])
    case keyProgrammingModeNotEntered(lastReply: [UInt8])
    case keyProgrammingFailed(reply: [UInt8])
    case unexpectedReplyType(expected: UInt16, got: UInt16)
    case addressMismatch(expected: Int, got: Int)
    case deviceStatus(UInt8)
    case shortRead(address: Int, expected: Int, got: Int)
    case timeSyncNotSupported
}

/// One decoded record with its memory slot and raw bytes (the raw bytes identify it when the clock was stopped).
public struct OmronEntry: Equatable, Sendable {
    public var record: OmronRecord
    public var slot: Int
    public var raw: [UInt8]
}

/// Records for one user slot, plus what could not be decoded.
public struct OmronUserRecords: Equatable, Sendable {
    public var user: Int
    /// Sorted by time, like `entries`.
    public var records: [OmronRecord] { entries.map(\.record) }
    /// Decoded records with slot and raw bytes, sorted by time.
    public var entries: [OmronEntry]
    /// Raw 14-byte slots that did not decode (for example an invalid date).
    public var rejected: [[UInt8]]
    /// The full raw ring buffer, for capture fixtures.
    public var raw: [UInt8]
}

public struct OmronSession: Sendable {
    public let link: any OmronLink
    public let model: OmronModel
    public var keyProgrammingAttempts = 10
    public var keyProgrammingRetryDelay: Duration = .seconds(1)

    public init(link: any OmronLink, model: OmronModel) {
        self.link = link
        self.model = model
    }

    // MARK: Pairing key

    /// First pairing. The device must show a blinking `-P-`. The caller must enable notify on all RX channels
    /// (this also starts OS bonding) before it calls this function.
    public func programKey(_ key: [UInt8]) async throws {
        guard key.count == 16 else { throw OmronSessionError.keyMustBe16Bytes }
        var reply: [UInt8] = []
        var entered = false
        for attempt in 0..<keyProgrammingAttempts {
            if attempt > 0 { try await Task.sleep(for: keyProgrammingRetryDelay) }
            reply = try await link.unlockExchange([0x02] + [UInt8](repeating: 0, count: 16))
            if reply.starts(with: [0x82, 0x00]) {
                entered = true
                break
            }
        }
        guard entered else { throw OmronSessionError.keyProgrammingModeNotEntered(lastReply: reply) }

        reply = try await link.unlockExchange([0x00] + key)
        guard reply.starts(with: [0x80, 0x00]) else { throw OmronSessionError.keyProgrammingFailed(reply: reply) }

        try await startSession()
        try await endSession()
    }

    /// Normal connection: unlock with the stored key.
    public func unlock(_ key: [UInt8]) async throws {
        guard key.count == 16 else { throw OmronSessionError.keyMustBe16Bytes }
        let reply = try await link.unlockExchange([0x01] + key)
        guard reply.starts(with: [0x81, 0x00]) else { throw OmronSessionError.keyRejected(reply: reply) }
    }

    // MARK: Session

    public func startSession() async throws {
        let reply = try await link.exchange(OmronCommand.startSession())
        try expect(reply, type: 0x8000)
    }

    public func endSession() async throws {
        let reply = try await link.exchange(OmronCommand.endSession())
        try expect(reply, type: 0x8F00)
        guard reply.statusByte == 0 else { throw OmronSessionError.deviceStatus(reply.statusByte) }
    }

    /// Reads `size` bytes in blocks of `model.readBlockSize` bytes. `afterBlock` gets the bytes read so far.
    public func readMemory(address: Int, size: Int, afterBlock: ((Int) -> Void)? = nil) async throws -> [UInt8] {
        var out: [UInt8] = []
        var offset = 0
        while offset < size {
            let blockSize = min(model.readBlockSize, size - offset)
            let reply = try await link.exchange(OmronCommand.read(address: address + offset, size: blockSize))
            try expect(reply, type: 0x8100, address: address + offset)
            // A short block would shift every later 14-byte record boundary.
            guard reply.data.count == blockSize else {
                throw OmronSessionError.shortRead(address: address + offset, expected: blockSize, got: reply.data.count)
            }
            out += reply.data
            offset += blockSize
            afterBlock?(offset)
        }
        return out
    }

    /// Reads the full ring buffer of every user. Call after `unlock`. Starts and ends the session.
    /// With `setClockTo`, also sets the device clock in the same session (if the model supports it), as the vendor app does.
    /// `progress` gets (records read, total records) after each block, over all users.
    public func readAllRecords(setClockTo now: LocalDateTime? = nil,
                               progress: ((_ done: Int, _ total: Int) -> Void)? = nil) async throws -> [OmronUserRecords] {
        try await startSession()
        var result: [OmronUserRecords] = []
        let total = model.recordsPerUser * model.userStartAddresses.count
        for (index, start) in model.userStartAddresses.enumerated() {
            let before = index * model.recordsPerUser
            let raw = try await readMemory(address: start, size: model.recordsPerUser * OmronModel.recordSize) { bytes in
                progress?(before + bytes / OmronModel.recordSize, total)
            }
            result.append(Self.decodeRingBuffer(raw, user: index + 1, layout: model.layout))
        }
        if let now, model.supportsTimeSync { try await writeClock(now) }
        try await endSession()
        return result
    }

    // MARK: Clock

    /// Reads the device clock. Starts and ends the session. Nil if the stored value is not a valid date.
    public func readClock() async throws -> LocalDateTime? {
        try await startSession()
        let section = try await readClockSection()
        try await endSession()
        return OmronClock.decode(section)
    }

    /// Sets the device clock. Starts and ends the session.
    public func setClock(_ now: LocalDateTime) async throws {
        guard model.supportsTimeSync else { throw OmronSessionError.timeSyncNotSupported }
        try await startSession()
        try await writeClock(now)
        try await endSession()
    }

    public struct ClockSync: Equatable, Sendable {
        /// The device clock before the check. Nil if it was not a valid date.
        public var before: LocalDateTime?
        public var wrote: Bool
        public init(before: LocalDateTime?, wrote: Bool) {
            self.before = before
            self.wrote = wrote
        }
    }

    /// Reads the device clock and sets it to `now` when it is invalid or more than `tolerance` seconds off.
    /// Starts and ends the session.
    public func syncClockIfNeeded(now: LocalDateTime, tolerance: Int = 60) async throws -> ClockSync {
        guard model.supportsTimeSync else { throw OmronSessionError.timeSyncNotSupported }
        try await startSession()
        let current = try await readClockSection()
        let before = OmronClock.decode(current)
        let needsWrite = before.map { abs(now.seconds(since: $0)) > tolerance } ?? true
        if needsWrite {
            try await writeMemory(address: model.settingsWriteAddress + OmronClock.offset,
                                  data: OmronClock.update(current, to: now))
        }
        try await endSession()
        return ClockSync(before: before, wrote: needsWrite)
    }

    /// The 10-byte clock area. Call inside a session.
    private func readClockSection() async throws -> [UInt8] {
        try await readMemory(address: model.settingsReadAddress + OmronClock.offset, size: OmronClock.size)
    }

    /// Call inside a session.
    func writeClock(_ now: LocalDateTime) async throws {
        let current = try await readClockSection()
        try await writeMemory(address: model.settingsWriteAddress + OmronClock.offset, data: OmronClock.update(current, to: now))
    }

    public func writeMemory(address: Int, data: [UInt8]) async throws {
        let reply = try await link.exchange(OmronCommand.write(address: address, data: data))
        try expect(reply, type: 0x81C0, address: address)
    }

    static func decodeRingBuffer(_ raw: [UInt8], user: Int, layout: OmronRecordLayout) -> OmronUserRecords {
        var entries: [OmronEntry] = []
        var rejected: [[UInt8]] = []
        for (slot, slotStart) in stride(from: 0, to: raw.count, by: OmronModel.recordSize).enumerated() {
            let bytes = Array(raw[slotStart..<min(slotStart + OmronModel.recordSize, raw.count)])
            do {
                if let record = try OmronRecordDecoder.decode(bytes, layout: layout) {
                    entries.append(OmronEntry(record: record, slot: slot, raw: bytes))
                }
            } catch {
                rejected.append(bytes)
            }
        }
        // Slot order is not time order (ring buffer). Equal times keep slot order.
        entries.sort { ($0.record.timestamp, $0.slot) < ($1.record.timestamp, $1.slot) }
        return OmronUserRecords(user: user, entries: entries, rejected: rejected, raw: raw)
    }

    private func expect(_ reply: OmronFrame, type: UInt16, address: Int? = nil) throws {
        guard reply.type == type else { throw OmronSessionError.unexpectedReplyType(expected: type, got: reply.type) }
        if let address, reply.address != address {
            throw OmronSessionError.addressMismatch(expected: address, got: reply.address)
        }
    }
}

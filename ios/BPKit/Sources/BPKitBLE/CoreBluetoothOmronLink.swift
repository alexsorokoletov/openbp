// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// Spec: protocol/omron.md ("GATT", "Framing")
import BPKit
@preconcurrency import CoreBluetooth
import Foundation

public enum OmronGATT {
    public static let service = "ECBE3980-C9A2-11E1-B1BD-0002A5D5C51B"
    public static let unlock = "B305B680-AEE7-11E1-A730-0002A5D5C51B"
    public static let tx = [
        "DB5B55E0-AEE7-11E1-965E-0002A5D5C51B",
        "E0B8A060-AEE7-11E1-92F4-0002A5D5C51B",
        "0AE12B00-AEE8-11E1-A192-0002A5D5C51B",
        "10E1BA60-AEE8-11E1-89E5-0002A5D5C51B",
    ]
    public static let rx = [
        "49123040-AEE8-11E1-A74D-0002A5D5C51B",
        "4D0BF320-AEE8-11E1-A0D9-0002A5D5C51B",
        "5128CE60-AEE8-11E1-B84B-0002A5D5C51B",
        "560F1420-AEE8-11E1-8184-0002A5D5C51B",
    ]
}

/// `OmronLink` over CoreBluetooth. Joins RX chunks, resends on timeout.
public final class CoreBluetoothOmronLink: OmronLink, @unchecked Sendable {
    public enum Direction: String, Sendable { case tx = ">", rx = "<" }
    /// Raw traffic callback: direction, channel name, bytes. Called on the BLE queue.
    public typealias TrafficHandler = (Direction, String, [UInt8]) -> Void

    public let peripheral: BLEPeripheral
    public var frameTimeout: TimeInterval = 1.0
    public var frameAttempts = 5
    public var unlockTimeout: TimeInterval = 10
    /// Read and written only on the BLE queue. Use `setOnTraffic`.
    private var onTraffic: TrafficHandler?

    private var assembler = OmronFrameAssembler()
    private var pendingFrame: Pending<OmronFrame>?
    /// Reply type and address that the active request waits for. Other frames are stale replies.
    private var expectedReply: (type: UInt16, address: Int)?
    private var pendingUnlock: Pending<[UInt8]>?
    private let rxIDs = OmronGATT.rx.map { CBUUID(string: $0) }
    private let unlockID = CBUUID(string: OmronGATT.unlock)

    public init(peripheral: BLEPeripheral) {
        self.peripheral = peripheral
        peripheral.setOnNotify { [weak self] uuid, bytes in self?.handleNotify(uuid, bytes) }
        peripheral.setOnDisconnect { [weak self] error in self?.handleDisconnect(error) }
    }

    /// Raw traffic log, called on the BLE queue. Use it to record capture fixtures.
    public func setOnTraffic(_ handler: TrafficHandler?) {
        peripheral.queue.sync { onTraffic = handler }
    }

    /// Enable notify on RX channel 0 first (this starts OS bonding on a new device), then the other RX channels.
    public func enableRXNotifications() async throws {
        for uuid in OmronGATT.rx { try await peripheral.setNotify(uuid, true) }
    }

    public func enableUnlockNotifications() async throws {
        try await peripheral.setNotify(OmronGATT.unlock, true)
    }

    // MARK: OmronLink

    public func unlockExchange(_ payload: [UInt8]) async throws -> [UInt8] {
        let pending = Pending<[UInt8]>(queue: peripheral.queue)
        peripheral.queue.sync { pendingUnlock = pending }
        log(.tx, "unlock", payload)
        try await peripheral.write(OmronGATT.unlock, payload, withResponse: true)
        return try await pending.value(timeout: unlockTimeout, label: "unlock reply")
    }

    public func exchange(_ request: [UInt8]) async throws -> OmronFrame {
        var lastError: Error = BLEError.timeout("frame")
        for _ in 0..<frameAttempts {
            do {
                return try await exchangeOnce(request)
            } catch BLEError.timeout(let label) {
                // Resend on timeout or on a broken frame (late chunks from an earlier reply can mix in).
                // A disconnect or other error stops at once.
                lastError = BLEError.timeout(label)
            } catch let error as OmronFrameError {
                lastError = error
            }
        }
        throw lastError
    }

    private func exchangeOnce(_ request: [UInt8]) async throws -> OmronFrame {
        let pending = Pending<OmronFrame>(queue: peripheral.queue)
        let requestType = UInt16(request[1]) << 8 | UInt16(request[2])
        let requestAddress = Int(request[3]) << 8 | Int(request[4])
        peripheral.queue.sync {
            assembler.reset()
            pendingFrame = pending
            expectedReply = (requestType | 0x8000, requestAddress)
        }
        for (channel, chunk) in OmronCommand.chunks(request).enumerated() {
            log(.tx, "tx\(channel)", chunk)
            try await peripheral.write(OmronGATT.tx[channel], chunk, withResponse: true)
        }
        return try await pending.value(timeout: frameTimeout, label: "frame reply")
    }

    // MARK: Notifications (on BLE queue)

    private func handleNotify(_ uuid: CBUUID, _ bytes: [UInt8]) {
        if uuid == unlockID {
            log(.rx, "unlock", bytes, onQueue: true)
            pendingUnlock?.resolve(.success(bytes))
            pendingUnlock = nil
            return
        }
        guard let channel = rxIDs.firstIndex(of: uuid) else { return }
        log(.rx, "rx\(channel)", bytes, onQueue: true)
        do {
            if let frame = try assembler.receive(channel: channel, bytes: bytes) {
                guard let expected = expectedReply, frame.type == expected.type, frame.address == expected.address
                else {
                    log(.rx, "stale", [], onQueue: true)
                    return
                }
                pendingFrame?.resolve(.success(frame))
                pendingFrame = nil
                expectedReply = nil
            }
        } catch {
            pendingFrame?.resolve(.failure(error))
            pendingFrame = nil
        }
    }

    private func handleDisconnect(_ error: Error?) {
        let failure = BLEError.disconnected(error?.localizedDescription)
        pendingFrame?.resolve(.failure(failure))
        pendingFrame = nil
        pendingUnlock?.resolve(.failure(failure))
        pendingUnlock = nil
    }

    /// Calls `onTraffic` at once, on the BLE queue, so the log order is the real order of events.
    /// RX is logged before the waiting request is resumed.
    private func log(_ direction: Direction, _ channel: String, _ bytes: [UInt8], onQueue: Bool = false) {
        if onQueue {
            onTraffic?(direction, channel, bytes)
        } else {
            peripheral.queue.sync { onTraffic?(direction, channel, bytes) }
        }
    }
}

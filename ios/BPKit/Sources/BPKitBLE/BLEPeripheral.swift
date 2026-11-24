// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
@preconcurrency import CoreBluetooth
import Foundation

public struct GATTCharacteristicInfo: Sendable, Hashable {
    public let uuid: String
    public let properties: [String]
}

public struct GATTServiceInfo: Sendable, Hashable {
    public let uuid: String
    public let characteristics: [GATTCharacteristicInfo]
}

/// A connected peripheral. All CoreBluetooth calls and callbacks run on `queue`.
public final class BLEPeripheral: NSObject, CBPeripheralDelegate, @unchecked Sendable {
    public let cb: CBPeripheral
    let queue: DispatchQueue

    // Read and written only on `queue`. Use the setters below from other threads.
    private var onNotify: ((CBUUID, [UInt8]) -> Void)?
    private var onDisconnect: ((Error?) -> Void)?

    /// `handler` is called on the BLE queue for each notification or indication.
    public func setOnNotify(_ handler: ((CBUUID, [UInt8]) -> Void)?) {
        queue.sync { onNotify = handler }
    }

    /// `handler` is called on the BLE queue when the peripheral disconnects.
    public func setOnDisconnect(_ handler: ((Error?) -> Void)?) {
        queue.sync { onDisconnect = handler }
    }

    private var discovery: Pending<Void>?
    private var servicesLeft = 0
    private var discoveryError: Error?
    /// Set once the peripheral disconnects. Every later operation fails at once with it.
    private var disconnectError: BLEError?
    private var notifyWaiters: [CBUUID: Pending<Void>] = [:]
    private var writeWaiters: [CBUUID: Pending<Void>] = [:]
    private var readWaiters: [CBUUID: Pending<[UInt8]>] = [:]

    init(peripheral: CBPeripheral, queue: DispatchQueue) {
        cb = peripheral
        self.queue = queue
        super.init()
        peripheral.delegate = self
    }

    /// Discovers all services and characteristics. Returns a GATT dump.
    public func discoverAll(timeout: TimeInterval = 15) async throws -> [GATTServiceInfo] {
        let pending = Pending<Void>(queue: queue)
        try queue.sync {
            try ensureConnected()
            discovery = pending
            discoveryError = nil
            cb.discoverServices(nil)
        }
        try await pending.value(timeout: timeout, label: "service discovery")
        return queue.sync {
            (cb.services ?? []).map { s in
                GATTServiceInfo(uuid: s.uuid.uuidString, characteristics: (s.characteristics ?? []).map {
                    GATTCharacteristicInfo(uuid: $0.uuid.uuidString, properties: Self.describe($0.properties))
                })
            }
        }
    }

    public func setNotify(_ uuid: String, _ enabled: Bool, timeout: TimeInterval = 30) async throws {
        let id = CBUUID(string: uuid)
        let pending = Pending<Void>(queue: queue)
        try queue.sync {
            try ensureConnected()
            guard let c = characteristic(id) else { throw BLEError.characteristicNotFound(uuid) }
            notifyWaiters[id] = pending
            cb.setNotifyValue(enabled, for: c)
        }
        // Long timeout: enabling notify on an encrypted characteristic can show the iOS pairing dialog.
        try await pending.value(timeout: timeout, label: "notify \(uuid)")
    }

    public func write(_ uuid: String, _ bytes: [UInt8], withResponse: Bool = true,
                      timeout: TimeInterval = 10) async throws {
        let id = CBUUID(string: uuid)
        let pending = Pending<Void>(queue: queue)
        try queue.sync {
            try ensureConnected()
            guard let c = characteristic(id) else { throw BLEError.characteristicNotFound(uuid) }
            if withResponse {
                writeWaiters[id] = pending
            } else {
                pending.resolve(.success(()))
            }
            cb.writeValue(Data(bytes), for: c, type: withResponse ? .withResponse : .withoutResponse)
        }
        try await pending.value(timeout: timeout, label: "write \(uuid)")
    }

    public func read(_ uuid: String, timeout: TimeInterval = 10) async throws -> [UInt8] {
        let id = CBUUID(string: uuid)
        let pending = Pending<[UInt8]>(queue: queue)
        try queue.sync {
            try ensureConnected()
            guard let c = characteristic(id) else { throw BLEError.characteristicNotFound(uuid) }
            readWaiters[id] = pending
            cb.readValue(for: c)
        }
        return try await pending.value(timeout: timeout, label: "read \(uuid)")
    }

    public func has(characteristic uuid: String) -> Bool {
        queue.sync { characteristic(CBUUID(string: uuid)) != nil }
    }

    // MARK: Internal (on queue)

    private func ensureConnected() throws {
        if let disconnectError { throw disconnectError }
        guard cb.state == .connected else { throw BLEError.disconnected("peripheral state \(cb.state.rawValue)") }
    }

    private func characteristic(_ id: CBUUID) -> CBCharacteristic? {
        for s in cb.services ?? [] {
            if let c = s.characteristics?.first(where: { $0.uuid == id }) { return c }
        }
        return nil
    }

    func handleDisconnect(_ error: Error?) {
        disconnectError = BLEError.disconnected(error?.localizedDescription)
        let failure = Result<Void, Error>.failure(BLEError.disconnected(error?.localizedDescription))
        discovery?.resolve(failure)
        notifyWaiters.values.forEach { $0.resolve(failure) }
        writeWaiters.values.forEach { $0.resolve(failure) }
        readWaiters.values.forEach { $0.resolve(.failure(BLEError.disconnected(error?.localizedDescription))) }
        notifyWaiters = [:]
        writeWaiters = [:]
        readWaiters = [:]
        onDisconnect?(error)
    }

    static func describe(_ p: CBCharacteristicProperties) -> [String] {
        let names: [(CBCharacteristicProperties, String)] = [
            (.read, "read"), (.write, "write"), (.writeWithoutResponse, "writeNoResp"), (.notify, "notify"),
            (.indicate, "indicate"), (.authenticatedSignedWrites, "signedWrite"),
            (.notifyEncryptionRequired, "notifyEncrypted"), (.indicateEncryptionRequired, "indicateEncrypted"),
        ]
        return names.filter { p.contains($0.0) }.map(\.1)
    }

    private static func result(_ error: Error?) -> Result<Void, Error> {
        failure(error).map { .failure($0) } ?? .success(())
    }

    private static func failure(_ error: Error?) -> Error? {
        error.map { BLEError.coreBluetooth(($0 as NSError).localizedDescription) }
    }

    // MARK: CBPeripheralDelegate (on queue)

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = Self.failure(error) { discovery?.resolve(.failure(e)); return }
        let services = peripheral.services ?? []
        servicesLeft = services.count
        if services.isEmpty { discovery?.resolve(.success(())) }
        services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                           error: Error?) {
        if discoveryError == nil, let e = Self.failure(error) { discoveryError = e }
        servicesLeft -= 1
        guard servicesLeft == 0 else { return }
        discovery?.resolve(discoveryError.map { .failure($0) } ?? .success(()))
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic,
                           error: Error?) {
        notifyWaiters.removeValue(forKey: c.uuid)?.resolve(Self.result(error))
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        writeWaiters.removeValue(forKey: c.uuid)?.resolve(Self.result(error))
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        let bytes = [UInt8](c.value ?? Data())
        if let waiter = readWaiters.removeValue(forKey: c.uuid) {
            waiter.resolve(Self.failure(error).map { .failure($0) } ?? .success(bytes))
            return
        }
        if error == nil { onNotify?(c.uuid, bytes) }
    }
}

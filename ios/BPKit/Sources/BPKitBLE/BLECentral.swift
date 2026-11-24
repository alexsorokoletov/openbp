// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
@preconcurrency import CoreBluetooth
import Foundation

public struct DiscoveredPeripheral: Identifiable, @unchecked Sendable {
    public var id: UUID { peripheral.identifier }
    public let peripheral: CBPeripheral
    public let name: String?
    public let rssi: Int
    public let serviceUUIDs: [String]
    /// Bluetooth SIG company identifier from the manufacturer data (first 2 bytes, little-endian).
    public let manufacturerID: UInt16?

    /// Omron Healthcare company identifier.
    public static let omronCompanyID: UInt16 = 0x020E

    /// True if the advertisement looks like a blood pressure monitor we can talk to.
    public var looksLikeBPMonitor: Bool {
        let upperName = name?.uppercased() ?? ""
        let services = Set(serviceUUIDs.map { $0.uppercased() })
        return manufacturerID == Self.omronCompanyID
            || upperName.hasPrefix("BLESMART") || upperName.contains("OMRON")
            || services.contains("1810") || services.contains(OmronGATT.service)
    }
}

/// Scans and connects. All CoreBluetooth calls and callbacks run on `queue`.
public final class BLECentral: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    public let queue = DispatchQueue(label: "openbp.ble")
    private var manager: CBCentralManager!
    private var powerWaiters: [Pending<Void>] = []
    private var scanContinuation: AsyncStream<DiscoveredPeripheral>.Continuation?
    private var scanID = UUID()
    private var scanServices: [CBUUID]?
    private var connectWaiters: [UUID: Pending<Void>] = [:]
    private var connected: [UUID: BLEPeripheral] = [:]
    private var disconnectWaiters: [UUID: Pending<Void>] = [:]
    /// Connections we asked to close whose `didDisconnect` has not arrived yet.
    /// A late callback for one of them must not touch a newer connection to the same peripheral.
    private var closing: [UUID: BLEPeripheral] = [:]

    public override init() {
        super.init()
        manager = CBCentralManager(delegate: self, queue: queue)
    }

    public func waitUntilPoweredOn(timeout: TimeInterval = 10) async throws {
        let pending = Pending<Void>(queue: queue)
        queue.sync {
            if manager.state == .poweredOn { pending.resolve(.success(())) } else { powerWaiters.append(pending) }
        }
        try await pending.value(timeout: timeout, label: "Bluetooth power on")
    }

    private var scanAllowsDuplicates = false

    /// Scans until the stream is cancelled. `services` nil scans for everything.
    /// `allowDuplicates`: report every advertisement (to know when a device stops and starts advertising again).
    public func scan(services: [CBUUID]? = nil, allowDuplicates: Bool = false) -> AsyncStream<DiscoveredPeripheral> {
        let id = UUID()
        return AsyncStream { continuation in
            queue.async {
                let old = self.scanContinuation
                self.scanID = id
                self.scanServices = services
                self.scanAllowsDuplicates = allowDuplicates
                self.scanContinuation = continuation
                old?.finish()
                self.manager.scanForPeripherals(withServices: services,
                                                options: [CBCentralManagerScanOptionAllowDuplicatesKey: allowDuplicates])
            }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.queue.async {
                    // A newer scan may own the scanner now. Only the active stream stops it.
                    guard self.scanID == id else { return }
                    self.manager.stopScan()
                    self.scanContinuation = nil
                }
            }
        }
    }

    /// A peripheral this app has seen before (by its iOS identifier), without scanning. Nil if iOS forgot it.
    public func knownPeripheral(_ id: UUID) -> CBPeripheral? {
        queue.sync { manager.retrievePeripherals(withIdentifiers: [id]).first }
    }

    public func connect(_ peripheral: CBPeripheral, timeout: TimeInterval = 15) async throws -> BLEPeripheral {
        let pending = Pending<Void>(queue: queue)
        let id = peripheral.identifier
        queue.sync {
            connectWaiters[id] = pending
            manager.connect(peripheral)
        }
        do {
            try await pending.value(timeout: timeout, label: "connect")
        } catch {
            queue.async { self.manager.cancelPeripheralConnection(peripheral) }
            throw error
        }
        return queue.sync {
            let p = BLEPeripheral(peripheral: peripheral, queue: queue)
            connected[id] = p
            return p
        }
    }

    /// Returns when CoreBluetooth reports the disconnect (or after `timeout`).
    public func disconnect(_ peripheral: BLEPeripheral, timeout: TimeInterval = 5) async {
        let pending = Pending<Void>(queue: queue)
        let id = peripheral.cb.identifier
        queue.sync {
            if peripheral.cb.state == .disconnected {
                pending.resolve(.success(()))
            } else {
                disconnectWaiters[id] = pending
                closing[id] = connected.removeValue(forKey: id) ?? peripheral
                manager.cancelPeripheralConnection(peripheral.cb)
            }
        }
        try? await pending.value(timeout: timeout, label: "disconnect")
    }

    // MARK: CBCentralManagerDelegate (on queue)

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            powerWaiters.forEach { $0.resolve(.success(())) }
            powerWaiters = []
            // CoreBluetooth stops scanning when power goes off. Restart an open scan when power returns.
            if scanContinuation != nil {
                central.scanForPeripherals(withServices: scanServices,
                                           options: [CBCentralManagerScanOptionAllowDuplicatesKey: scanAllowsDuplicates])
            }
        case .unauthorized, .unsupported, .poweredOff:
            powerWaiters.forEach { $0.resolve(.failure(BLEError.notPoweredOn("\(central.state.rawValue)"))) }
            powerWaiters = []
        default:
            break
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        var manufacturerID: UInt16?
        if let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, data.count >= 2 {
            manufacturerID = UInt16(data[data.startIndex]) | UInt16(data[data.startIndex + 1]) << 8
        }
        scanContinuation?.yield(DiscoveredPeripheral(peripheral: peripheral, name: name, rssi: RSSI.intValue,
                                                     serviceUUIDs: services.map(\.uuidString),
                                                     manufacturerID: manufacturerID))
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectWaiters.removeValue(forKey: peripheral.identifier)?.resolve(.success(()))
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectWaiters.removeValue(forKey: peripheral.identifier)?
            .resolve(.failure(BLEError.coreBluetooth(error?.localizedDescription ?? "connect failed")))
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                               error: Error?) {
        let id = peripheral.identifier
        if let old = closing.removeValue(forKey: id) {
            // The disconnect we asked for. It belongs to the old connection only.
            old.handleDisconnect(error)
            disconnectWaiters.removeValue(forKey: id)?.resolve(.success(()))
            return
        }
        connectWaiters.removeValue(forKey: id)?.resolve(.failure(BLEError.disconnected(error?.localizedDescription)))
        connected.removeValue(forKey: id)?.handleDisconnect(error)
    }
}

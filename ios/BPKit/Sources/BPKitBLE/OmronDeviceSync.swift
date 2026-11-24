// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// The one place that knows the order of steps on a real device. Used by the app and the probe.
import BPKit
import Foundation

/// What the clock step saw and did. Both clocks are read before either is written, so `omron.before` and
/// `standardBefore` are the device's own values (a frozen clock value is kept for the dating rule).
public struct ClockReport: Sendable {
    public var omron: OmronSession.ClockSync?
    /// Standard Current Time (0x2A2B) before any write. Nil if the device has none or its value was invalid.
    public var standardBefore: LocalDateTime?
    public var standardWrote = false
    public var errors: [String] = []
}

public struct OmronSyncResult: Sendable {
    public var users: [OmronUserRecords]
    public var clock: ClockReport
}

/// Steps of a sync, for a progress checklist.
public enum SyncStep: Sendable, Equatable {
    case connected
    case unlocked
    case paired
    case reading(done: Int, total: Int)
    case clockChecked
}

public enum OmronDeviceSync {
    public typealias StepHandler = @Sendable (SyncStep) -> Void

    /// First-time setup. The device must be in pairing mode. Sets the clocks after pairing.
    /// - Parameter writeOmronClock: false when the model was not detected from the device (only read the clock then:
    ///   writing settings memory of the wrong model could change an unknown setting).
    public static func pair(_ p: BLEPeripheral, model: OmronModel, key: [UInt8], now: LocalDateTime,
                            writeOmronClock: Bool, keyRetryDelay: Duration = .seconds(1),
                            onStep: StepHandler? = nil,
                            onTraffic: CoreBluetoothOmronLink.TrafficHandler? = nil) async throws -> ClockReport {
        _ = try await p.discoverAll()
        onStep?(.connected)
        let link = CoreBluetoothOmronLink(peripheral: p)
        link.setOnTraffic(onTraffic)
        // Enabling RX notify starts OS bonding on a new device; the iOS pairing prompt can show here.
        try await link.enableRXNotifications()
        try await link.enableUnlockNotifications()
        var session = OmronSession(link: link, model: model)
        session.keyProgrammingRetryDelay = keyRetryDelay
        try await session.programKey(key)
        onStep?(.paired)
        let clock = await syncClocks(p, session: session, model: model, now: now, tolerance: 0, writeOmronClock: writeOmronClock)
        onStep?(.clockChecked)
        return clock
    }

    /// Normal read: unlock, read every user's memory, then check both clocks and resync a clock that is more than
    /// `clockTolerance` seconds off. Records are returned even if the clock step fails (see `clock.errors`).
    public static func read(_ p: BLEPeripheral, model: OmronModel, key: [UInt8], now: LocalDateTime,
                            writeOmronClock: Bool, clockTolerance: Int = 60, onStep: StepHandler? = nil,
                            onTraffic: CoreBluetoothOmronLink.TrafficHandler? = nil)
        async throws -> OmronSyncResult {
        _ = try await p.discoverAll()
        onStep?(.connected)
        let link = CoreBluetoothOmronLink(peripheral: p)
        link.setOnTraffic(onTraffic)
        try await link.enableUnlockNotifications()
        let session = OmronSession(link: link, model: model)
        try await session.unlock(key)
        onStep?(.unlocked)
        try await link.enableRXNotifications()
        let users = try await session.readAllRecords { done, total in onStep?(.reading(done: done, total: total)) }
        let clock = await syncClocks(p, session: session, model: model, now: now, tolerance: clockTolerance,
                                     writeOmronClock: writeOmronClock)
        onStep?(.clockChecked)
        return OmronSyncResult(users: users, clock: clock)
    }

    /// Order matters: read the standard clock, then the Omron clock (read + write if needed), then write the standard
    /// clock. On a device where both share one clock, an early write would hide the frozen value.
    /// `tolerance` 0 always writes.
    static func syncClocks(_ p: BLEPeripheral, session: OmronSession, model: OmronModel, now: LocalDateTime,
                           tolerance: Int, writeOmronClock: Bool) async -> ClockReport {
        var report = ClockReport()
        let hasStandard = p.has(characteristic: CurrentTimeService.currentTimeUUID)
        if hasStandard {
            do {
                report.standardBefore = CurrentTimeService.decode(try await p.read(CurrentTimeService.currentTimeUUID))
            } catch {
                report.errors.append("read 0x2A2B: \(error)")
            }
        }
        if model.supportsTimeSync {
            do {
                if writeOmronClock {
                    report.omron = try await session.syncClockIfNeeded(now: now, tolerance: tolerance)
                } else {
                    report.omron = OmronSession.ClockSync(before: try await session.readClock(), wrote: false)
                }
            } catch {
                report.errors.append("Omron clock: \(error)")
            }
        }
        if hasStandard {
            let off = report.standardBefore.map { abs(now.seconds(since: $0)) > tolerance } ?? true
            if tolerance == 0 || off {
                do {
                    try await p.write(CurrentTimeService.currentTimeUUID, CurrentTimeService.encode(now))
                    report.standardWrote = true
                } catch {
                    report.errors.append("write 0x2A2B: \(error)")
                }
            }
        }
        return report
    }
}

// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
// BP Probe: a test app to check the protocol on real devices. Not the product app.
import BPKit
import BPKitBLE
import CoreBluetooth
import SwiftUI

@main
struct ProbeApp: App {
    @State private var model = ProbeModel()
    var body: some Scene {
        WindowGroup {
            ScanView()
                .environment(model)
                // Keep the screen on: pairing and reads need the user at the device, not at the phone.
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        }
    }
}

// MARK: - Model

@MainActor @Observable
final class ProbeModel {
    let central = BLECentral()
    var devices: [UUID: DiscoveredPeripheral] = [:]
    var scanning = false
    var omronOnly = true

    init() {
        logSink.onLine = { [weak self] text in self?.show(text) }
    }
    var showDetails = false
    var listening = false
    /// True while the app waits for the monitor to advertise and accept the connection.
    var waitingForDevice = false
    private var listenTask: Task<Void, Never>?
    var busy = false
    var log: [LogLine] = []
    private var nextLogID = 0
    /// What each device reported in its GATT dump (Device Information), by peripheral ID.
    var deviceInfo: [UUID: String] = ProbeModel.loadMap("deviceInfo")
    /// Every log line is also written here. Pull it with:
    /// xcrun devicectl device copy from --device <id> --domain-type appDataContainer
    ///   --domain-identifier com.dreamteammobile.openbp.probe --source Documents/probe.log --destination probe.log
    /// Read results per device, so one device never shows another device's records.
    var usersByDevice: [UUID: [OmronUserRecords]] = [:]
    /// Model chosen per device (the device does not report its model number). Stored in UserDefaults.
    var modelByDevice: [UUID: String] = ProbeModel.loadMap("modelByDevice")
    /// Devices that this install has paired (programmed our key into).
    var pairedDevices: Set<UUID> = Set(ProbeModel.loadMap("pairedDevices").keys)

    /// The model detected from the name wins. Else the user's choice, else HEM-7600T.
    /// (A stale saved choice must never override detection: it would read and write the wrong memory.)
    func omronModel(for id: UUID) -> OmronModel {
        if let detected = detectedModel(for: id) { return detected }
        return OmronModel.all.first(where: { $0.id == modelByDevice[id] }) ?? .hem7600T
    }

    /// True if the user's saved choice differs from the detected model.
    func modelConflict(for id: UUID) -> Bool {
        guard let detected = detectedModel(for: id), let chosen = modelByDevice[id] else { return false }
        return detected.id != chosen
    }

    func detectedModel(for id: UUID) -> OmronModel? {
        devices[id]?.name.flatMap { OmronModel.detect(advertisedName: $0) }
    }

    /// Paired from this app, or a recognized model.
    func isYours(_ d: DiscoveredPeripheral) -> Bool {
        pairedDevices.contains(d.id) || detectedModel(for: d.id) != nil || modelByDevice[d.id] != nil
    }

    func title(for d: DiscoveredPeripheral) -> String {
        if let m = detectedModel(for: d.id) ?? OmronModel.all.first(where: { $0.id == modelByDevice[d.id] }) {
            return m.displayName
        }
        if let info = deviceInfo[d.id] { return info }
        return d.name ?? "Unnamed device"
    }

    func setModel(_ modelID: String, for id: UUID) {
        modelByDevice[id] = modelID
        Self.saveMap("modelByDevice", modelByDevice)
    }

    private func markPaired(_ id: UUID) {
        pairedDevices.insert(id)
        Self.saveMap("pairedDevices", Dictionary(uniqueKeysWithValues: pairedDevices.map { ($0, "1") }))
    }

    static func loadMap(_ key: String) -> [UUID: String] {
        let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }

    static func saveMap(_ key: String, _ map: [UUID: String]) {
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: map.map { ($0.uuidString, $1) }), forKey: key)
    }
    private var scanTask: Task<Void, Never>?

    /// Stable order: model name, then the device ID from the name, then the iOS identifier.
    /// Not by signal strength: RSSI changes all the time and would make rows jump.
    var sortedDevices: [DiscoveredPeripheral] {
        devices.values
            .filter { !omronOnly || $0.looksLikeBPMonitor || deviceInfo[$0.id] != nil }
            .sorted { a, b in
                let ka = (title(for: a), a.name ?? "~", a.id.uuidString)
                let kb = (title(for: b), b.name ?? "~", b.id.uuidString)
                return ka < kb
            }
    }

    /// Probe only: the key lives in UserDefaults. The product app will use the Keychain.
    var key: [UInt8] {
        if let data = UserDefaults.standard.data(forKey: "omronKey"), data.count == 16 { return [UInt8](data) }
        let new = (0..<16).map { _ in UInt8.random(in: 0...255) }
        UserDefaults.standard.set(Data(new), forKey: "omronKey")
        return new
    }

    func toggleScan() {
        if scanning {
            scanTask?.cancel()
            scanning = false
            return
        }
        scanning = true
        scanTask = Task {
            do { try await central.waitUntilPoweredOn() } catch {
                if !Task.isCancelled {
                    append("Bluetooth: \(error)")
                    scanning = false
                }
                return
            }
            // Stop was tapped while waiting: a newer task owns the scan state now.
            guard !Task.isCancelled else { return }
            for await d in central.scan() { devices[d.id] = d }
        }
    }

    /// One serial sink for every log line (main actor and BLE queue), so the file has the real order.
    nonisolated let logSink = LogSink(file: URL.documentsDirectory.appending(path: "probe.log"))

    func append(_ line: String) {
        logSink.write(line)
    }

    /// Called by the sink on the main queue, in write order.
    func show(_ text: String) {
        log.append(LogLine(id: nextLogID, text: text))
        nextLogID += 1
        if log.count > 2000 { log.removeFirst(log.count - 2000) }
    }

    private func remember(_ id: UUID, info: String) {
        deviceInfo[id] = info
        Self.saveMap("deviceInfo", deviceInfo)
    }

    nonisolated func appendFromQueue(_ line: String) {
        logSink.write(line)
    }

    // MARK: Actions

    func dumpGATT(_ d: DiscoveredPeripheral) async {
        await run("GATT dump", on: d) { p in
            let services = try await p.discoverAll()
            for s in services {
                self.append("service \(s.uuid)")
                for c in s.characteristics { self.append("  char \(c.uuid) [\(c.properties.joined(separator: ","))]") }
            }
            var info: [String] = []
            let fields = [("Manufacturer", "2A29"), ("Model", "2A24"), ("Serial", "2A25"), ("Hardware", "2A27"),
                          ("Firmware", "2A26"), ("Software", "2A28")]
            for (label, uuid) in fields where p.has(characteristic: uuid) {
                guard let v = try? await p.read(uuid) else { continue }
                let text = String(decoding: v, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
                self.append("\(label.uppercased()): \(text)")
                if label == "Manufacturer" || label == "Model" { info.append(text) }
            }
            if !info.isEmpty { self.remember(d.id, info: info.joined(separator: " · ")) }
            self.append("GATT dump done: \(services.count) services")
        }
    }

    func pair(_ d: DiscoveredPeripheral) async {
        let omronModel = self.omronModel(for: d.id)
        await run("Pair \(omronModel.id)", on: d) { p in
            self.append("pairing (iOS pairing dialog may show: accept it)")
            let clock = try await OmronDeviceSync.pair(p, model: omronModel, key: self.key, now: Self.localNow(),
                                                       writeOmronClock: self.detectedModel(for: d.id) != nil,
                                                       onTraffic: self.trafficLogger)
            self.markPaired(d.id)
            self.append("PAIRED. The -P- on the device should change to a square.")
            self.log(clock)
        }
    }

    func readRecords(_ d: DiscoveredPeripheral) async {
        let omronModel = self.omronModel(for: d.id)
        if !pairedDevices.contains(d.id) {
            append("WARNING: this device was not paired from this app. Read will fail until you Pair (-P- mode).")
        }
        await run("Read \(omronModel.id)", on: d) { p in
            self.usersByDevice[d.id] = nil
            let result = try await OmronDeviceSync.read(p, model: omronModel, key: self.key, now: Self.localNow(),
                                                        writeOmronClock: self.detectedModel(for: d.id) != nil,
                                                        clockTolerance: Self.clockTolerance, onTraffic: self.trafficLogger)
            self.usersByDevice[d.id] = result.users
            for u in result.users {
                self.append("user \(u.user): \(u.records.count) records, \(u.rejected.count) rejected")
                for r in u.rejected { self.append("  rejected \(r.hex)") }
                self.append("  raw \(u.raw.hex)")
            }
            self.log(result.clock)
        }
    }

    private func log(_ clock: ClockReport) {
        if let o = clock.omron {
            let before = o.before?.description ?? "invalid / not set"
            append(o.wrote ? "clock (Omron): was \(before) → set" : "clock (Omron): \(before), not written")
        }
        if let s = clock.standardBefore {
            append("clock (0x2A2B): was \(s)" + (clock.standardWrote ? " → set" : ", OK"))
        } else if clock.standardWrote {
            append("clock (0x2A2B): was invalid → set")
        }
        for e in clock.errors { append("clock ERROR: \(e)") }
    }

    private var trafficLogger: CoreBluetoothOmronLink.TrafficHandler {
        { [weak self] dir, ch, bytes in self?.appendFromQueue("\(dir.rawValue) \(ch) \(bytes.hex)") }
    }

    /// Starts listening, or stops a running listen.
    func toggleListenBLS(_ d: DiscoveredPeripheral) {
        if listening {
            listenTask?.cancel()
            return
        }
        listenTask = Task { await listenBLS(d) }
    }

    private func listenBLS(_ d: DiscoveredPeripheral) async {
        listening = true
        defer { listening = false }
        await run("Listen standard BLS 0x2A35 (until Stop)", on: d) { p in
            _ = try await p.discoverAll()
            p.setOnNotify { uuid, bytes in
                guard uuid == CBUUID(string: StandardBLS.measurementUUID) else { return }
                guard let m = try? StandardBLS.decodeMeasurement(bytes) else {
                    self.appendFromQueue("2A35 \(bytes.hex) → decode failed")
                    return
                }
                let pulse = m.pulse.map(String.init) ?? "-"
                self.appendFromQueue("2A35 \(bytes.hex) → \(m.systolic)/\(m.diastolic) pulse \(pulse) at \(m.timestamp?.description ?? "-")")
            }
            // Check the device clock first, so new readings get a real time.
            await self.syncStandardClock(p)
            try await p.setNotify(StandardBLS.measurementUUID, true)
            self.append("indications on; take a measurement or press the transfer button (⇌). Tap Stop to end.")
            // Runs until Stop (task cancel) or until the device disconnects.
            while !Task.isCancelled, p.cb.state == .connected {
                try? await Task.sleep(for: .milliseconds(500))
            }
            self.append(Task.isCancelled ? "stopped by user" : "device disconnected")
        }
    }

    func readClock(_ d: DiscoveredPeripheral) async {
        let omronModel = self.omronModel(for: d.id)
        await run("Read clock \(omronModel.id)", on: d) { p in
            _ = try await p.discoverAll()
            let (_, session) = try await self.unlockedSession(p, model: omronModel)
            let clock = try await session.readClock()
            self.append("device clock: \(clock?.description ?? "invalid / not set"), phone: \(Self.localNow())")
        }
    }

    /// Resync the clock when it is invalid or more than this many seconds off.
    static let clockTolerance = 60

    /// Omron clock: check and resync if needed. Never throws: a clock problem must not fail pairing or reading.
    func syncOmronClock(_ session: OmronSession, model omronModel: OmronModel, deviceID: UUID, force: Bool = false) async {
        // Writing settings memory of the wrong model could change an unknown setting: only for a detected model.
        guard detectedModel(for: deviceID)?.id == omronModel.id else {
            append("clock: model \(omronModel.id) was not detected from the device name, clock write skipped")
            return
        }
        guard omronModel.supportsTimeSync else {
            append("clock: \(omronModel.id) has no known clock area, skipped")
            return
        }
        let now = Self.localNow()
        do {
            let r = try await session.syncClockIfNeeded(now: now, tolerance: force ? -1 : Self.clockTolerance)
            let before = r.before?.description ?? "invalid / not set"
            append(r.wrote ? "clock: was \(before) → set to \(now)" : "clock: OK (\(before))")
        } catch {
            append("clock: sync failed: \(error)")
        }
    }

    /// Standard Current Time Service (0x2A2B): check and resync if needed. Never throws.
    func syncStandardClock(_ p: BLEPeripheral, force: Bool = false) async {
        guard p.has(characteristic: CurrentTimeService.currentTimeUUID) else { return }
        let now = Self.localNow()
        do {
            let before = CurrentTimeService.decode(try await p.read(CurrentTimeService.currentTimeUUID))
            if !force, let before, abs(now.seconds(since: before)) <= Self.clockTolerance {
                append("clock (0x2A2B): OK (\(before))")
                return
            }
            try await p.write(CurrentTimeService.currentTimeUUID, CurrentTimeService.encode(now))
            append("clock (0x2A2B): was \(before?.description ?? "invalid / not set") → set to \(now)")
        } catch {
            append("clock (0x2A2B): sync failed: \(error)")
        }
    }

    func setClock(_ d: DiscoveredPeripheral) async {
        let omronModel = self.omronModel(for: d.id)
        await run("Set clock \(omronModel.id)", on: d) { p in
            _ = try await p.discoverAll()
            await self.syncStandardClock(p, force: true)
            let (_, session) = try await self.unlockedSession(p, model: omronModel)
            await self.syncOmronClock(session, model: omronModel, deviceID: d.id, force: true)
        }
    }

    static func localNow() -> LocalDateTime {
        // The device stores Gregorian wall time. The phone may use another calendar (Buddhist year 2569, ...).
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let c = gregorian.dateComponents([.year, .month, .day, .hour, .minute, .second], from: .now)
        return LocalDateTime(year: c.year!, month: c.month!, day: c.day!, hour: c.hour!, minute: c.minute!, second: c.second!)
    }

    /// Normal connection: unlock with our key, then enable the RX channels. Call after `discoverAll`.
    private func unlockedSession(_ p: BLEPeripheral, model omronModel: OmronModel) async throws
        -> (CoreBluetoothOmronLink, OmronSession) {
        let link = makeLink(p)
        try await link.enableUnlockNotifications()
        let session = OmronSession(link: link, model: omronModel)
        try await session.unlock(key)
        append("unlocked")
        try await link.enableRXNotifications()
        return (link, session)
    }

    private func makeLink(_ p: BLEPeripheral) -> CoreBluetoothOmronLink {
        let link = CoreBluetoothOmronLink(peripheral: p)
        link.setOnTraffic { [weak self] dir, ch, bytes in self?.appendFromQueue("\(dir.rawValue) \(ch) \(bytes.hex)") }
        return link
    }

    private func run(_ title: String, on d: DiscoveredPeripheral,
                     _ body: @escaping (BLEPeripheral) async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        scanTask?.cancel()
        scanning = false
        append("== \(title) on \(d.name ?? "?") \(d.id.uuidString.prefix(8)) rssi \(d.rssi)"
               + (d.manufacturerID.map { String(format: " mfr 0x%04X", $0) } ?? "") + " services \(d.serviceUUIDs)")
        do {
            append("waiting up to 60 s for the device: short-press its transfer button (⇌) now")
            // CoreBluetooth connects as soon as the device advertises, so a long timeout lets the user wake it after the tap.
            waitingForDevice = true
            let p: BLEPeripheral
            do {
                p = try await central.connect(d.peripheral, timeout: 60)
                waitingForDevice = false
            } catch {
                waitingForDevice = false
                throw error
            }
            append("connected")
            do { try await body(p) } catch {
                append("ERROR \(error)")
                logHints(for: error)
            }
            await central.disconnect(p)
            append("disconnected")
        } catch {
            append("ERROR connect: \(error)")
            logHints(for: error, duringConnect: true)
        }
    }

    private func logHints(for error: Error, duringConnect: Bool = false) {
        let text = "\(error)"
        if duringConnect, text.contains("Timeout") {
            append("HINT: the device did not accept a connection. Is it on and showing the Bluetooth symbol? "
                   + "An unpaired device accepts connections only in -P- mode.")
        }
        if text.localizedCaseInsensitiveContains("removed pairing") {
            append("HINT: iOS still has an old bond. Settings → Bluetooth → this device → Forget, then pair again (-P-).")
        }
    }
}

/// Stamps each line when it is written (milliseconds), appends it to the file and shows it, all in one serial order.
final class LogSink: @unchecked Sendable {
    private let queue = DispatchQueue(label: "openbp.log")
    private let file: URL
    /// Set once at start-up, before any write.
    var onLine: (@MainActor (String) -> Void)?

    init(file: URL) { self.file = file }

    func write(_ line: String) {
        let text = Date.now.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3))) + " " + line
        queue.async {
            let data = Data((text + "\n").utf8)
            if let handle = try? FileHandle(forWritingTo: self.file) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: self.file)
            }
            let onLine = self.onLine
            DispatchQueue.main.async { MainActor.assumeIsolated { onLine?(text) } }
        }
    }
}

struct LogLine: Identifiable {
    let id: Int
    let text: String
}

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

// MARK: - Views

struct ScanView: View {
    @Environment(ProbeModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let devices = model.sortedDevices
        let yours = devices.filter { model.isYours($0) }
        let others = devices.filter { !model.isYours($0) }
        NavigationStack {
            List {
                Section {
                    PressButtonHint(text: "Short-press the transfer button (⇌) on your monitor. It shows up here for about a minute.")
                    Label("First time only: hold the transfer button (⇌) for more than 2 seconds until the symbol flashes (or P blinks), then open the monitor and tap Pair.",
                          systemImage: "link")
                        .font(.subheadline)
                }
                if !yours.isEmpty {
                    Section("Your monitors") { ForEach(yours) { DeviceRow(device: $0) } }
                }
                if !others.isEmpty {
                    Section("Other monitors") { ForEach(others) { DeviceRow(device: $0) } }
                }
                Section {
                    Toggle("Blood pressure monitors only", isOn: $model.omronOnly)
                    Toggle("Show technical details", isOn: $model.showDetails)
                }
            }
            .overlay {
                if devices.isEmpty {
                    ContentUnavailableView(model.scanning ? "Looking for monitors…" : "Not scanning",
                                           systemImage: "antenna.radiowaves.left.and.right",
                                           description: Text(model.scanning
                                                             ? "Short-press the transfer button (⇌) on your monitor."
                                                             : "Tap Scan to look for your monitor."))
                }
            }
            .navigationTitle("BP Probe")
            .navigationDestination(for: UUID.self) { id in
                if let d = model.devices[id] { DeviceView(device: d) }
            }
            .toolbar {
                Button(model.scanning ? "Stop" : "Scan") { model.toggleScan() }
            }
            .onAppear { if !model.scanning { model.toggleScan() } }
        }
    }
}

struct DeviceRow: View {
    @Environment(ProbeModel.self) private var model
    let device: DiscoveredPeripheral

    var body: some View {
        NavigationLink(value: device.id) {
            HStack(spacing: 12) {
                Group {
                    if let m = model.detectedModel(for: device.id) {
                        MonitorTypeIcon(isWrist: m.isWrist, size: 32)
                    } else {
                        Image(systemName: "heart.text.square.fill").font(.title2)
                    }
                }
                .foregroundStyle(model.isYours(device) ? Color.primary : Color.secondary)
                .fixedSize()
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title(for: device)).font(.headline)
                    // One line when it fits, else one item per line (large text sizes).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { badges }
                        VStack(alignment: .leading, spacing: 2) { badges }
                    }
                    if model.showDetails {
                        Text(details).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                SignalBars(rssi: device.rssi)
            }
        }
    }

    @ViewBuilder private var badges: some View {
        if let m = model.detectedModel(for: device.id) {
            Text(m.isWrist ? "Wrist" : "Upper arm").font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
        if model.pairedDevices.contains(device.id) {
            Badge(text: "Paired", systemImage: "checkmark.circle.fill", color: .green)
        }
        if device.serviceUUIDs.contains(where: { $0.uppercased() == StandardBLS.serviceUUID }) {
            Badge(text: "Standard BP", systemImage: "checkmark.seal", color: .blue)
        }
    }

    private var details: String {
        var parts = [device.name ?? "no name", "RSSI \(device.rssi)"]
        if let m = device.manufacturerID { parts.append(String(format: "mfr 0x%04X", m)) }
        if let code = device.name.flatMap({ OmronModel.modelCode(advertisedName: $0) }) { parts.append("code \(code)") }
        parts += device.serviceUUIDs
        return parts.joined(separator: " · ")
    }
}

/// Monitor type icon. Upper arm: Apple's blood pressure cuff symbol. Wrist: Apple's hand symbol with a
/// monitor (screen + button) on the wrist (SF Symbols has no wrist-monitor symbol). Both scale with Dynamic Type.
struct MonitorTypeIcon: View {
    let isWrist: Bool
    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 32

    init(isWrist: Bool, size: CGFloat = 32) {
        self.isWrist = isWrist
        _size = ScaledMetric(wrappedValue: size, relativeTo: .title2)
    }

    var body: some View {
        Group {
            if isWrist {
                WristMonitorGlyph(size: size)
            } else {
                // The cuff symbol is wider than tall: fit it inside the square so it never pushes the row.
                Image(systemName: armSymbol).resizable().scaledToFit().padding(size * 0.06)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(isWrist ? "Wrist monitor" : "Upper-arm monitor")
    }

    private var armSymbol: String {
        if #available(iOS 26, *) { return "blood.pressure.cuff.fill" }
        return "heart.text.square.fill"
    }
}

struct WristMonitorGlyph: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Image(systemName: "hand.raised").font(.system(size: size * 0.66)).offset(y: -size * 0.13)
            RoundedRectangle(cornerRadius: size * 0.09)
                .fill(.background)
                .overlay(RoundedRectangle(cornerRadius: size * 0.09).stroke(lineWidth: size * 0.06))
                .frame(width: size * 0.56, height: size * 0.36)
                .overlay(VStack(spacing: size * 0.03) {
                    RoundedRectangle(cornerRadius: size * 0.02).frame(width: size * 0.3, height: size * 0.1)
                    Circle().frame(width: size * 0.07)
                })
                .offset(y: size * 0.3)
        }
    }
}

/// The transfer button as printed on Omron monitors: a rounded square with two opposite harpoons (⇌).
struct TransferIcon: View {
    var size: CGFloat = 18
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28)
                .stroke(lineWidth: max(1.2, size / 14))
            Harpoons()
                .stroke(style: StrokeStyle(lineWidth: max(1.2, size / 16), lineCap: .round, lineJoin: .round))
                .padding(size * 0.22)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Transfer button")
    }
}

/// Top: harpoon to the right, barb up. Bottom: harpoon to the left, barb down.
struct Harpoons: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var p = Path()
        p.move(to: pt(0, 0.34)); p.addLine(to: pt(1, 0.34)); p.addLine(to: pt(0.7, 0.06))
        p.move(to: pt(1, 0.66)); p.addLine(to: pt(0, 0.66)); p.addLine(to: pt(0.3, 0.94))
        return p
    }
}

/// "Press [⇌] on the monitor" card.
struct PressButtonHint: View {
    let text: String
    var body: some View {
        HStack(spacing: 12) {
            TransferIcon(size: 26)
                .frame(width: 28, height: 28)
                .foregroundStyle(.white)
                .padding(10)
                .background(Circle().fill(Color.blue))
            Text(text).font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}

struct Badge: View {
    let text: String
    let systemImage: String
    let color: Color
    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .labelStyle(.titleAndIcon)
    }
}

/// 0–4 bars from RSSI.
struct SignalBars: View {
    let rssi: Int
    var bars: Int {
        switch rssi {
        case (-55)...: 4
        case (-67)...: 3
        case (-80)...: 2
        default: 1
        }
    }
    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i <= bars ? Color.primary : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: CGFloat(4 + i * 3))
            }
        }
        .accessibilityLabel("Signal \(bars) of 4")
    }
}

struct DeviceView: View {
    @Environment(ProbeModel.self) private var model
    let device: DiscoveredPeripheral

    var body: some View {
        let modelSelection = Binding(
            get: { model.omronModel(for: device.id).id },
            set: { model.setModel($0, for: device.id) })
        List {
            if model.waitingForDevice {
                Section {
                    PressButtonHint(text: "Short-press the transfer button (⇌) on the monitor now. Waiting up to 60 s…")
                }
            }
            Section {
                // Fixed while an action runs; each action also keeps the model it started with.
                Picker("Model", selection: modelSelection) {
                    ForEach(OmronModel.all, id: \.id) { m in
                        Text("\(m.id) (\(m.marketingNames.joined(separator: ", ")))").tag(m.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .disabled(model.busy || model.detectedModel(for: device.id) != nil)
            } header: {
                Text("Omron model")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let detected = model.detectedModel(for: device.id) {
                        Text("Detected from the device: \(detected.displayName).")
                    }
                    if model.modelConflict(for: device.id) {
                        Text("Your saved choice differs from the detected model. The detected model is used.")
                            .foregroundStyle(.orange)
                    }
                    Text(model.pairedDevices.contains(device.id) ? "Paired from this app." : "Not paired from this app yet: do step 2 first.")
                }
            }
            Section("Actions") {
                Button("1. GATT dump") { Task { await model.dumpGATT(device) } }
                Button("2. Pair (hold ⇌ until the symbol flashes / P blinks)") { Task { await model.pair(device) } }
                Button("3. Read all records (also sets the clock)") { Task { await model.readRecords(device) } }
                Button("Read clock") { Task { await model.readClock(device) } }
                Button("Set clock to phone time") { Task { await model.setClock(device) } }
            }
            .disabled(model.busy)
            if device.serviceUUIDs.contains(where: { $0.uppercased() == StandardBLS.serviceUUID }) || model.listening {
            Section {
                Button(model.listening ? "Stop listening" : "Listen standard BLS (0x2A35)") {
                    model.toggleListenBLS(device)
                }
                .disabled(model.busy && !model.listening)
            } footer: {
                Text("Vendor-neutral: works with any monitor that has the standard Blood Pressure Service.")
            }
            }
            if let last = model.log.last {
                Section("Latest") { Text(last.text).font(.caption.monospaced()) }
            }
            ForEach(model.usersByDevice[device.id] ?? [], id: \.user) { u in
                Section("User \(u.user): \(u.records.count) records") {
                    ForEach(Array(u.records.reversed().enumerated()), id: \.offset) { _, r in
                        HStack {
                            Text("\(r.systolic)/\(r.diastolic)").font(.headline.monospacedDigit())
                            Text("♥ \(r.pulse)").monospacedDigit()
                            if r.irregularHeartbeat { Text("IHB").foregroundStyle(.orange) }
                            if r.bodyMovement { Text("MOV").foregroundStyle(.orange) }
                            Spacer()
                            Text(r.timestamp.description).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                // Newest first, so new output is always at the top of the log.
                ForEach(model.log.suffix(400).reversed()) { line in
                    Text(line.text).font(.caption2.monospaced()).textSelection(.enabled)
                }
            } header: {
                HStack {
                    Text("Log")
                    Spacer()
                    ShareLink(item: model.log.map(\.text).joined(separator: "\n")) { Image(systemName: "square.and.arrow.up") }
                    Button("Clear") { model.log = [] }
                }
            }
        }
        .navigationTitle(model.title(for: device))
        .overlay(alignment: .top) { if model.busy { ProgressView().padding() } }
    }
}

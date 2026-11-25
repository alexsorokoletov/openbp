// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import BPKitBLE
import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class AppModel {
    enum ReadState: Equatable {
        case idle
        case waiting(String)
        case reading
        case done(newReadings: Int)
        case failed(String)
    }

    enum SetupState: Equatable {
        case instructions
        case searching
        case pairing(String)
        case chooseUser
        case finished
        case failed(String)
    }

    let container: ModelContainer
    let isDemo: Bool
    private let central: BLECentral?
    private let health = HealthWriter()
    let logSink = LogSink(file: LogSink.defaultFile())

    var readState: ReadState = .idle
    var setupState: SetupState = .instructions
    var healthEnabled: Bool
    var logLines: [String] = []
    private var readTask: Task<Void, Never>?
    private var readGeneration = 0
    private var setupGeneration = 0
    private var scanTask: Task<Void, Never>?
    private var setupTask: Task<Void, Never>?
    /// Monitor found during setup, waiting for the user button choice.
    private var pendingMonitor: Monitor?

    /// Resync the monitor clock when it is more than this many seconds off.
    static let clockTolerance = 60
    private static let healthEnabledKey = "healthEnabled"
    private static let healthEnabledAtKey = "healthEnabledAt"

    init(demo: Bool) {
        isDemo = demo
        let schema = Schema([Monitor.self, StoredReading.self, SessionDecision.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: demo)
        // swiftlint:disable:next force_try
        container = try! ModelContainer(for: schema, configurations: config)
        central = demo ? nil : BLECentral()
        // Demo: Health looks on (review cards visible) but nothing is written and real settings are untouched.
        healthEnabled = demo || UserDefaults.standard.bool(forKey: Self.healthEnabledKey)
        logSink.onLine = { [weak self] line in
            guard let self else { return }
            logLines.append(line)
            if logLines.count > 500 { logLines.removeFirst(logLines.count - 500) }
        }
        if demo { Demo.seed(container.mainContext) }
        log("app start, demo: \(demo)")
    }

    var context: ModelContext { container.mainContext }

    func log(_ line: String) { logSink.write(line) }

    var monitors: [Monitor] { (try? context.fetch(FetchDescriptor<Monitor>(sortBy: [SortDescriptor(\.pairedAt)]))) ?? [] }

    /// Which user button belongs to this phone's owner, per monitor.
    var ownerUserByDevice: [String: Int] {
        Dictionary(uniqueKeysWithValues: monitors.map { ($0.deviceID, $0.ownerUser) })
    }

    /// The owner's readings with a trusted date, newest first.
    func datedReadings(limit: Int? = nil) -> [StoredReading] {
        let owners = ownerUserByDevice
        var descriptor = FetchDescriptor<StoredReading>(predicate: #Predicate { $0.isDated },
                                                        sortBy: [SortDescriptor(\.measuredAt, order: .reverse)])
        descriptor.fetchLimit = limit.map { $0 * 3 }
        let all = (try? context.fetch(descriptor)) ?? []
        let mine = all.filter { owners[$0.deviceID] == $0.user && $0.measuredAt != nil }
        return limit.map { Array(mine.prefix($0)) } ?? mine
    }

    func undatedReadings() -> [StoredReading] {
        let owners = ownerUserByDevice
        let all = (try? context.fetch(FetchDescriptor<StoredReading>(predicate: #Predicate { !$0.isDated },
                                                                    sortBy: [SortDescriptor(\.slot)]))) ?? []
        return all.filter { owners[$0.deviceID] == $0.user }
    }

    func otherUserReadings() -> [StoredReading] {
        let owners = ownerUserByDevice
        let all = (try? context.fetch(FetchDescriptor<StoredReading>())) ?? []
        return all.filter { owners[$0.deviceID] != $0.user }
    }

    // MARK: - Progress checklist

    struct ProgressStep: Identifiable, Equatable {
        enum State: Equatable { case pending, active, done, failed }
        let id: String
        var title: String
        var detail: String?
        var state: State
    }

    struct ReadSummary: Equatable {
        var copied: Int
        var newDated: Int
        var newUndated: Int
        var newOther: Int
        var clock: String?
    }

    var steps: [ProgressStep] = []
    var readSummary: ReadSummary?
    /// The monitor the current or last read is for (the sheet shows this one).
    var activeMonitorID: String?
    /// Set when the app started a read by itself, so Home can show its sheet.
    var autoReadMonitorID: String?
    private var episodes = AdvertisingEpisodes(quietGap: 60)
    /// Monitors that woke up while the app was busy: read as soon as it is free (their adverts keep coming).
    private var pendingWake: Set<String> = []

    private func resetSteps(_ items: [(String, String)]) {
        steps = items.map { ProgressStep(id: $0.0, title: $0.1, detail: nil, state: .pending) }
    }

    private func appendSteps(_ items: [(String, String)]) {
        steps += items.map { ProgressStep(id: $0.0, title: $0.1, detail: nil, state: .pending) }
    }

    private func mark(_ id: String, _ state: ProgressStep.State, title: String? = nil, detail: String? = nil) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[i].state = state
        if let title { steps[i].title = title }
        if let detail { steps[i].detail = detail }
    }

    private func failActiveStep() {
        if let i = steps.firstIndex(where: { $0.state == .active }) { steps[i].state = .failed }
    }

    private static let readStepTitles = [("find", "Looking for your monitor"), ("connect", "Connecting securely"),
                                         ("memory", "Reading the monitor's memory"), ("readclock", "Checking the monitor's clock"),
                                         ("save", "Saving new readings")]

    private func clockText(_ report: ClockReport) -> String {
        let now = Date.now.formatted(.dateTime.hour().minute())
        if report.omron?.wrote == true || report.standardWrote { return "Set to \(now)" }
        // Some monitors refuse the standard clock write (BP7000) while their Omron clock works: that is fine.
        if report.omron != nil { return "The clock is right" }
        if !report.errors.isEmpty { return "Could not check" }
        return "The clock is right"
    }

    // MARK: - Get readings

    func getReadings(from monitor: Monitor, automatic: Bool = false, afterSetup: Bool = false) {
        // A running automatic read is not interrupted by another automatic one.
        if automatic && readTask != nil { return }
        activeMonitorID = monitor.deviceID
        if automatic { autoReadMonitorID = monitor.deviceID }
        readGeneration += 1
        let generation = readGeneration
        let previous = readTask
        readTask = Task {
            // Reads never overlap: the previous one (cancelled or not) finishes and disconnects first.
            previous?.cancel()
            await previous?.value
            await read(monitor, automatic: automatic, afterSetup: afterSetup)
            if readGeneration == generation { readTask = nil }
        }
    }

    /// Stops the read. The handle stays until the task has finished its cleanup (disconnect), so the next read waits.
    func cancelRead() {
        readTask?.cancel()
        readState = .idle
        autoReadMonitorID = nil
    }

    private func read(_ monitor: Monitor, automatic: Bool, afterSetup: Bool) async {
        readSummary = nil
        if afterSetup {
            appendSteps(Array(Self.readStepTitles.dropFirst(2)))
        } else {
            resetSteps(Self.readStepTitles)
        }
        if isDemo {
            readState = .reading
            for id in ["find", "connect", "memory", "readclock", "save"] where steps.contains(where: { $0.id == id }) {
                mark(id, .active)
                try? await Task.sleep(for: .milliseconds(500))
                mark(id, .done, detail: id == "memory" ? "100 of 100" : id == "readclock" ? "The clock is right" : nil)
            }
            readSummary = ReadSummary(copied: 100, newDated: 0, newUndated: 0, newOther: 0, clock: "The clock is right")
            readState = .done(newReadings: 0)
            return
        }
        guard let central, let model = monitor.model else { return }
        readState = automatic ? .reading : .waiting(monitor.displayName)
        log("== read \(monitor.modelID) \(monitor.deviceID) automatic: \(automatic)")
        do {
            mark("find", .active)
            try await central.waitUntilPoweredOn()
            guard let peripheral = central.knownPeripheral(monitor.peripheralID) else {
                failActiveStep()
                readState = .failed("Your iPhone forgot this monitor. Remove it and set it up again.")
                return
            }
            let p = try await central.connect(peripheral, timeout: 60)
            mark("find", .done, title: "Found your monitor")
            mark("connect", .active)
            readState = .reading
            let now = LocalDateTime.now()
            let result: OmronSyncResult
            do {
                result = try await OmronDeviceSync.read(p, model: model, key: PairingKey.load(), now: now,
                                                        writeOmronClock: OmronModel.detect(advertisedName: monitor.deviceID) != nil,
                                                        clockTolerance: Self.clockTolerance, onStep: stepHandler, onTraffic: trafficLogger)
            } catch {
                await disconnectEvenIfCancelled(p)
                throw error
            }
            // Awaited here (not a detached cleanup): the next read must not find this link still open.
            await disconnectEvenIfCancelled(p)
            try Task.checkCancellation()
            await Task.yield()
            mark("memory", .done)
            mark("readclock", .done, detail: clockText(result.clock))
            for e in result.clock.errors { log("clock error: \(e)") }
            mark("save", .active)
            let added = store(result.users, from: monitor, now: now)
            monitor.lastReadAt = .now
            episodes.handled(monitor.deviceID, at: .now)
            try? context.save()
            let mine = added.filter { $0.user == monitor.ownerUser }
            let summary = ReadSummary(copied: result.users.reduce(0) { $0 + $1.entries.count },
                                      newDated: mine.filter(\.isDated).count,
                                      newUndated: mine.filter { !$0.isDated }.count,
                                      newOther: added.count - mine.count, clock: clockText(result.clock))
            mark("save", .done, detail: summary.newDated == 0 ? "No new readings" : "\(summary.newDated) new")
            readSummary = summary
            log("read done: copied \(summary.copied), new dated \(summary.newDated), undated \(summary.newUndated), other \(summary.newOther)")
            readState = .done(newReadings: summary.newDated)
        } catch is CancellationError {
            readState = .idle
        } catch BLEError.timeout {
            failActiveStep()
            readState = .failed("We couldn't find your monitor. This is common.\nPress ⇌ on the monitor again, then tap Try Again.")
        } catch {
            failActiveStep()
            log("read error: \(error)")
            readState = .failed("Something went wrong while copying your readings. Please try again.")
        }
    }

    private var stepHandler: OmronDeviceSync.StepHandler {
        { [weak self] step in Task { @MainActor in self?.apply(step) } }
    }

    /// A cancelled task would end the disconnect wait at once. A new task is not cancelled, so this really waits
    /// until CoreBluetooth reports the disconnect (or its timeout).
    private func disconnectEvenIfCancelled(_ p: BLEPeripheral) async {
        guard let central else { return }
        await Task { await central.disconnect(p) }.value
    }

    private func apply(_ step: SyncStep) {
        switch step {
        case .connected:
            break
        case .unlocked:
            mark("connect", .done, title: "Connected securely")
            mark("memory", .active)
        case .paired:
            mark("pair", .done, title: "Paired")
            mark("clock", .active)
        case .reading(let done, let total):
            mark("memory", .active, detail: "\(done) of \(total)")
            if done == total { mark("readclock", .active) }
        case .clockChecked:
            break
        }
    }

    /// Classifies and stores new readings (sticky dating, duplicates skipped). Returns the new ones.
    private func store(_ users: [OmronUserRecords], from monitor: Monitor, now: LocalDateTime) -> [StoredReading] {
        let deviceID = monitor.deviceID
        let existing = (try? context.fetch(FetchDescriptor<StoredReading>(predicate: #Predicate { $0.deviceID == deviceID }))) ?? []
        let incoming = users.flatMap { u in u.entries.map { Reading(omron: $0, deviceID: deviceID, user: u.user) } }
        let fresh = ReadingStoreLogic.merge(existing: existing.map(\.reading), incoming: incoming).added
        let classified = DatingRule.classifyNew(fresh, known: existing.map(\.dated), frozenClock: monitor.frozenClock, now: now)
        let rows = classified.map { StoredReading($0, zone: .current, addedAt: .now) }
        rows.forEach(context.insert)
        return rows
    }

    // MARK: - Automatic read

    /// While the app is open, read a known monitor when it wakes up (advertises after being silent for a minute:
    /// after a measurement or a ⇌ press). A monitor that keeps advertising is read only once.
    func startWatching() {
        guard !isDemo, scanTask == nil, setupTask == nil, let central else { return }
        scanTask = Task {
            // Ends when the scan ends (another scan took over, Bluetooth off): allow a restart.
            defer { scanTask = nil }
            do { try await central.waitUntilPoweredOn() } catch { return }
            for await found in central.scan(allowDuplicates: true) {
                guard let name = found.name, let monitor = monitors.first(where: { $0.deviceID == name }) else { continue }
                let wokeUp = episodes.seen(name, at: .now)
                guard wokeUp || pendingWake.contains(name) else { continue }
                if readTask != nil || setupTask != nil || setupSheetOpen {
                    pendingWake.insert(name)
                    continue
                }
                pendingWake.remove(name)
                if let last = monitor.lastReadAt, Date.now.timeIntervalSince(last) < 60 { continue }
                getReadings(from: monitor, automatic: true)
            }
        }
    }

    func stopWatching() {
        scanTask?.cancel()
        scanTask = nil
    }

    // MARK: - Setup

    /// While the setup sheet is open, no automatic read starts (it would open a second sheet).
    var setupSheetOpen = false
    /// The setup sheet is presented from the root view, so it stays open when Welcome is replaced by Home.
    var setupPresented = false

    func startSetup() {
        setupState = .instructions
        pendingMonitor = nil
        steps = []
        readSummary = nil
    }

    /// The user says the symbol is flashing: find the monitor in pairing mode and pair.
    func pairNow() {
        stopWatching() // one scanner: setup needs it
        setupGeneration += 1
        let generation = setupGeneration
        let previous = setupTask
        setupTask = Task {
            // Setups never overlap: a cancelled one finishes (and stops touching the screen state) first.
            previous?.cancel()
            await previous?.value
            await pair()
            if setupGeneration == generation {
                setupTask = nil
                startWatching()
            }
        }
    }

    private func pair() async {
        resetSteps([("find", "Looking for your monitor"), ("connect", "Connecting"), ("pair", "Pairing"),
                    ("clock", "Setting the monitor's clock")])
        if isDemo {
            for id in ["find", "connect", "pair", "clock"] {
                mark(id, .active)
                try? await Task.sleep(for: .milliseconds(500))
                mark(id, .done)
            }
            setupState = .finished
            return
        }
        guard let central else { return }
        setupState = .searching
        log("== setup")
        do {
            mark("find", .active)
            try await central.waitUntilPoweredOn()
            let known = Set(monitors.map(\.deviceID))
            // The first new monitor in pairing mode, or nil after 45 s even if nothing advertises.
            let candidate: DiscoveredPeripheral? = await withTaskGroup(of: DiscoveredPeripheral?.self) { group in
                group.addTask {
                    for await found in central.scan() {
                        guard let name = found.name, OmronModel.detect(advertisedName: name) != nil,
                              !known.contains(name) else { continue }
                        return found
                    }
                    return nil
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(45))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            guard let candidate, let name = candidate.name, let model = OmronModel.detect(advertisedName: name) else {
                failActiveStep()
                setupState = .failed("We couldn't find a monitor in pairing mode. Hold ⇌ again until the symbol flashes.")
                return
            }
            mark("find", .done, title: "Found \(model.displayName)")
            mark("connect", .active)
            setupState = .pairing(model.displayName)
            let p = try await central.connect(candidate.peripheral, timeout: 30)
            mark("connect", .done, title: "Connected")
            mark("pair", .active)
            let now = LocalDateTime.now()
            let clock: ClockReport
            do {
                clock = try await OmronDeviceSync.pair(p, model: model, key: PairingKey.load(), now: now,
                                                       writeOmronClock: true, onStep: stepHandler, onTraffic: trafficLogger)
            } catch {
                await disconnectEvenIfCancelled(p)
                throw error
            }
            // Fully disconnected before the read that follows reconnects (no race with a late disconnect).
            await disconnectEvenIfCancelled(p)
            // Cancel during the clock step or the disconnect: do not add the monitor.
            try Task.checkCancellation()
            await Task.yield()
            mark("pair", .done, title: "Paired")
            mark("clock", .done, title: "Set the monitor's clock", detail: clockText(clock))
            episodes.handled(name, at: .now)
            let monitor = Monitor(deviceID: name, peripheralID: candidate.id, modelID: model.id, ownerUser: 1, pairedAt: .now)
            // Keep the clock value the device had before we set it: readings stamped with it are undated.
            if let before = clock.omron?.before ?? clock.standardBefore, abs(now.seconds(since: before)) > Self.clockTolerance {
                monitor.frozenClock = before
            }
            for e in clock.errors { log("clock error: \(e)") }
            log("paired \(model.id) \(name), clock before: \(clock.omron?.before?.description ?? "invalid")")
            pendingMonitor = monitor
            if model.userStartAddresses.count > 1 {
                setupState = .chooseUser
            } else {
                finishSetup(user: 1)
            }
        } catch is CancellationError {
            // Cancelled: leave the screen state to the user's next action (a new setup may already be showing).
        } catch {
            if Task.isCancelled { return }
            failActiveStep()
            log("setup error: \(error)")
            setupState = .failed("Pairing did not finish. No problem: hold ⇌ again until the symbol flashes, then tap Try Again.")
        }
    }

    /// Saves the monitor and copies its readings right away, inside the setup screen.
    func finishSetup(user: Int) {
        guard let monitor = pendingMonitor else { return }
        monitor.ownerUser = user
        context.insert(monitor)
        try? context.save()
        pendingMonitor = nil
        setupState = .finished
        getReadings(from: monitor, afterSetup: true)
    }

    /// Stops setup. The handle stays until the task has cleaned up, so a new setup waits for it.
    func cancelSetup() {
        setupTask?.cancel()
        setupState = .instructions
        let task = setupTask
        Task {
            await task?.value
            if setupTask == nil || setupTask == task {
                setupTask = nil
                startWatching()
            }
        }
    }

    func forget(_ monitor: Monitor) {
        let deviceID = monitor.deviceID
        // Readings saved to Apple Health by hand keep their sync version: after setting the monitor up again,
        // a changed date must still replace the old Health entry.
        try? context.delete(model: StoredReading.self, where: #Predicate {
            $0.deviceID == deviceID && !$0.savedToHealth && $0.manualHealthVersion == 0
        })
        context.delete(monitor)
        try? context.save()
    }

    // MARK: - Apple Health (the user reviews each session; nothing is written without a tap)

    private var healthEnabledAt: LocalDateTime? {
        if isDemo { return LocalDateTime(Date.now.addingTimeInterval(-86_400)) }
        guard let data = UserDefaults.standard.data(forKey: Self.healthEnabledAtKey) else { return nil }
        return try? JSONDecoder().decode(LocalDateTime.self, from: data)
    }

    func enableHealth() async {
        if isDemo {
            healthEnabled = true
            return
        }
        guard HealthWriter.isAvailable else { return }
        do {
            try await health.requestAuthorization()
            guard await health.canWrite else {
                healthMessage = Self.healthOffMessage
                return
            }
            healthMessage = nil
            healthEnabled = true
            UserDefaults.standard.set(true, forKey: Self.healthEnabledKey)
            if healthEnabledAt == nil, let data = try? JSONEncoder().encode(LocalDateTime.now()) {
                UserDefaults.standard.set(data, forKey: Self.healthEnabledAtKey)
            }
        } catch {
            log("health auth error: \(error)")
        }
    }

    func disableHealth() {
        healthEnabled = false
        if isDemo { return }
        UserDefaults.standard.set(false, forKey: Self.healthEnabledKey)
    }

    /// All sessions of the owner's dated readings, newest first.
    func sessions() -> [MeasurementSession] { datedSessions().sessions.reversed() }

    /// The owner's dated sessions, oldest first, and the instant stored at import for each of their readings.
    /// One fetch. Grouped and ordered by those instants, not by device wall times.
    func datedSessions() -> (sessions: [MeasurementSession], instant: (Reading) -> Date?) {
        let rows = datedReadings()
        let instants = Dictionary(rows.compactMap { r in r.measuredAt.map { (r.storageKey, $0) } }, uniquingKeysWith: { a, _ in a })
        let instant: (Reading) -> Date? = { instants[$0.storageKey] }
        return (MeasurementSession.group(rows.map(\.reading), instant: instant), instant)
    }

    func decision(for session: MeasurementSession) -> SessionDecision? {
        guard let id = session.sessionID else { return nil }
        let all = decisions(for: session)
        return all.first { $0.sessionID == id } ?? all.first
    }

    /// Every decision this session covers: its own, plus those of sessions it was regrouped or merged from
    /// (found through the readings they covered).
    func decisions(for session: MeasurementSession) -> [SessionDecision] {
        guard let id = session.sessionID else { return [] }
        let keys = Set(session.readings.map(\.storageKey))
        return ((try? context.fetch(FetchDescriptor<SessionDecision>())) ?? []).filter {
            $0.sessionID == id || !keys.isDisjoint(with: $0.memberKeys)
        }
    }

    enum HealthStatus: Equatable {
        /// Nothing decided yet.
        case notSaved
        case saved(SessionDecision.Choice)
        case skipped
        /// Decided, but the session got more readings since then.
        case changed
        /// Every reading is flagged: nothing can be saved.
        case nothingToSave
    }

    private static let pendingDeletesKey = "pendingHealthDeletes"

    private func deleteFromHealth(syncID: String) async {
        do {
            try await health.delete(syncID: syncID)
        } catch {
            log("health delete error, will retry: \(error)")
            var pending = UserDefaults.standard.stringArray(forKey: Self.pendingDeletesKey) ?? []
            if !pending.contains(syncID) { pending.append(syncID) }
            UserDefaults.standard.set(pending, forKey: Self.pendingDeletesKey)
        }
    }

    private func cancelPendingHealthDelete(_ syncID: String) {
        let pending = UserDefaults.standard.stringArray(forKey: Self.pendingDeletesKey) ?? []
        UserDefaults.standard.set(pending.filter { $0 != syncID }, forKey: Self.pendingDeletesKey)
    }

    private func retryPendingHealthDeletes() async {
        let pending = UserDefaults.standard.stringArray(forKey: Self.pendingDeletesKey) ?? []
        guard !pending.isEmpty else { return }
        UserDefaults.standard.set([String](), forKey: Self.pendingDeletesKey)
        for id in pending { await deleteFromHealth(syncID: id) }
    }

    /// The instant stored when the reading was imported.
    func measuredAt(_ reading: Reading) -> Date? {
        let key = reading.storageKey
        return (try? context.fetch(FetchDescriptor<StoredReading>(predicate: #Predicate { $0.storageKey == key })))?.first?.measuredAt
    }

    /// Measurements with nothing saved yet, or with new readings since the last save. Newest first.
    var unsavedSessions: [MeasurementSession] {
        sessions().filter {
            let status = healthStatus(for: $0)
            return status == .notSaved || status == .changed
        }
    }

    func healthStatus(for session: MeasurementSession) -> HealthStatus {
        guard session.average != nil else { return .nothingToSave }
        guard let d = decision(for: session) else { return .notSaved }
        // Same readings as when the user decided? (Not just more: after re-pairing some may be gone.)
        // Decisions saved before readings were recorded fall back to the count.
        let changed = d.memberKeys.isEmpty ? session.readings.count > d.readingCount
                                           : Set(session.readings.map(\.storageKey)) != Set(d.memberKeys)
        if changed { return .changed }
        return d.healthSyncID == nil ? .skipped : .saved(d.choice)
    }

    var savedToHealthCount: Int {
        (try? context.fetchCount(FetchDescriptor<SessionDecision>(predicate: #Predicate { $0.healthSyncID != nil }))) ?? 0
    }

    enum HealthChoice { case average, last, single(Reading), skip }

    /// Shown to the user when Apple Health refused (permission off, write failed).
    var healthMessage: String?
    static let healthOffMessage = "Apple Health does not allow saving yet. Open the Health app → Sharing → Apps → OBloodPressure, and turn on Blood Pressure."

    /// Saves the user's choice for a session as ONE Apple Health entry under the session's sync identifier.
    /// A new choice replaces the old entry (higher version); "Don't Save" deletes it. Flagged readings can never be
    /// saved (checked again here).
    func decide(_ session: MeasurementSession, _ choice: HealthChoice) async {
        guard let sessionID = session.sessionID, let deviceID = session.readings.first?.deviceID else { return }
        let monitor = monitors.first { $0.deviceID == deviceID }
        let olds = decisions(for: session)
        let version = max((olds.map(\.healthVersion).max() ?? 0) + 1, session.readings.count)
        var kind: SessionDecision.Choice = .skip
        var values: (sys: Int, dia: Int, pulse: Int?, startReading: Reading, endReading: Reading, count: Int)?
        switch choice {
        case .average:
            guard let avg = session.average else { return }
            kind = .average
            guard let first = session.readings.first, let lastReading = session.readings.last else { return }
            values = (avg.systolic, avg.diastolic, avg.pulse, first, lastReading, avg.count)
        case .last:
            guard let last = session.last else { return }
            kind = .last
            values = (last.systolic, last.diastolic, last.pulse, last, last, 1)
        case .single(let reading):
            guard MeasurementSession.canSaveToHealth(reading) else { return }
            kind = .single
            values = (reading.systolic, reading.diastolic, reading.pulse, reading, reading, 1)
        case .skip:
            break
        }
        // Entries written under other IDs (regrouped or merged sessions), or the session's own entry on "Don't Save".
        let staleIDs = Set(olds.compactMap(\.healthSyncID)).filter { values == nil || $0 != sessionID }
        if !isDemo {
            await retryPendingHealthDeletes()
            // The first Save asks for Apple Health permission (no separate switch needed).
            if values != nil && !healthEnabled { await enableHealth() }
            do {
                if let v = values {
                    guard await health.canWrite else {
                        healthMessage = Self.healthOffMessage
                        return
                    }
                    // The instants stored at import (not the wall time re-read in today's zone).
                    guard let start = measuredAt(v.startReading), let end = measuredAt(v.endReading) else { return }
                    try await health.writeSession(syncID: sessionID, version: version, systolic: v.sys, diastolic: v.dia,
                                                  pulse: v.pulse, start: start, end: end, readingCount: v.count,
                                                  deviceName: monitor?.displayName ?? "Blood pressure monitor",
                                                  modelID: monitor?.modelID ?? "", deviceID: deviceID)
                }
            } catch {
                log("health error: \(error)")
                healthMessage = "Could not save to Apple Health. Please try again."
                return
            }
        }
        // Only after the new entry is saved: remove the stale ones (a failed delete is retried later).
        if !isDemo {
            // A queued delete of this session's own ID is outdated now: it would remove the entry just saved.
            if values != nil { cancelPendingHealthDelete(sessionID) }
            for id in staleIDs { await deleteFromHealth(syncID: id) }
        }
        healthMessage = nil
        olds.forEach(context.delete)
        let decision = SessionDecision(sessionID: sessionID, choice: kind, readingCount: session.readings.count,
                                       healthSyncID: values == nil ? nil : sessionID, healthVersion: version)
        decision.memberKeys = session.readings.map(\.storageKey)
        context.insert(decision)
        try? context.save()
        log("session \(sessionID): \(kind.rawValue) v\(version)")
    }

    /// An undated reading with a date set by the user: one Apple Health entry, marked "entered by user".
    /// Changing the date replaces it (higher version). Flagged readings can never be saved.
    func saveUndated(_ row: StoredReading, at date: Date) async {
        guard !row.isDated, MeasurementSession.canSaveToHealth(row.reading) else { return }
        let version = row.manualHealthVersion + 1
        if !isDemo {
            if !healthEnabled { await enableHealth() }
            guard await health.canWrite else {
                healthMessage = Self.healthOffMessage
                return
            }
            let monitor = monitors.first { $0.deviceID == row.deviceID }
            do {
                try await health.writeSession(syncID: manualSyncID(row), version: version, systolic: row.systolic,
                                              diastolic: row.diastolic, pulse: row.pulse, start: date, end: date,
                                              readingCount: 1, deviceName: monitor?.displayName ?? "Blood pressure monitor",
                                              modelID: monitor?.modelID ?? "", deviceID: row.deviceID, userEnteredDate: true)
            } catch {
                log("health error: \(error)")
                healthMessage = "Could not save to Apple Health. Please try again."
                return
            }
        }
        healthMessage = nil
        row.manualDate = date
        row.manualHealthVersion = version
        try? context.save()
        log("undated reading saved with a date set by the user, v\(version)")
    }

    func removeUndatedFromHealth(_ row: StoredReading) async {
        if !isDemo {
            do {
                try await health.delete(syncID: manualSyncID(row))
            } catch {
                log("health error: \(error)")
                return
            }
        }
        row.manualDate = nil
        try? context.save()
    }

    private func manualSyncID(_ row: StoredReading) -> String { row.storageKey + ":date-set-by-user" }

    func removeFromHealth() async {
        do {
            // Demo uses sample data only: never touch the real Apple Health store.
            if !isDemo { try await health.removeAll() }
            // Saved sessions ask again; "Don't Save" decisions stay.
            try? context.delete(model: SessionDecision.self, where: #Predicate { $0.healthSyncID != nil })
            // Hand-dated readings are gone from Health too (version counters stay, so a new save replaces cleanly).
            for row in (try? context.fetch(FetchDescriptor<StoredReading>(predicate: #Predicate { $0.manualDate != nil }))) ?? [] {
                row.manualDate = nil
            }
            try? context.save()
        } catch {
            log("health remove error: \(error)")
        }
    }

    // MARK: - Logging

    private var trafficLogger: CoreBluetoothOmronLink.TrafficHandler {
        let sink = logSink
        return { dir, ch, bytes in
            let line = "\(dir.rawValue) \(ch) \(bytes.map { String(format: "%02x", $0) }.joined())"
            // The pairing key is cut here and never reaches the file.
            sink.write(ch == "unlock" ? LogRedaction.redactKey(line) : line)
        }
    }
}

// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import SwiftData
import SwiftUI

@main
struct OBloodPressureApp: App {
    @State private var model = AppModel(demo: ProcessInfo.processInfo.arguments.contains("-demo"))
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .modelContainer(model.container)
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { model.startWatching() } else { model.stopWatching() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Monitor.pairedAt) private var monitors: [Monitor]

    var body: some View {
        @Bindable var model = model
        Group {
            #if DEBUG
            if let screen = DebugScreen.requested {
                NavigationStack { screen.view }
            } else if monitors.isEmpty {
                WelcomeView()
            } else {
                HomeView()
            }
            #else
            if monitors.isEmpty {
                WelcomeView()
            } else {
                HomeView()
            }
            #endif
        }
        // Here, not in WelcomeView: the first setup adds a monitor, which swaps Welcome for Home.
        .sheet(isPresented: $model.setupPresented) { SetupView() }
    }
}

#if DEBUG
/// Screenshots: launch with `-demo -screen chart` (or home, review, all) to open a screen directly.
enum DebugScreen: String {
    case chart, review, all

    static var requested: DebugScreen? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-screen"), i + 1 < args.count else { return nil }
        return DebugScreen(rawValue: args[i + 1])
    }

    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .chart: ChartScreen()
        case .review: ReviewAndSaveView()
        case .all: AllReadingsView()
        }
    }
}
#endif

// MARK: - Welcome / setup

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Copy readings from your blood pressure monitor to this iPhone. No account needed.")
                        .font(.title3)
                    Label("Works with Omron monitors that have the ⇌ button.", systemImage: "checkmark.circle")
                        .font(.body)
                    Button("Set Up Monitor") { model.setupPresented = true }
                        .buttonStyle(BigButtonStyle())
                    Text(Disclaimer.text).font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Blood Pressure")
            .toolbar {
                // Settings stay reachable with no monitor (Apple Health entries outlive a removed monitor).
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { SettingsView() } label: {
                        Image(systemName: "gearshape").font(.title2).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Settings")
                }
            }
        }
    }
}

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) { content }
                    .padding()
            }
            .navigationTitle("Set Up Monitor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.cancelSetup()
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            model.setupSheetOpen = true
            model.startSetup()
        }
        .onDisappear { model.setupSheetOpen = false }
        .interactiveDismissDisabled(model.setupState != .instructions && model.readSummary == nil)
    }

    @ViewBuilder private var content: some View {
        switch model.setupState {
        case .instructions:
            StepHeader(step: 1, of: 2, title: "Put the monitor in pairing mode")
            HStack(alignment: .top, spacing: 16) {
                TransferIcon()
                Text("Hold the **⇌** button on your monitor for about 3 seconds, until a **P** or a symbol flashes on the screen.")
                    .font(.title3)
            }
            Button("It's Flashing") { model.pairNow() }
                .buttonStyle(BigButtonStyle())
        case .searching, .pairing:
            StepHeader(step: 2, of: 2, title: "Connecting to your monitor")
            ProgressChecklist(steps: model.steps)
            Label {
                Text("Your iPhone may ask to pair with the monitor. Tap **Pair**.").font(.title3)
            } icon: {
                Image(systemName: "iphone.radiowaves.left.and.right")
            }
        case .chooseUser:
            StepHeader(step: 2, of: 2, title: "Which user are you?")
            Text("Your monitor can keep readings for 2 people. Which user button do you use?").font(.title3)
            Button("User 1") { model.finishSetup(user: 1) }.buttonStyle(BigButtonStyle())
            Button("User 2") { model.finishSetup(user: 2) }.buttonStyle(BigButtonStyle())
        case .finished:
            Label("Monitor connected", systemImage: "checkmark.circle.fill").font(.title.bold())
            ProgressChecklist(steps: model.steps)
            if let summary = model.readSummary {
                ReadSummaryView(summary: summary)
                Text("Next time, just measure. Then open this app, or press ⇌ on the monitor, to copy your readings.")
                    .font(.title3)
                Button("Done") { dismiss() }.buttonStyle(BigButtonStyle())
            } else if case .failed(let message) = model.readState {
                Text(message).font(.title3)
                Button("Done") { dismiss() }.buttonStyle(BigButtonStyle())
            }
        case .failed(let message):
            Label("Not connected yet", systemImage: "exclamationmark.circle").font(.title2.bold())
            ProgressChecklist(steps: model.steps)
            Text(message).font(.title3)
            Button("Try Again") { model.startSetup() }.buttonStyle(BigButtonStyle())
        }
    }
}

struct StepHeader: View {
    let step: Int
    let of: Int
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Step \(step) of \(of)").font(.headline).foregroundStyle(.secondary)
            Text(title).font(.title.bold())
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Home

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Monitor.pairedAt) private var monitors: [Monitor]
    // Re-render when readings or Health decisions change.
    @Query private var readings: [StoredReading]
    @Query private var decisions: [SessionDecision]
    @State private var showRead = false
    @State private var chosenMonitor: Monitor?
    @State private var showChooser = false

    var body: some View {
        let sessions = model.sessions()
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Each measurement appears once: the latest one in full, earlier ones as rows.
                    if let latest = sessions.first {
                        Text("Latest measurement").font(.title2.bold())
                        NavigationLink { SessionDetailView(session: latest) } label: {
                            MeasurementCard(session: latest, statusOnly: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        noReadingsCard
                    }
                    Button("Get My Readings") { startRead() }
                        .buttonStyle(BigButtonStyle())
                    let unsaved = model.unsavedSessions.count
                    if unsaved > 0 {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(unsaved == 1 ? "1 measurement not in Apple Health yet" : "\(unsaved) measurements not in Apple Health yet",
                                  systemImage: "heart")
                                .font(.title3.weight(.semibold))
                            NavigationLink { ReviewAndSaveView() } label: { Text("Review and Save") }
                                .buttonStyle(BigButtonStyle())
                        }
                        .padding()
                        .background(RoundedRectangle(cornerRadius: 16).stroke(Color.secondary.opacity(0.4)))
                    }
                    earlierSection(Array(sessions.dropFirst()))
                    if !sessions.isEmpty {
                        NavigationLink { ChartScreen() } label: { Label("Chart and PDF Report", systemImage: "chart.xyaxis.line") }
                            .buttonStyle(BigButtonStyle(prominent: false))
                    }
                    monitorsSection
                }
                .padding()
            }
            .navigationTitle("Blood Pressure")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { SettingsView() } label: {
                        Image(systemName: "gearshape").font(.title2).frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showRead, onDismiss: { model.autoReadMonitorID = nil }) {
                if let monitor = monitors.first(where: { $0.deviceID == model.activeMonitorID }) ?? chosenMonitor {
                    GetReadingsSheet(monitor: monitor)
                }
            }
            .confirmationDialog("Which monitor?", isPresented: $showChooser) {
                ForEach(monitors) { m in
                    Button(m.displayName) { read(from: m) }
                }
            }
            .onChange(of: model.autoReadMonitorID) { _, id in
                // An automatic read (the monitor woke up) shows the sheet for that monitor.
                if id != nil, !showRead { showRead = true }
            }
        }
    }

    private func startRead() {
        if monitors.count == 1, let only = monitors.first { read(from: only) } else { showChooser = true }
    }

    private func read(from monitor: Monitor) {
        chosenMonitor = monitor
        model.getReadings(from: monitor)
        showRead = true
    }

    private var noReadingsCard: some View {
        let undated = model.undatedReadings().count
        return VStack(alignment: .leading, spacing: 8) {
            Text("No dated readings yet").font(.title3.bold())
            Text("Measure, then tap Get My Readings.").font(.body)
            if undated > 0 {
                Text("\(undated) older readings have no date. You can see them under All Readings.").font(.body)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
    }

    @ViewBuilder private func earlierSection(_ earlier: [MeasurementSession]) -> some View {
        if !earlier.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Earlier measurements").font(.title2.bold())
                ForEach(earlier.prefix(6), id: \.sessionID) { s in
                    NavigationLink { SessionDetailView(session: s) } label: {
                        HStack {
                            SessionRow(session: s)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        // Always reachable (undated and other-user readings live there too).
        NavigationLink { AllReadingsView() } label: { Text("All Readings") }
            .buttonStyle(BigButtonStyle(prominent: false))
    }

    private var monitorsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(monitors.count == 1 ? "Your monitor" : "Your monitors").font(.title2.bold())
            ForEach(monitors) { m in
                NavigationLink { MonitorDetailView(monitor: m) } label: {
                    HStack {
                        MonitorRow(monitor: m)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct MonitorRow: View {
    let monitor: Monitor
    var body: some View {
        HStack(spacing: 16) {
            MonitorTypeIcon(isWrist: monitor.isWrist)
            VStack(alignment: .leading, spacing: 2) {
                Text(monitor.displayName).font(.headline)
                Text(monitor.isWrist ? "Wrist" : "Upper arm").font(.body).foregroundStyle(.secondary)
                if let last = monitor.lastReadAt {
                    Text("Copied \(last, format: .relative(presentation: .named))").font(.body).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Get readings

struct GetReadingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let monitor: Monitor

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) { content }.padding()
            }
            .navigationTitle(monitor.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isFinished ? "Close" : "Cancel") {
                        model.cancelRead()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var isFinished: Bool {
        if case .done = model.readState { return true }
        return false
    }

    @ViewBuilder private var content: some View {
        switch model.readState {
        case .idle, .waiting:
            HStack(alignment: .top, spacing: 16) {
                TransferIcon()
                Text("Press the **⇌** button on your monitor once.").font(.title2)
            }
            ProgressChecklist(steps: model.steps)
        case .reading:
            ProgressChecklist(steps: model.steps)
        case .done:
            ProgressChecklist(steps: model.steps)
            if let summary = model.readSummary { ReadSummaryView(summary: summary) }
            Button("Close") {
                model.cancelRead()
                dismiss()
            }
            .buttonStyle(BigButtonStyle())
        case .failed(let message):
            ProgressChecklist(steps: model.steps)
            Label("Not found", systemImage: "exclamationmark.circle").font(.title2.bold())
            Text(message).font(.title3)
            Button("Try Again") { model.getReadings(from: monitor) }.buttonStyle(BigButtonStyle())
            Button("Cancel") {
                model.cancelRead()
                dismiss()
            }
            .buttonStyle(BigButtonStyle(prominent: false))
        }
    }
}

// MARK: - All readings

struct AllReadingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showUndated = false
    @State private var showOther = false

    var body: some View {
        let sessions = model.sessions()
        let undated = model.undatedReadings()
        let other = model.otherUserReadings()
        List {
            ForEach(groupByDay(sessions), id: \.day) { group in
                Section {
                    ForEach(group.sessions, id: \.sessionID) { s in
                        NavigationLink { SessionDetailView(session: s) } label: { SessionRow(session: s) }
                    }
                } header: {
                    Text(group.day, format: .dateTime.weekday(.wide).month(.wide).day().year()).font(.headline)
                }
            }
            if !undated.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showUndated) {
                        Text("Your monitor's clock was not set when these were taken, so we don't know when. If you know the date, you can set it and save the reading to Apple Health.")
                            .font(.body)
                        ForEach(undated) { UndatedReadingRow(reading: $0) }
                    } label: {
                        Text("Readings without a date (\(undated.count))").font(.headline)
                    }
                }
            }
            if !other.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showOther) {
                        Text("Readings of the other user on your monitor. They are never saved to your Apple Health.")
                            .font(.body)
                        ForEach(other) { ReadingRow(reading: $0) }
                    } label: {
                        Text("Other person on this monitor (\(other.count))").font(.headline)
                    }
                }
            }
        }
        .navigationTitle("All Readings")
    }

    private func groupByDay(_ sessions: [MeasurementSession]) -> [(day: Date, sessions: [MeasurementSession])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.start.date(in: .current) ?? .distantPast) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0] ?? []) }
    }
}

enum Disclaimer {
    static let text = "This app copies readings from your monitor. It does not measure or check them, and it does not give medical advice. Not affiliated with Omron."
}

// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import MessageUI
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Monitor.pairedAt) private var monitors: [Monitor]
    @State private var confirmRemoveHealth = false
    @State private var working = false

    var body: some View {
        List {
            Section("Monitors") {
                ForEach(monitors) { m in
                    NavigationLink { MonitorDetailView(monitor: m) } label: { MonitorRow(monitor: m) }
                        .swipeActions {
                            Button("Remove", role: .destructive) { model.forget(m) }
                        }
                }
                Button("Add Another Monitor") { model.setupPresented = true }
                    .frame(minHeight: 44)
            }
            Section {
                if HealthWriter.isAvailable {
                    if let message = model.healthMessage { Text(message).font(.body) }
                    healthRows
                } else {
                    Text("Apple Health is not available on this device.").font(.body)
                }
            } header: {
                Text("Apple Health")
            } footer: {
                Text("You choose what to save after each measurement. Readings without a date, readings marked as bad measurements, and readings of another person are never saved.")
            }
            Section {
                NavigationLink("Help & Diagnostics") { DiagnosticsView() }
                    .frame(minHeight: 44)
            }
            Section("About") {
                Text(Disclaimer.text).font(.body)
            }
        }
        .navigationTitle("Settings")
        .disabled(working)
        .confirmationDialog("Remove all readings this app saved to Apple Health?", isPresented: $confirmRemoveHealth,
                            titleVisibility: .visible) {
            Button("Remove from Apple Health", role: .destructive) { run { await model.removeFromHealth() } }
        }
    }

    @ViewBuilder private var healthRows: some View {
        Toggle(isOn: Binding(get: { model.healthEnabled }, set: { on in
            if on { run { await model.enableHealth() } } else { model.disableHealth() }
        })) {
            VStack(alignment: .leading) {
                Text("Save to Apple Health").font(.body)
                Text("\(model.savedToHealthCount) saved").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 44)
        Button("Remove Readings This App Saved", role: .destructive) { confirmRemoveHealth = true }
            .frame(minHeight: 44)
    }

    private func run(_ work: @escaping () async -> Void) {
        working = true
        Task {
            await work()
            working = false
        }
    }
}

struct MonitorDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let monitor: Monitor
    @State private var confirmForget = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    MonitorTypeIcon(isWrist: monitor.isWrist, size: 48)
                    VStack(alignment: .leading) {
                        Text(monitor.displayName).font(.title3.bold())
                        Text("Detected automatically from the monitor.").font(.body).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Your user button", value: "User \(monitor.ownerUser)")
                LabeledContent("Model", value: monitor.modelID)
            }
            Section {
                Button("Remove This Monitor", role: .destructive) { confirmForget = true }
                    .frame(minHeight: 44)
            } footer: {
                Text("Removes the monitor and its readings from this app. Readings already saved to Apple Health stay there. To use it again, set it up again.")
            }
        }
        .navigationTitle("Monitor")
        .confirmationDialog("Remove \(monitor.displayName)?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Remove Monitor", role: .destructive) {
                model.forget(monitor)
                dismiss()
            }
        }
    }
}

struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var includeReadings = false
    @State private var showMail = false
    @State private var showPreview = false

    private var report: String {
        let header = """
        OBloodPressure diagnostic report
        App \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"), iOS \(UIDevice.current.systemVersion)
        Monitors: \(model.monitors.map { "\($0.modelID) \($0.deviceID)" }.joined(separator: ", "))
        Readings included: \(includeReadings ? "yes" : "no")

        """
        return header + model.logSink.report(includeReadings: includeReadings)
    }

    var body: some View {
        List {
            Section {
                Text("If something does not work, send this report. It helps us find the problem.").font(.body)
                Toggle("Include my readings", isOn: $includeReadings).frame(minHeight: 44)
                Button("Preview Report") { showPreview = true }.frame(minHeight: 44)
                if MFMailComposeViewController.canSendMail() {
                    Button("Send Report to Support") { showMail = true }.frame(minHeight: 44)
                } else {
                    ShareLink("Send Report", item: report).frame(minHeight: 44)
                }
            } footer: {
                Text("Without your readings, the report has no blood pressure values and no pairing key.")
            }
            Section("Advanced (for support)") {
                NavigationLink("View Log") { LogView() }.frame(minHeight: 44)
            }
        }
        .navigationTitle("Help & Diagnostics")
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                ScrollView { Text(report).font(.footnote.monospaced()).textSelection(.enabled).padding() }
                    .navigationTitle("Report Preview")
                    .toolbar { Button("Done") { showPreview = false } }
            }
        }
        .sheet(isPresented: $showMail) { MailView(body: report) }
    }
}

struct LogView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List(Array(model.logLines.reversed().enumerated()), id: \.offset) { _, line in
            Text(line).font(.footnote.monospaced()).textSelection(.enabled)
        }
        .navigationTitle("Log")
    }
}

struct MailView: UIViewControllerRepresentable {
    let body: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setSubject("OBloodPressure diagnostic report")
        mail.setMessageBody("Please describe what happened:\n\n", isHTML: false)
        mail.addAttachmentData(Data(body.utf8), mimeType: "text/plain", fileName: "obloodpressure-report.txt")
        return mail
    }

    func updateUIViewController(_ vc: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult,
                                   error: Error?) {
            dismiss()
        }
    }
}

/// Sample data for `-demo` (screenshots, no Bluetooth).
enum Demo {
    @MainActor static func seed(_ context: ModelContext) {
        let arm = Monitor(deviceID: "BLEsmart_0000011FAA011F000001", peripheralID: UUID(), modelID: "HEM-7600T",
                          ownerUser: 1, pairedAt: .now.addingTimeInterval(-86_400 * 10))
        arm.lastReadAt = .now.addingTimeInterval(-3_600)
        let wrist = Monitor(deviceID: "BLEsmart_00000119AA0119000001", peripheralID: UUID(), modelID: "HEM-6320T",
                            ownerUser: 1, pairedAt: .now.addingTimeInterval(-86_400 * 9))
        context.insert(arm)
        context.insert(wrist)
        // Synthetic (not a real person): 10 days, 2 readings at 07:00 and 2 at 21:00, mornings higher,
        // a few Stage 2 mornings, one reading with movement.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        var slot = 0
        for day in (0..<10).reversed() {
            for (hour, base) in [(7, (136, 86)), (21, (124, 78))] {
                guard let start = calendar.date(byAdding: .day, value: -day, to: today)?.addingTimeInterval(Double(hour * 3600)),
                      start < .now else { continue }
                for k in 0..<2 {
                    let wobble = (day * 7 + hour + k * 3) % 9 - 4
                    let spike = hour == 7 && day % 4 == 1 ? 10 : 0
                    var flags: Reading.Flags = []
                    if day == 3 && hour == 21 && k == 1 { flags.insert(.bodyMovement) }
                    let r = Reading(deviceID: arm.deviceID, user: 1, systolic: base.0 + wobble + spike,
                                    diastolic: base.1 + wobble / 2 + spike / 2, pulse: 64 + (wobble + 4),
                                    deviceTime: LocalDateTime(start.addingTimeInterval(Double(k * 90))), flags: flags,
                                    raw: [UInt8(slot % 256), UInt8(slot / 256)], slot: slot)
                    context.insert(StoredReading(DatedReading(reading: r, isDated: true), zone: .current, addedAt: .now))
                    slot += 1
                }
            }
        }
        let frozen = LocalDateTime(year: 2017, month: 5, day: 13, hour: 10, minute: 31, second: 59)
        for i in 0..<12 {
            let r = Reading(deviceID: wrist.deviceID, user: 1, systolic: 130 + i % 9, diastolic: 84 + i % 7, pulse: 70,
                            deviceTime: frozen, flags: [], raw: [0xAA, UInt8(i)], slot: i)
            context.insert(StoredReading(DatedReading(reading: r, isDated: false), zone: .current, addedAt: .now))
        }
        try? context.save()
    }
}

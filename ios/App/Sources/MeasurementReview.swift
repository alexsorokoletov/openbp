// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import SwiftData
import SwiftUI

// MARK: - Session review (Apple Health)

/// One measurement session, shown once: its readings (flagged ones crossed out with the reason), the average,
/// and its Apple Health status with the choices. Nothing goes to Apple Health without a tap; flagged readings can
/// never be chosen.
struct MeasurementCard: View {
    @Environment(AppModel.self) private var model
    @Query private var decisions: [SessionDecision]   // re-render when a decision changes
    let session: MeasurementSession
    /// Home: only the status line (the choices are on the measurement's own screen and in Review and Save).
    var statusOnly = false
    @State private var choosing = false
    @State private var changing = false
    @State private var working = false

    var body: some View {
        let status = model.healthStatus(for: session)
        VStack(alignment: .leading, spacing: 12) {
            Text(session.titleText).font(.title3.bold())
            ForEach(Array(session.readings.enumerated()), id: \.offset) { _, r in
                SessionReadingLine(reading: r)
            }
            if let avg = session.average, avg.count > 1 {
                Divider()
                Text("Average of \(avg.count)").font(.headline).foregroundStyle(.secondary)
                ReadingNumbers(systolic: avg.systolic, diastolic: avg.diastolic, pulse: avg.pulse, large: true)
            }
            Divider()
            if statusOnly {
                SessionRow.statusLabel(status).font(.body)
            } else {
                healthSection(status)
                if let message = model.healthMessage { Text(message).font(.body) }
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
        .disabled(working)
        .confirmationDialog("Which reading?", isPresented: $choosing, titleVisibility: .visible) {
            // Only clean readings can be chosen.
            ForEach(Array(session.cleanReadings.enumerated()), id: \.offset) { _, r in
                Button("\(r.systolic) / \(r.diastolic)" + (r.pulse.map { ", pulse \($0)" } ?? "")) {
                    run { await model.decide(session, .single(r)) }
                }
            }
        }
    }

    @ViewBuilder private func healthSection(_ status: AppModel.HealthStatus) -> some View {
        switch status {
        case .nothingToSave:
            Text("All readings in this measurement were flagged, so there is nothing to save to Apple Health.").font(.body)
        case .saved(let choice) where !changing:
            Label("Saved to Apple Health (\(choiceText(choice)))", systemImage: "checkmark.circle.fill").font(.body.weight(.semibold))
            Button("Change") { changing = true }.buttonStyle(BigButtonStyle(prominent: false))
        case .skipped where !changing:
            Label("Not saved to Apple Health", systemImage: "minus.circle").font(.body)
            Button("Save…") { changing = true }.buttonStyle(BigButtonStyle(prominent: false))
        default:
            if status == .changed {
                Label("New reading since you saved. Save again?", systemImage: "arrow.triangle.2.circlepath").font(.body)
            }
            choices
        }
    }

    @ViewBuilder private var choices: some View {
        let multiple = session.cleanReadings.count > 1
        Button(multiple ? "Save Average to Apple Health" : "Save to Apple Health") { decide(.average) }
            .buttonStyle(BigButtonStyle())
        if multiple {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { lastButton; chooseButton }
                VStack(spacing: 12) { lastButton; chooseButton }
            }
        }
        Button("Don't Save") { decide(.skip) }.buttonStyle(BigButtonStyle(prominent: false))
    }

    private var lastButton: some View {
        Button("Save Last Only") { decide(.last) }.buttonStyle(BigButtonStyle(prominent: false))
    }

    private var chooseButton: some View {
        Button("Choose…") { choosing = true }.buttonStyle(BigButtonStyle(prominent: false))
    }

    private func choiceText(_ choice: SessionDecision.Choice) -> String {
        switch choice {
        case .average: "average"
        case .last: "last reading"
        case .single: "one reading"
        case .skip: "not saved"
        }
    }

    private func decide(_ choice: AppModel.HealthChoice) {
        run {
            await model.decide(session, choice)
            changing = false
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        working = true
        Task {
            await work()
            working = false
        }
    }
}

/// One line per measurement in a list: time, result, number of readings, Apple Health status.
struct SessionRow: View {
    @Environment(AppModel.self) private var model
    @Query private var decisions: [SessionDecision]
    let session: MeasurementSession

    var body: some View {
        let status = model.healthStatus(for: session)
        VStack(alignment: .leading, spacing: 4) {
            Text(session.titleText).font(.headline)
            if let avg = session.average {
                ReadingNumbers(systolic: avg.systolic, diastolic: avg.diastolic, pulse: avg.pulse)
            } else {
                Text("All readings flagged").font(.body)
            }
            Self.statusLabel(status).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder static func statusLabel(_ status: AppModel.HealthStatus) -> some View {
        switch status {
        case .saved: Label("In Apple Health", systemImage: "checkmark.circle.fill")
        case .skipped: Label("Not saved", systemImage: "minus.circle")
        case .changed: Label("New reading: save again?", systemImage: "arrow.triangle.2.circlepath")
        case .notSaved: Label("Not in Apple Health yet", systemImage: "circle")
        case .nothingToSave: Label("Nothing to save", systemImage: "xmark.circle")
        }
    }
}

/// Daily use: every measurement not yet in Apple Health on one screen, each ticked with its average.
/// Untick to leave one out; tap "Use" to pick the last or one reading instead. One button saves them all.
/// Flagged readings are never part of what is saved.
struct ReviewAndSaveView: View {
    enum Pick: Hashable { case average, last, unticked }

    @Environment(AppModel.self) private var model
    @State private var sessions: [MeasurementSession] = []
    @State private var picks: [String: Pick] = [:]
    @State private var working = false
    @State private var savedCount: Int?

    private var ticked: [MeasurementSession] {
        sessions.filter { picks[$0.sessionID ?? ""] != Pick.unticked }
    }

    var body: some View {
        List {
            if let savedCount {
                Section {
                    Label(savedCount == 1 ? "Saved 1 measurement to Apple Health." : "Saved \(savedCount) measurements to Apple Health.",
                          systemImage: "checkmark.circle.fill")
                        .font(.title3.bold())
                }
            }
            Section {
                ForEach(sessions, id: \.sessionID) { s in row(s) }
            } footer: {
                Text("Readings marked as bad measurements (moved, loose cuff, wrong position) are never saved.")
            }
            if !sessions.isEmpty {
                Section {
                    Button("Save \(ticked.count) to Apple Health") { save() }
                        .buttonStyle(BigButtonStyle())
                        .disabled(ticked.isEmpty)
                        .listRowInsets(EdgeInsets())
                    if ticked.count < sessions.count {
                        Button("Don't Save the Unticked Ones") { skipUnticked() }
                            .buttonStyle(BigButtonStyle(prominent: false))
                            .listRowInsets(EdgeInsets())
                    }
                    if let message = model.healthMessage { Text(message).font(.body) }
                }
                .listRowBackground(Color.clear)
            } else if savedCount == nil {
                Text("Everything is in Apple Health.").font(.title3)
            }
        }
        .navigationTitle("Review and Save")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .onAppear(perform: load)
    }

    private func load() {
        sessions = model.unsavedSessions
        for s in sessions where picks[s.sessionID ?? ""] == nil { picks[s.sessionID ?? ""] = .average }
    }

    @ViewBuilder private func row(_ s: MeasurementSession) -> some View {
        let id = s.sessionID ?? ""
        let pick = picks[id] ?? .average
        HStack(alignment: .top, spacing: 12) {
            Button {
                picks[id] = pick == .unticked ? .average : Pick.unticked
            } label: {
                Image(systemName: pick == .unticked ? "circle" : "checkmark.circle.fill")
                    .font(.title)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pick == .unticked ? "Not selected" : "Selected")
            VStack(alignment: .leading, spacing: 6) {
                Text(s.titleText).font(.headline)
                if let values = values(s, pick) {
                    ReadingNumbers(systolic: values.systolic, diastolic: values.diastolic, pulse: values.pulse)
                }
                if !s.flaggedReadings.isEmpty {
                    Text("\(s.flaggedReadings.count) left out (bad measurement)").font(.subheadline).foregroundStyle(.secondary)
                }
                if s.cleanReadings.count > 1 && pick != .unticked {
                    Picker("Use", selection: Binding(get: { pick }, set: { picks[id] = $0 })) {
                        Text("Average of \(s.cleanReadings.count)").tag(Pick.average)
                        Text("Last reading").tag(Pick.last)
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .opacity(pick == .unticked ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    private func values(_ s: MeasurementSession, _ pick: Pick) -> (systolic: Int, diastolic: Int, pulse: Int?)? {
        if pick == .last, let last = s.last { return (last.systolic, last.diastolic, last.pulse) }
        return s.average.map { ($0.systolic, $0.diastolic, $0.pulse) }
    }

    private func save() {
        working = true
        Task {
            var count = 0
            for s in ticked {
                await model.decide(s, picks[s.sessionID ?? ""] == .last ? .last : .average)
                if model.healthMessage != nil { break }
                count += 1
            }
            savedCount = count
            load()
            working = false
        }
    }

    private func skipUnticked() {
        working = true
        Task {
            for s in sessions where picks[s.sessionID ?? ""] == Pick.unticked {
                await model.decide(s, .skip)
            }
            load()
            working = false
        }
    }
}

struct SessionDetailView: View {
    let session: MeasurementSession
    var body: some View {
        ScrollView { MeasurementCard(session: session).padding() }
            .navigationTitle("Measurement")
            .navigationBarTitleDisplayMode(.inline)
    }
}

extension MeasurementSession {
    /// "Mon, Nov 23, 8:14 PM" or "Mon, Nov 23, 8:14–8:19 PM · 3 readings".
    var titleText: String {
        guard let start = start.date(in: .current), let end = end.date(in: .current) else { return "Measurement" }
        let day = start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let from = start.formatted(.dateTime.hour().minute())
        let to = end.formatted(.dateTime.hour().minute())
        let count = readings.count
        let time = from == to ? from : "\(from)–\(to)"
        return count == 1 ? "\(day), \(time)" : "\(day), \(time) · \(count) readings"
    }
}


/// A reading inside a session. Flagged readings are crossed out and say why.
struct SessionReadingLine: View {
    let reading: Reading
    var body: some View {
        let flagged = !MeasurementSession.canSaveToHealth(reading)
        VStack(alignment: .leading, spacing: 2) {
            // One line when it fits; stacked at large text sizes (no "121 /" + "77" breaks).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { parts(flagged) }
                VStack(alignment: .leading, spacing: 0) { parts(flagged) }
            }
            if flagged {
                Text("Not used: \(reason)").font(.subheadline).foregroundStyle(.secondary)
            } else if reading.flags.contains(.irregularHeartbeat) {
                Label("Irregular heartbeat symbol", systemImage: "waveform.path.ecg").font(.subheadline)
            }
        }
        .foregroundStyle(flagged ? Color.secondary : Color.primary)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func parts(_ flagged: Bool) -> some View {
        Text("\(reading.systolic) / \(reading.diastolic)")
            .font(.title3.weight(.semibold)).monospacedDigit()
            .strikethrough(flagged)
            .fixedSize()
        if let pulse = reading.pulse {
            Text("pulse \(pulse)").font(.body).strikethrough(flagged).fixedSize()
        }
        if let time = reading.deviceTime?.date(in: .current) {
            Text(time, format: .dateTime.hour().minute()).font(.body).foregroundStyle(.secondary).fixedSize()
        }
    }

    private var reason: String {
        var parts: [String] = []
        if reading.flags.contains(.bodyMovement) { parts.append("moved during measurement") }
        if reading.flags.contains(.cuffTooLoose) { parts.append("cuff was loose") }
        if reading.flags.contains(.improperPosition) { parts.append("wrong position") }
        return parts.joined(separator: ", ")
    }
}


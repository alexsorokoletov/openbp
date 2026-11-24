// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import Charts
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

/// An undated reading: values, and "Set date…" to save it to Apple Health with a date the user knows.
struct UndatedReadingRow: View {
    @Environment(AppModel.self) private var model
    let reading: StoredReading
    @State private var settingDate = false
    @State private var working = false

    var body: some View {
        let flagged = !MeasurementSession.canSaveToHealth(reading.reading)
        VStack(alignment: .leading, spacing: 8) {
            SessionReadingLine(reading: reading.reading)
            if let date = reading.manualDate {
                Label {
                    Text("In Apple Health: \(date.formatted(date: .abbreviated, time: .shortened)) (date set by you)")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .font(.body)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { changeButton; removeButton }
                    VStack(spacing: 12) { changeButton; removeButton }
                }
            } else if !flagged {
                Button("Set Date and Save to Apple Health…") { settingDate = true }
                    .buttonStyle(BigButtonStyle(prominent: false))
            }
        }
        .padding(.vertical, 6)
        .disabled(working)
        .sheet(isPresented: $settingDate) {
            SetDateSheet(reading: reading.reading, initial: reading.manualDate ?? .now) { date in
                await model.saveUndated(reading, at: date)
                return model.healthMessage
            }
        }
    }

    private var changeButton: some View {
        Button("Change Date") { settingDate = true }.buttonStyle(BigButtonStyle(prominent: false))
    }

    private var removeButton: some View {
        Button("Remove from Apple Health", role: .destructive) {
            working = true
            Task {
                await model.removeUndatedFromHealth(reading)
                working = false
            }
        }
        .buttonStyle(BigButtonStyle(prominent: false))
    }
}

struct SetDateSheet: View {
    let reading: Reading
    let initial: Date
    /// Saves; returns an error message to show, or nil on success.
    let onSave: (Date) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date.now
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ReadingNumbers(systolic: reading.systolic, diastolic: reading.diastolic, pulse: reading.pulse, large: true)
                    Text("When did you take this reading?").font(.title3.bold())
                    DatePicker("Date and time", selection: $date, in: ...Date.now)
                        .datePickerStyle(.graphical)
                    Text("Apple Health will show it as entered by you, not measured by the monitor.")
                        .font(.body).foregroundStyle(.secondary)
                    if let error { Text(error).font(.body).foregroundStyle(.primary) }
                    Button(saving ? "Saving…" : "Save to Apple Health") {
                        saving = true
                        Task {
                            // Stay open until the save is done, so a failure is shown here.
                            error = await onSave(date)
                            saving = false
                            if error == nil { dismiss() }
                        }
                    }
                    .buttonStyle(BigButtonStyle())
                    .disabled(saving)
                }
                .padding()
            }
            .navigationTitle("Set Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear { date = initial }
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

extension AppModel {
    /// Measurements (session averages, bad readings left out) in [from, to), oldest first.
    func chartPoints(from: Date, to: Date = .distantFuture) -> [ChartPoint] {
        sessions().compactMap { s in
            guard let avg = s.average, let first = s.readings.first, let date = measuredAt(first), date >= from, date < to else { return nil }
            return ChartPoint(id: s.sessionID ?? "\(date)", date: date, systolic: avg.systolic, diastolic: avg.diastolic)
        }
        .sorted { $0.date < $1.date }
    }

    /// The guideline home average over the last 7 days, from single clean readings (not session averages).
    func homeAverage(now: Date = .now) -> HomeAverage.Result? {
        let samples = datedReadings().compactMap { row -> HomeAverage.Sample? in
            guard let at = row.measuredAt, MeasurementSession.canSaveToHealth(row.reading) else { return nil }
            return HomeAverage.Sample(systolic: row.systolic, diastolic: row.diastolic, at: at)
        }
        return HomeAverage.compute(samples, now: now, zone: .current)
    }
}

func insightMeasurements(_ points: [ChartPoint]) -> [Insights.Measurement] {
    points.map { Insights.Measurement(systolic: $0.systolic, diastolic: $0.diastolic, at: $0.date) }
}

struct ChartScreen: View {
    @Environment(AppModel.self) private var model
    /// Nil until the screen opens: then 3D, 7D or 30D depending on the last measurement.
    @State private var chosenDays: Int?
    @State private var selected: BPCategory?
    @State private var pdfURL: URL?

    private var days: Int { chosenDays ?? 7 }
    private var to: Date { .now }
    private var from: Date { Calendar.current.date(byAdding: .day, value: -days, to: to) ?? to }
    private var previousFrom: Date { Calendar.current.date(byAdding: .day, value: -days, to: from) ?? from }

    var body: some View {
        let points = model.chartPoints(from: from)
        let previous = model.chartPoints(from: previousFrom, to: from)
        let insights = Insights.compute(insightMeasurements(points), previous: insightMeasurements(previous), zone: .current)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Period", selection: Binding(get: { days }, set: { chosenDays = $0 })) {
                    Text("1D").tag(1)
                    Text("3D").tag(3)
                    Text("7D").tag(7)
                    Text("30D").tag(30)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Period in days")
                if points.isEmpty {
                    Text("No measurements with a date in this period.").font(.title3)
                } else {
                    Text("\(points.count) measurements").font(.headline).foregroundStyle(.secondary)
                    BPRangeBarChart(points: points, from: from, to: to)
                    Text("By category").font(.title2.bold())
                    CategorySummaryBar(points: points, selected: $selected)
                    if !insights.isEmpty {
                        Text("Insights").font(.title2.bold())
                        InsightsView(insights: insights)
                    }
                    Text("Categories: American Heart Association (2017); the higher category of the two numbers counts. Each measurement is the average of readings taken within 10 minutes. This is not a diagnosis.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let pdfURL {
                        ShareLink(item: pdfURL) { Text("Share or Email as PDF") }
                            .buttonStyle(BigButtonStyle())
                    }
                }
                Text(Disclaimer.text).font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("Chart")
        .onAppear {
            if chosenDays == nil {
                chosenDays = ChartPeriod.defaultDays(lastMeasurement: model.chartPoints(from: .distantPast).last?.date, now: .now)
            }
        }
        .task(id: "\(days)-\(points.count)") {
            pdfURL = ReportPDF.make(points: points, insights: insights, home: model.homeAverage(), from: from, to: to, days: days)
        }
    }
}

/// A PDF for a doctor: both charts, category counts and a table of measurements.
@MainActor
enum ReportPDF {
    static func make(points: [ChartPoint], insights: [Insights.Insight], home: HomeAverage.Result?, from: Date, to: Date,
                     days: Int) -> URL? {
        guard !points.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "Blood Pressure \(days) days.pdf")
        let page = CGSize(width: 612, height: 792) // US Letter, points
        let content = ReportPage(points: points, insights: insights, home: home, from: from, to: to)
            .frame(width: page.width - 72)
            .padding(36)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: page.width, height: nil)
        var box = CGRect(origin: .zero, size: page)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        renderer.render { size, draw in
            // Content taller than a page is split over pages.
            var offset: CGFloat = 0
            repeat {
                ctx.beginPDFPage(nil)
                ctx.translateBy(x: 0, y: page.height - size.height + offset)
                draw(ctx)
                ctx.endPDFPage()
                offset += page.height
            } while offset < size.height
        }
        ctx.closePDF()
        return url
    }
}

struct ReportPage: View {
    let points: [ChartPoint]
    let insights: [Insights.Insight]
    let home: HomeAverage.Result?
    let from: Date
    let to: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Blood pressure measurements").font(.title.bold())
            Text("\(from.formatted(date: .abbreviated, time: .omitted)) – \(to.formatted(date: .abbreviated, time: .omitted)) · \(points.count) measurements")
                .font(.headline)
            HomeAverageBlock(result: home)
            BPRangeBarChart(points: points, from: from, to: to)
            CategorySummaryBar(points: points, selected: .constant(nil))
            if !insights.isEmpty { InsightsView(insights: insights) }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text("Date and time").bold()
                    Text("mmHg").bold()
                    Text("Category").bold()
                }
                Divider()
                ForEach(points) { p in
                    GridRow {
                        Text(p.date.formatted(date: .abbreviated, time: .shortened))
                        Text("\(p.systolic) / \(p.diastolic)").monospacedDigit()
                        Text(p.category.title)
                    }
                }
            }
            .font(.caption)
            Text("Each measurement is the average of the readings taken within 10 minutes; readings marked as bad measurements are left out. Categories: American Heart Association (2017), not a diagnosis.")
                .font(.caption2)
            Text(Disclaimer.text).font(.caption2).foregroundStyle(.secondary)
        }
        .foregroundStyle(.black)
        .background(Color.white)
    }
}

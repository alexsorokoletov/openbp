// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import SwiftUI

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

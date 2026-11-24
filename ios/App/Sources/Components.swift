// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import SwiftUI

/// Upper arm: Apple's blood pressure cuff symbol. Wrist: Apple's hand symbol with a monitor on the wrist.
/// Scales with Dynamic Type.
struct MonitorTypeIcon: View {
    let isWrist: Bool
    @ScaledMetric(relativeTo: .title2) private var size: CGFloat = 36

    init(isWrist: Bool, size: CGFloat = 36) {
        self.isWrist = isWrist
        _size = ScaledMetric(wrappedValue: size, relativeTo: .title2)
    }

    var body: some View {
        Group {
            if isWrist {
                WristMonitorGlyph(size: size)
            } else {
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
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 44
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28).stroke(lineWidth: max(1.5, size / 14))
            Harpoons()
                .stroke(style: StrokeStyle(lineWidth: max(1.5, size / 16), lineCap: .round, lineJoin: .round))
                .padding(size * 0.22)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Transfer button ⇌")
    }
}

struct Harpoons: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var p = Path()
        p.move(to: pt(0, 0.34)); p.addLine(to: pt(1, 0.34)); p.addLine(to: pt(0.7, 0.06))
        p.move(to: pt(1, 0.66)); p.addLine(to: pt(0, 0.66)); p.addLine(to: pt(0.3, 0.94))
        return p
    }
}

/// Full-width, at least 56 pt tall.
struct BigButtonStyle: ButtonStyle {
    var prominent = true
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 56

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .padding(.horizontal, 12)
            .foregroundStyle(prominent ? Color.white : Color.accentColor)
            .background(RoundedRectangle(cornerRadius: 14).fill(prominent ? Color.accentColor : Color.accentColor.opacity(0.12)))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// `128 / 82 mmHg`, `Pulse 72 /min`, date. Large and readable; no color judgement on the values.
struct ReadingNumbers: View {
    let systolic: Int
    let diastolic: Int
    let pulse: Int?
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { pressure; unit }
                VStack(alignment: .leading, spacing: 0) { pressure; unit }
            }
            if let pulse {
                Text("Pulse \(pulse) /min").font(.body)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var pressure: some View {
        Text("\(systolic) / \(diastolic)")
            .font(.system(large ? .largeTitle : .title, design: .rounded).weight(.bold))
            .monospacedDigit()
    }

    private var unit: some View { Text("mmHg").font(.body).foregroundStyle(.secondary) }

    private var accessibilityText: String {
        var text = "\(systolic) over \(diastolic) millimeters of mercury"
        if let pulse { text += ", pulse \(pulse) per minute" }
        return text
    }
}

/// Steps with a check mark when done, a spinner while running, and a short detail ("64 of 100").
struct ProgressChecklist: View {
    let steps: [AppModel.ProgressStep]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(steps) { step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    icon(step.state).frame(minWidth: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).font(.title3.weight(step.state == .active ? .semibold : .regular))
                        if let detail = step.detail {
                            Text(detail).font(.body).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                .foregroundStyle(step.state == .pending ? Color.secondary : Color.primary)
                .accessibilityElement(children: .combine)
                .accessibilityValue(stateText(step.state))
            }
        }
        .animation(.default, value: steps)
    }

    @ViewBuilder private func icon(_ state: AppModel.ProgressStep.State) -> some View {
        switch state {
        case .pending: Image(systemName: "circle").foregroundStyle(.secondary)
        case .active: ProgressView()
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    private func stateText(_ state: AppModel.ProgressStep.State) -> String {
        switch state {
        case .pending: "not started"
        case .active: "in progress"
        case .done: "done"
        case .failed: "failed"
        }
    }
}

/// Plain-words result of a read: what was copied and why nothing may be new.
struct ReadSummaryView: View {
    let summary: AppModel.ReadSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline).font(.title2.bold())
            ForEach(lines, id: \.self) { Text($0).font(.body) }
        }
        .accessibilityElement(children: .combine)
    }

    private var headline: String {
        switch summary.newDated {
        case 0: "Done. No new readings."
        case 1: "Done. 1 new reading."
        default: "Done. \(summary.newDated) new readings."
        }
    }

    private var lines: [String] {
        var out = ["We copied \(summary.copied) readings from the monitor's memory."]
        if summary.newUndated > 0 {
            out.append("\(summary.newUndated) of them have no date, because they were taken before the monitor's clock was set. You can find them under All Readings.")
        }
        if summary.newDated == 0 && summary.newUndated == 0 {
            out.append("You already have all of them in this app.")
        }
        if summary.newOther > 0 {
            out.append("\(summary.newOther) belong to the other user on the monitor.")
        }
        if summary.newUndated > 0 || summary.newDated == 0 {
            out.append("New measurements will have the right date and time.")
        }
        return out
    }
}

struct ReadingFlagsView: View {
    let flags: Reading.Flags
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if flags.contains(.irregularHeartbeat) {
                Label("Irregular heartbeat symbol", systemImage: "waveform.path.ecg")
            }
            if flags.contains(.bodyMovement) {
                Label("Moved during measurement", systemImage: "figure.walk.motion")
            }
            if flags.contains(.cuffTooLoose) {
                Label("Cuff was loose", systemImage: "exclamationmark.circle")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.primary)
    }
}

struct ReadingRow: View {
    let reading: StoredReading
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ReadingNumbers(systolic: reading.systolic, diastolic: reading.diastolic, pulse: reading.pulse)
            if let date = reading.measuredAt {
                Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            ReadingFlagsView(flags: reading.flags)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

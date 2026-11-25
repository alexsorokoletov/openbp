// Copyright 2026 openbp contributors. SPDX-License-Identifier: Apache-2.0
import BPKit
import SwiftUI

/// A PDF for a doctor: both charts, category counts and a table of measurements.
@MainActor
enum ReportPDF {
    static func make(_ report: ChartReport) -> URL? {
        guard !report.points.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appending(path: "Blood Pressure \(report.window.days) days.pdf")
        let page = CGSize(width: 612, height: 792) // US Letter, points
        let content = ReportPage(report: report)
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
    let report: ChartReport

    var body: some View {
        let points = report.points, from = report.window.from, to = report.window.to
        VStack(alignment: .leading, spacing: 16) {
            Text("Blood pressure measurements").font(.title.bold())
            Text("\(from.formatted(date: .abbreviated, time: .omitted)) – \(to.formatted(date: .abbreviated, time: .omitted)) · \(points.count) measurements")
                .font(.headline)
            HomeAverageBlock(result: report.home)
            // Printed: no tap hints or tap targets; numbers on the bars when they fit.
            BPRangeBarChart(points: points, from: from, to: to, interactive: false)
            CategorySummaryBar(points: points, selected: nil)
            if !report.insights.isEmpty { InsightsView(insights: report.insights) }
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
                        Text(p.category.name)
                    }
                }
            }
            .font(.caption)
            Text("Each measurement is the average of the readings taken within \(MeasurementSession.gapMinutes) minutes; readings marked as bad measurements are left out. Categories: American Heart Association (2017), not a diagnosis.")
                .font(.caption2)
            Text(Disclaimer.text).font(.caption2).foregroundStyle(.secondary)
        }
        .foregroundStyle(.black)
        .background(Color.white)
    }
}

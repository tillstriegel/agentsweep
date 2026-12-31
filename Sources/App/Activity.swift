import SwiftUI

struct ActivityView: View {
    @Bindable var model: SweepModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Storage activity", back: { model.screen = .overview }) {
                AgentScanButton(model: model)
            }
            Picker("Compare scans", selection: $model.compareDays) {
                Text("Since last scan").tag(false)
                Text("Past 30 days").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented).padding(16)
            if let before = model.activityBaseline, let current = model.history.days.last {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        let difference = current.total - before.total
                        VStack(alignment: .leading, spacing: 6) {
                            Text(difference == 0 ? "No change" : signedSize(difference))
                                .font(.system(size: 28, weight: .semibold, design: .rounded))
                            Text("\(stamp(before.date)) to \(stamp(current.date))").hint()
                            if model.compareDays && model.history.days.count >= 3 {
                                TrendLine(days: model.history.days).frame(height: 62).padding(.top, 8)
                            }
                            HStack {
                                Text("Before \(sizeText(before.total))")
                                Spacer()
                                Text("Latest \(sizeText(current.total))")
                            }
                            .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        }
                        .padding(14).card()
                        SectionLabel("Change by source")
                        let agents = Agent.allCases.filter { before.bytes(for: $0) > 0 || current.bytes(for: $0) > 0 }
                            .sorted { abs(current.bytes(for: $0) - before.bytes(for: $0))
                                      > abs(current.bytes(for: $1) - before.bytes(for: $1)) }
                        VStack(spacing: 0) {
                            ForEach(agents) { agent in
                                sourceRow(agent, before: before, current: current)
                                if agent != agents.last { Hairline().padding(.leading, 44) }
                            }
                        }.card()
                    }
                    .padding(.horizontal, 16).padding(.bottom, 12)
                }
            } else {
                Placeholder(symbol: "chart.xyaxis.line",
                            title: model.compareDays ? "Daily totals will appear here" : "Waiting for a second scan",
                            message: model.compareDays
                            ? "Compare the latest complete scan on each day. Check back after another day of scans."
                            : "Complete two scans to see which sources grew. You can scan again with the refresh button.")
            }
            Hairline()
            Text(status).hint().padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var status: String {
        switch model.scan {
        case .scanning(let progress): return progress
        case .stopped: return "Scan stopped. Activity only includes complete scans."
        case .failed: return "Scan failed. Scan again to update your activity."
        case .idle: break
        }
        if model.historySaveFailed { return "Could not save this measurement on this Mac." }
        if model.inventory?.incomplete.isEmpty == false {
            return "The latest scan was incomplete. Open Partial scan on the Agents tab to see which folders were skipped."
        }
        return "Only complete scans count. Daily totals stay on this Mac for up to 30 days."
    }

    @ViewBuilder private func sourceRow(_ agent: Agent, before: Measurement, current: Measurement) -> some View {
        let delta = current.bytes(for: agent) - before.bytes(for: agent)
        let available = model.activityMatchesScan && current.bytes(for: agent) > 0
        let row = HStack(spacing: 9) {
            AgentIcon(agent: agent, size: 23)
            Text(agent.rawValue).lineLimit(1)
            Spacer()
            Text(delta == 0 ? "—" : signedSize(delta))
                .monospacedDigit().foregroundStyle(delta < 0 ? Theme.teal : .primary)
            if available {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).frame(height: 42).contentShape(Rectangle())
        if available {
            Button { model.screen = .details(agent, fromActivity: true) } label: { row }
                .buttonStyle(.plain)
                .help("Inspect changes and current folders")
        } else {
            row
        }
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

private struct TrendLine: View {
    let days: [Measurement]

    var body: some View {
        Canvas { context, size in
            guard let start = days.first?.date, let end = days.last?.date, end > start,
                  let minimum = days.map(\.total).min(), let maximum = days.map(\.total).max() else { return }
            let points = days.map { sample in
                let time = sample.date.timeIntervalSince(start) / end.timeIntervalSince(start)
                let fraction = minimum == maximum ? 0.5 : CGFloat(sample.total - minimum) / CGFloat(maximum - minimum)
                return CGPoint(x: 3 + (size.width - 6) * time, y: 3 + (size.height - 6) * (1 - fraction))
            }
            var line = Path()
            line.addLines(points)
            context.stroke(line, with: .color(Theme.cache), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            for point in points {
                let dot = CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: dot), with: .color(Theme.teal))
            }
        }
        .accessibilityLabel("Daily storage, \(days.count) measurements")
    }
}

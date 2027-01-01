import SwiftUI

struct AgentScanButton: View {
    let model: SweepModel

    var body: some View {
        if case .scanning(let progress) = model.scan {
            IconButton(symbol: "stop.circle", label: "Stop agent scan") { model.stopScan() }
                .accessibilityValue(progress)
                .keyboardShortcut(".")
        } else {
            IconButton(symbol: "arrow.clockwise", label: "Scan now") { model.refresh() }
                .keyboardShortcut("r")
        }
    }
}

struct DashboardHeader: View {
    let model: SweepModel
    let development: Bool

    var body: some View {
        let dev = model.development
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(nsImage: Artwork.image(size: 28))
                Text("AgentSweep").font(.system(size: 16, weight: .semibold))
                Spacer()
                if development {
                    if dev.scanStatus != nil {
                        IconButton(symbol: "stop.circle", label: "Stop scan") { dev.stop() }
                    } else {
                        IconButton(symbol: "arrow.clockwise", label: "Scan development folders") { dev.scan() }
                            .keyboardShortcut("r")
                    }
                } else {
                    IconButton(symbol: "chart.xyaxis.line", label: "Storage activity") { model.showActivity() }
                    AgentScanButton(model: model)
                }
                IconButton(symbol: "gearshape", label: "Settings") {
                    model.screen = .settings(fromDevelopment: development)
                }
                .keyboardShortcut(",")
            }
            .padding(.horizontal, 15)
            .frame(height: 49)
            Picker("Storage", selection: Binding(get: { development }, set: { choice in
                model.screen = choice ? .development : .overview
                if choice && dev.inventory == nil && dev.scanStatus == nil { dev.scan() }
            })) {
                Text("Agents").tag(false)
                Text("Development").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 17)
            .padding(.bottom, 11)
        }
    }
}

struct Overview: View {
    let model: SweepModel
    let compact: Bool

    var body: some View {
        VStack(spacing: 0) {
            DashboardHeader(model: model, development: false)

            if let inventory = model.inventory {
                if !compact || inventory.agents.isEmpty { summary(inventory) }
                if inventory.agents.isEmpty {
                    if case .scanning(let progress) = model.scan {
                        Placeholder(symbol: "magnifyingglass", title: "Checking storage", message: progress)
                    } else if !inventory.incomplete.isEmpty {
                        Placeholder(symbol: "folder.badge.questionmark", title: "No files measured",
                                    message: "Some locations could not be checked. Open Partial scan to see which ones.")
                    } else {
                        Placeholder(symbol: "tray", title: "No files found",
                                    message: "No files were found in supported folders.")
                    }
                } else {
                    ScrollView {
                        if compact { VStack(spacing: 0) { summary(inventory) } }
                        LazyVStack(spacing: 0) {
                            ForEach(inventory.agents) { entry in
                                AgentRow(usage: entry, eligible: model.cacheByAgent[entry.agent] ?? Space()) {
                                    model.screen = .details(entry.agent)
                                }
                                if entry.id != inventory.agents.last?.id { Hairline().padding(.leading, 50) }
                            }
                        }
                        .card()
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                }
                Hairline()
                VStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill").font(.system(size: 10))
                        Text("Logs & chats locked").font(.system(size: 12))
                        Spacer()
                        AgeMenu(model: model)
                    }
                    .foregroundStyle(.secondary)
                    PrimaryAction(title: "Review cleanup",
                                  detail: model.cacheTotal.count > 0 ? sizeText(model.cacheTotal.bytes) : nil) {
                        model.beginReview()
                    }
                    .disabled(model.scan == .failed || inventory.agents.isEmpty)
                    .help("Review older caches. Logs and chats need separate approval.")
                }
                .padding(.horizontal, 17)
                .padding(.top, 12)
                .padding(.bottom, 16)
            } else {
                switch model.scan {
                case .failed:
                    Placeholder(symbol: "externaldrive.badge.exclamationmark", title: "Can’t scan this home folder",
                                message: "Check that the folder is available on a local disk and try again.")
                    PrimaryAction(title: "Try again") { model.refresh() }.padding(17)
                case .stopped:
                    Placeholder(symbol: "stop.circle", title: "Scan stopped",
                                message: "Start a new scan to measure agent storage. No files have been moved.")
                    PrimaryAction(title: "Scan again") { model.refresh() }.padding(17)
                case .scanning(let progress):
                    Placeholder(symbol: "magnifyingglass", title: "Checking agent storage", message: progress)
                    Text("Only file names and metadata are checked.").hint().padding(18)
                case .idle:
                    PrimaryAction(title: "Scan now") { model.refresh() }.padding(17)
                }
            }
        }
    }

    @ViewBuilder private func summary(_ inventory: Inventory) -> some View {
        StorageSummary(usage: inventory.usage, freeBytes: inventory.freeBytes, partial: model.measuringOther,
                       change: model.change, compact: compact)
            .padding(.horizontal, 19).padding(.top, 4).padding(.bottom, compact ? 9 : 17)
        Hairline()
        HStack {
            SectionLabel(inventory.agents.count == 1 ? "1 source" : "\(inventory.agents.count) sources")
            Spacer()
            switch model.scan {
            case .failed:
                Text("Scan failed · Showing last scan").foregroundStyle(.orange)
            case .stopped:
                Text("Stopped · Showing last scan").foregroundStyle(.secondary)
            case .scanning(let progress):
                Text(progress).foregroundStyle(.secondary).monospacedDigit()
            case .idle where !inventory.incomplete.isEmpty:
                Button {
                    model.screen = .limits
                } label: {
                    Label("Partial scan", systemImage: "exclamationmark.triangle")
                }
                .foregroundStyle(.orange).buttonStyle(.plain)
            case .idle:
                Text("Scanned \(inventory.date.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11)).padding(.horizontal, 20).padding(.vertical, compact ? 7 : 11)
    }
}

struct Placeholder: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 31, weight: .light)).foregroundStyle(Theme.teal)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(message).hint().multilineTextAlignment(.center)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StorageSummary: View {
    let usage: Breakdown
    var freeBytes: Int64? = nil
    var partial = false
    var change: Int64? = nil
    var comparisonDate: Date? = nil
    var categoryChanges: [Int64]? = nil
    var compact = false

    var body: some View {
        let chart = StorageChart(labels: ["Caches", "Logs & chats", "View only"],
                                 sizes: [usage.caches.bytes, usage.history.bytes, usage.other.bytes], changes: categoryChanges)
        if compact {
            let note = partial ? "Measured so far" : freeBytes.map { sizeText($0) + " free" } ?? fileCount(usage.total.count)
            CompactSummary(total: usage.total.bytes, note: note, chart: chart)
        } else {
            details(chart)
        }
    }

    private func details(_ chart: StorageChart) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sizeText(usage.total.bytes))
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(partial ? "Measured so far" : "\(fileCount(usage.total.count)) tracked")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    if let freeBytes {
                        Label("\(sizeText(freeBytes)) free", systemImage: "internaldrive")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(freeBytes < 5_000_000_000 ? Color.orange : .secondary)
                            .help("Available on the home volume at scan time")
                    }
                    if let change, let comparisonDate {
                        Text(change == 0 ? "No net change" : signedSize(change))
                            .font(.system(size: 13, weight: .medium)).monospacedDigit()
                        Text("Since \(comparisonDate.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    } else if let change, abs(change) >= 1_000_000 {
                        Text("\(change < 0 ? "−" : "+")\(sizeText(abs(change))) since last scan")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }

            chart
        }
    }
}

struct CompactSummary: View {
    let total: Int64
    let note: String
    let chart: StorageChart

    var body: some View {
        DisclosureGroup {
            VStack(spacing: 10) { chart }.padding(.vertical, 8)
        } label: {
            HStack {
                Text(sizeText(total)).font(.system(size: 19, weight: .semibold, design: .rounded))
                Spacer()
                Text(note).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .help("Show the storage breakdown")
    }
}

struct StorageChart: View {
    let labels: [String]
    let sizes: [Int64]
    var changes: [Int64]? = nil
    private let colors = [Theme.cache, Theme.history, Theme.other]

    var body: some View {
        let total = sizes.reduce(0, +)
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(sizes.indices, id: \.self) { i in
                    colors[i].frame(width: geo.size.width * CGFloat(sizes[i]) / CGFloat(max(total, 1)))
                }
            }
            .clipShape(Capsule())
        }.frame(height: 10).accessibilityHidden(true)
        HStack(spacing: 4) {
            ForEach(labels.indices, id: \.self) { i in
                if i != 0 { Spacer(minLength: 3) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Circle().fill(colors[i]).frame(width: 7, height: 7)
                        Text(labels[i]).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Text(sizeText(sizes[i])).font(.system(size: 13, weight: .semibold)).padding(.leading, 12)
                    if let changes {
                        Text(changes[i] == 0 ? "No change" : signedSize(changes[i]))
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                            .padding(.leading, 12)
                    }
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

private struct AgentRow: View {
    let usage: AgentUsage
    let eligible: Space
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                AgentIcon(agent: usage.agent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(usage.agent.rawValue).font(.system(size: 13, weight: .medium))
                    if eligible.count > 0 {
                        Text("\(sizeText(eligible.bytes)) in older caches").foregroundStyle(Theme.teal)
                    } else if usage.usage.history.count > 0 {
                        Text("\(sizeText(usage.usage.history.bytes)) in logs & chats").foregroundStyle(.secondary)
                    } else if usage.usage.caches.count > 0 {
                        Text("Recent caches").foregroundStyle(.secondary)
                    } else {
                        Text("View only").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11))
                .lineLimit(1)
                Spacer()
                Text(sizeText(usage.usage.total.bytes)).monospacedDigit().font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).frame(height: 53)
            .background(hovered ? Theme.subtle : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

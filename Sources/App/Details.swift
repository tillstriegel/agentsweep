import SwiftUI

struct AgentDetails: View {
    let model: SweepModel
    let entry: AgentUsage
    let fromActivity: Bool

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(entry.agent.rawValue) { model.screen = fromActivity ? .activity : .overview } trailing: {
                AgentIcon(agent: entry.agent, size: 25)
            }
            ScrollView {
                let before = fromActivity && model.activityMatchesScan ? model.activityBaseline : nil
                StorageSummary(usage: entry.usage, partial: model.measuringOther,
                               change: before.map { entry.usage.total.bytes - $0.bytes(for: entry.agent) },
                               comparisonDate: before?.date,
                               categoryChanges: before.flatMap { model.history.days.last?.changes(for: entry.agent, since: $0) })
                    .padding(.horizontal, 19).padding(.vertical, 15)
                Hairline()
                HStack {
                    SectionLabel("Folders and files")
                    Spacer()
                    Text("Show in Finder").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 19).padding(.vertical, 11)
                LazyVStack(spacing: 0) {
                    ForEach(entry.locations) { location in
                        LocationRow(model: model, location: location)
                        if entry.locations.last?.id != location.id { Hairline().padding(.leading, 12) }
                    }
                }
                .card().padding(.horizontal, 16).padding(.bottom, 12)
            }
            Hairline()
            VStack(spacing: 9) {
                if [.codex, .hermes, .browsers].contains(entry.agent) {
                    Button {
                        model.screen = .development
                        if model.development.inventory == nil { model.development.scan() }
                    } label: {
                        Label("Check development storage", systemImage: "hammer")
                    }.buttonStyle(.plain).foregroundStyle(Theme.teal)
                }
                if entry.usage.caches.count + entry.usage.history.count > 0 {
                    AgeMenu(model: model)
                    let space = model.cacheByAgent[entry.agent] ?? Space()
                    PrimaryAction(title: "Review \(entry.agent.rawValue)",
                                  detail: space.count > 0 ? sizeText(space.bytes) : nil) {
                        model.beginReview(agent: entry.agent)
                    }
                    .disabled(model.scan == .failed)
                } else {
                    Label("The agent review keeps these files in place.", systemImage: "lock")
                        .hint()
                }
            }
            .padding(16)
        }
    }
}

private struct LocationRow: View {
    let model: SweepModel
    let location: Location

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(location.source.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if location.incomplete {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if location.usage.history.count > 0 {
                        Image(systemName: "lock.fill").foregroundStyle(Theme.history).font(.system(size: 10))
                    }
                    Spacer()
                    Text(sizeText(location.usage.total.bytes)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                }
                Text("~/" + location.source.root).truncationMode(.middle).lineLimit(1)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                let space = location.items.filter {
                    model.retention.permits($0.kind, modified: $0.fingerprint.modified, at: model.inventory?.date ?? Date())
                }.space
                if location.items.isEmpty {
                    Text("View only").foregroundStyle(.secondary)
                } else if location.usage.history.count > 0 {
                    Text("\(sizeText(space.bytes)) older than \(daysText(model.retention.historyDays)) · Locked")
                        .foregroundStyle(Theme.history)
                } else {
                    Text("\(sizeText(space.bytes)) older than \(daysText(model.retention.days))").foregroundStyle(Theme.teal)
                }
            }
            .font(.system(size: 11))
            .help("~/" + location.source.root)
            IconButton(symbol: "folder", label: "Reveal \(location.source.title) in Finder") {
                model.reveal(location.source.root)
            }
        }
        .padding(.leading, 12).padding(.trailing, 7).padding(.vertical, 9)
    }
}

struct LimitsView: View {
    let model: SweepModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Partial scan", back: { model.screen = .overview })
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Some locations could not be fully measured. They may be linked, offline or inaccessible. Totals only include files AgentSweep could check.").hint()
                    ForEach(model.inventory?.incomplete ?? []) { source in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.agent.rawValue + " · " + source.title).fontWeight(.medium)
                            Text("~/" + source.root).hint().textSelection(.enabled)
                        }
                    }
                    Text("If a folder is temporarily unavailable, make it available in Finder and scan again. You can leave private folders out and keep using the measured results.").hint()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            Hairline()
            PrimaryAction(title: "Scan again", symbol: "arrow.clockwise") {
                model.screen = .overview
                model.refresh()
            }
            .padding(16)
        }
    }
}

struct SettingsView: View {
    @Bindable var model: SweepModel
    let fromDevelopment: Bool

    static var versionLabel: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return "AgentSweep" }
        return "AgentSweep " + version
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Settings", back: { model.screen = fromDevelopment ? .development : .overview })
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    VStack(alignment: .leading, spacing: 13) {
                        HStack {
                            Text("Scan while open")
                            Spacer()
                            Picker("Scan frequency", selection: $model.intervalMinutes) {
                                Text("Every 15 minutes").tag(15)
                                Text("Every hour").tag(60)
                                Text("Every 6 hours").tag(360)
                                Text("Daily").tag(1440)
                                Text("Manually").tag(0)
                            }
                            .labelsHidden().fixedSize()
                        }
                        Hairline()
                        HStack {
                            Text("Review caches")
                            Spacer()
                            AgeMenu(model: model)
                        }
                        Hairline()
                        Toggle("Show agent cache size in menu bar", isOn: $model.menuSize)
                            .toggleStyle(.switch).controlSize(.small)
                    }
                    .padding(14).card()
                    VStack(alignment: .leading, spacing: 12) {
                        Label("How cleanup works", systemImage: "lock.shield").fontWeight(.semibold)
                        Button("Replay setup tour") { model.showOnboarding() }
                        Text("AgentSweep saves settings, added folders and up to 30 days of agent size totals on this Mac.")
                        Text("Logs and chats need your permission for each review. They must be older than \(daysText(model.retention.historyDays)). Shared history files and databases stay in place.")
                        Text("Development checks use local file contents and installed tools to verify rebuilds. Shared disk blocks can affect size estimates.")
                        Text("Confirmed files go to Trash. AgentSweep never empties it. Docker, uv and pnpm require separate approval to prune directly.")
                    }
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                }
                .padding(16)
            }
            Hairline()
            HStack {
                Text(Self.versionLabel).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                if let check = model.checkForUpdates {
                    Button("Check for Updates…", action: check).fixedSize()
                }
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .accessibilityLabel("Quit AgentSweep").keyboardShortcut("q")
            }
            .padding(16)
        }
    }
}

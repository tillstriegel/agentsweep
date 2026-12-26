import SwiftUI

struct DevView: View {
    let model: SweepModel
    private var dev: DevModel { model.development }

    var body: some View {
        switch dev.page {
        case .overview: dashboard
        case .folders: DevFolders(model: model)
        case .batch(let kind): DevBatch(model: model, kind: kind, confirming: false)
        case .batchConfirm(let kind): DevBatch(model: model, kind: kind, confirming: true)
        case .group(let kind):
            if let group = dev.groups.first(where: { $0.kind == kind }) {
                DevList(model: model, group: group)
            } else { dashboard }
        case .detail(let item): DevDetail(model: model, item: item)
        case .contents:
            if let plan = dev.plan { DevContents(dev: dev, plan: plan) }
        case .confirm:
            if let plan = dev.plan { DevConfirmation(model: model, plan: plan) }
        case .executing:
            VStack(spacing: 10) {
                ProgressView()
                Text(dev.completed == 0 ? "Checking the selection again…" : "\(fileCount(dev.completed)) processed")
                    .fontWeight(.medium)
                Text("Keep the affected tools closed.").hint()
            }.frame(maxHeight: .infinity)
        case .result(let outcome): DevReceipt(model: model, outcome: outcome)
        }
    }

    private var dashboard: some View {
        VStack(spacing: 0) {
            DashboardHeader(model: model, development: true)
            if let status = dev.scanStatus {
                VStack(spacing: 13) {
                    ProgressView().controlSize(.regular)
                    Text("Measuring development storage").font(.system(size: 15, weight: .semibold))
                    Text(status).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Text("\(dev.count.formatted()) locations found").monospacedDigit().foregroundStyle(Theme.teal)
                    Text("You can close the panel while the scan runs.").hint()
                    Button("Stop scan") { dev.stop() }.padding(.top, 6)
                }
                .padding(22).frame(maxHeight: .infinity)
            } else if let inventory = dev.inventory {
                summary(inventory)
                Hairline()
                HStack {
                    SectionLabel("\(dev.groups.count) types")
                    Spacer()
                    if inventory.incomplete > 0 {
                        Text("\(inventory.incomplete) incomplete").foregroundStyle(.orange)
                    }
                    Text("Scanned \(inventory.date.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(.secondary)
                }.font(.system(size: 11)).padding(.horizontal, 20).padding(.vertical, 11)
                if dev.groups.isEmpty {
                    Placeholder(symbol: "folder", title: "No build folders found", message: "Add a project folder to expand the scan.")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(dev.groups) { group in
                                DevRow(symbol: group.kind.icon, title: group.kind.rawValue,
                                       subtitle: locations(group), size: group.space.bytes) {
                                    dev.filter = ""
                                    dev.checkableOnly = false
                                    dev.openGroup(group.kind)
                                }
                                if group.id != dev.groups.last?.id { Hairline().padding(.leading, 50) }
                            }
                        }.card().padding(.horizontal, 16)
                        Text(inventory.dockerStatus).hint().padding(12)
                    }
                }
            } else {
                Placeholder(symbol: "hammer", title: "Development storage",
                            message: "Find build output, installed dependencies, tool caches and Docker build records.")
                PrimaryAction(title: "Scan development folders", symbol: "magnifyingglass") { dev.scan() }
                    .padding(17)
            }
            Hairline()
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Button { dev.page = .folders } label: { Label("Scan folders", systemImage: "folder") }
                        .buttonStyle(.plain).foregroundStyle(Theme.teal)
                    Spacer()
                    AgeMenu(model: model)
                }
                if let message = dev.message { Text(message).hint() }
                else { Text("Some locations also appear under Agents. Select a type to check what you can rebuild.").hint() }
            }
            .padding(.horizontal, 19).padding(.vertical, 14)
        }
    }

    private func locations(_ group: DevGroup) -> String {
        if group.kind == .docker { return group.items.count == 1 ? "1 record" : "\(group.items.count.formatted()) records" }
        if group.items.count == 1 { return "~/" + group.items[0].path }
        return "\(group.items.count.formatted()) folders"
    }

    private func summary(_ inventory: DevInventory) -> some View {
        let splits = dev.groups.reduce(into: [Int64](repeating: 0, count: 3)) { parts, group in
            switch group.kind {
            case .node, .environment: parts[0] += group.space.bytes
            case .bytecode, .swift, .dist, .next, .target, .gradleBuild, .xcode: parts[1] += group.space.bytes
            default: parts[2] += group.space.bytes
            }
        }
        let total = splits.reduce(0, +)
        let labels = ["Dependencies", "Builds", "Tool caches"]
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(sizeText(total)).font(.system(size: 34, weight: .semibold, design: .rounded))
                Text("Measured across \(inventory.items.count.formatted()) locations")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            StorageChart(labels: labels, sizes: splits)
        }.padding(.horizontal, 19).padding(.top, 3).padding(.bottom, 15)
    }
}

private struct DevRow: View {
    let symbol: String
    let title: String
    let subtitle: String
    let size: Int64
    var protected = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(protected ? Color.secondary : Theme.teal)
                    .frame(width: 28, height: 28)
                    .background((protected ? Color.secondary : Theme.teal).opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 3)
                Text(sizeText(size)).monospacedDigit().fontWeight(.medium).fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).frame(height: 53)
            .background(hovered ? Theme.subtle : .clear).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
    }
}

private struct DevList: View {
    let model: SweepModel
    let group: DevGroup

    var body: some View {
        @Bindable var dev = model.development
        let now = Date()
        let visible = group.items.filter { item in
            (!dev.checkableOnly || item.protection(at: now, retention: model.retention) == nil) &&
                (dev.filter.isEmpty || item.path.localizedCaseInsensitiveContains(dev.filter))
        }
        VStack(spacing: 0) {
            PageHeader(group.kind.rawValue, back: { dev.page = .overview }) { AgeMenu(model: model) }
            VStack(alignment: .leading, spacing: 10) {
                TextField(group.kind == .docker ? "Find a record" : "Find a project or path", text: $dev.filter)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Toggle("Ready to check", isOn: $dev.checkableOnly).toggleStyle(.checkbox)
                    Spacer()
                    Text("\(visible.count.formatted()) of \(group.items.count.formatted())").foregroundStyle(.secondary)
                }.font(.system(size: 12))
            }.padding(16)
            if visible.isEmpty {
                Placeholder(symbol: "magnifyingglass", title: "No matches",
                            message: "Clear the filter to see all measured locations.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { item in
                            let blocked = item.protection(at: now, retention: model.retention) != nil
                            DevRow(symbol: blocked ? "lock" : item.kind.icon, title: item.displayName,
                                   subtitle: item.displayPath, size: item.space.bytes, protected: blocked) {
                                dev.openItem(item)
                            }
                            if item.id != visible.last?.id { Hairline().padding(.leading, 50) }
                        }
                    }.card().padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
            Hairline()
            if (group.kind.batchFiles || group.kind.compareProjects) && visible.count > 1 {
                PrimaryAction(title: group.kind.batchFiles ? "Verify matching folders" : "Find matching rebuilds",
                              symbol: "checkmark.shield") {
                    dev.verifyVisible(visible, retention: model.retention)
                }
                .disabled(!visible.contains { $0.protection(at: now, retention: model.retention) == nil })
                .padding(16)
            } else {
                Text("A lock means the location is protected. Open a row to see the reason or check its rebuild inputs.")
                    .hint().padding(16)
            }
        }
    }
}

extension DevArtifact {
    var displayPath: String { kind == .docker ? path : "~/" + path }
    var displayName: String {
        if kind == .docker { return "Build record " + String(path.prefix(10)) }
        if DevRoots.stores[path] != nil { return (path as NSString).lastPathComponent }
        let parent = (path as NSString).deletingLastPathComponent
        return (parent as NSString).lastPathComponent
    }
}

private struct DevFolders: View {
    let model: SweepModel

    var body: some View {
        @Bindable var dev = model.development
        VStack(spacing: 0) {
            PageHeader("Scan folders", back: { dev.message = nil; dev.page = .overview })
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Toggle("Repeat with agent scans", isOn: $dev.autoScan).toggleStyle(.switch).controlSize(.small)
                    Text("AgentSweep checks project folders up to 16 levels deep. It skips symbolic links, hidden projects and external volumes.").hint()
                    if !dev.roots.isEmpty {
                        SectionLabel("Added folders")
                        ForEach(dev.roots, id: \.self) { root in
                            HStack {
                                Text("~/" + root).lineLimit(2).truncationMode(.middle)
                                Spacer()
                                IconButton(symbol: "minus.circle", label: "Stop scanning this folder") {
                                    dev.updateRoots(removing: root)
                                }.disabled(dev.scanStatus != nil)
                            }
                        }
                    }
                    SectionLabel("Project locations")
                    Text(DevRoots.projects.map { "~/" + $0 }.joined(separator: "\n"))
                        .font(.system(size: 12, design: .monospaced)).textSelection(.enabled).lineSpacing(4)
                    SectionLabel("Shared tools")
                    Text("Xcode, Gradle, Cargo, npm, pip, uv, pnpm, Playwright and the local Docker Desktop builder. AgentSweep never starts Docker.").hint()
                    DisclosureGroup("Cache paths") {
                        Text(DevRoots.stores.keys.sorted().map { "~/" + $0 }.joined(separator: "\n"))
                            .font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineSpacing(4)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(19)
            }
            Hairline()
            if let message = dev.message { Text(message).hint().padding(.horizontal, 17).padding(.top, 10) }
            PrimaryAction(title: "Add project folder", symbol: "folder.badge.plus") { dev.updateRoots() }
                .disabled(dev.scanStatus != nil).padding(16)
        }
    }
}

private struct DevBatch: View {
    let model: SweepModel
    let kind: DevKind
    let confirming: Bool

    var body: some View {
        @Bindable var dev = model.development
        let plans = confirming ? dev.selectedPlans : dev.batch
        let total = dev.selectedPlans.reduce(Space()) { $0 + $1.space }
        VStack(spacing: 0) {
            PageHeader(confirming ? "Confirm cleanup" : (kind.batchFiles ? "Verified files" : "Matching rebuilds"), back: {
                dev.acknowledged = false
                if confirming { dev.page = .batch(kind) }
                else { dev.openGroup(kind) }
            })
            if dev.checking {
                VStack(spacing: 12) {
                    ProgressView(value: Double(dev.completed), total: Double(dev.batchCount))
                    Text("Checked \(dev.completed.formatted()) of \(dev.batchCount.formatted()) folders")
                        .monospacedDigit().fontWeight(.medium)
                    Text(kind == .bytecode ? "Python compares a fresh compilation in memory with each cached file." :
                            (kind == .swift ? "Checking cached modules against the installed SDK." :
                             "Comparing project inputs and output with other local builds."))
                        .hint().multilineTextAlignment(.center)
                    Button("Stop and review matches") { dev.stopBatchCheck() }
                }.padding(24).frame(maxHeight: .infinity)
            } else if plans.isEmpty && kind.compareProjects {
                Placeholder(symbol: "lock", title: "No matching builds found",
                            message: "No independent copy matched in the scan. You can open a folder and choose a separate build to check it.")
            } else if plans.isEmpty {
                Placeholder(symbol: "lock", title: "No verified files",
                            message: "None of the \(dev.completed.formatted()) checked folders contained older files with verified inputs.")
            } else if kind.compareProjects {
                Text("Open a folder to review its matching copy. Only one folder can move at a time.")
                    .hint().padding(17)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(plans, id: \.item.path) { entry in
                            DevRow(symbol: "checkmark.shield", title: entry.item.displayName,
                                   subtitle: entry.item.displayPath, size: entry.space.bytes) { dev.inspect(entry) }
                            if entry.item.path != plans.last?.item.path { Hairline().padding(.leading, 50) }
                        }
                    }.card().padding(.horizontal, 16).padding(.bottom, 12)
                }
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    if confirming {
                        Text("\(fileCount(total.count)) · \(sizeText(total.bytes))")
                            .font(.system(size: 21, weight: .semibold))
                        Text("Only the verified files in these folders will move. The source files and folders stay in place.").hint()
                    } else {
                        HStack {
                            SectionLabel("\(plans.count.formatted()) of \(dev.completed.formatted()) checked folders")
                            Spacer()
                            Button(dev.selected.count == plans.count ? "Clear all" : "Select all") {
                                dev.selected = dev.selected.count == plans.count ? [] : Set(plans.map(\.item.path))
                            }.buttonStyle(.plain).foregroundStyle(Theme.teal)
                        }
                        Text("Select folders to include their verified files. Open a row to inspect the file names.").hint()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(17)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(plans, id: \.item.path) { entry in
                            HStack(spacing: 9) {
                                if !confirming {
                                    Toggle("Include \(entry.item.displayName)", isOn: Binding(
                                        get: { dev.selected.contains(entry.item.path) },
                                        set: { include in
                                            if include { dev.selected.insert(entry.item.path) }
                                            else { dev.selected.remove(entry.item.path) }
                                        }
                                    )).labelsHidden().toggleStyle(.checkbox)
                                }
                                if confirming { row(entry) }
                                else {
                                    Button { dev.inspect(entry) } label: { row(entry) }.buttonStyle(.plain)
                                }
                            }.padding(12)
                            if entry.item.path != plans.last?.item.path { Hairline().padding(.leading, 14) }
                        }
                    }.card().padding(.horizontal, 16).padding(.bottom, 12)
                }
                Hairline()
                VStack(spacing: 12) {
                    if confirming {
                        Toggle("I’ve stopped affected builds and checked the selected folders.", isOn: $dev.acknowledged)
                            .toggleStyle(.checkbox).fixedSize(horizontal: false, vertical: true)
                        PrimaryAction(title: "Move to Trash", destructive: true, symbol: "trash") {
                            dev.confirmBatch(retention: model.retention)
                        }.disabled(!dev.acknowledged)
                    } else {
                        PrimaryAction(title: "Review selection", detail: sizeText(total.bytes)) {
                            dev.acknowledged = false
                            dev.page = .batchConfirm(kind)
                        }.disabled(dev.selected.isEmpty)
                    }
                }.padding(17)
            }
        }
    }

    private func row(_ entry: DevPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(fileCount(entry.space.count)).fontWeight(.medium)
                Spacer()
                Text(sizeText(entry.space.bytes)).monospacedDigit()
                if !confirming { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }
            Text(entry.item.displayPath).font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(confirming ? nil : 1).truncationMode(.middle)
        }.contentShape(Rectangle())
    }
}

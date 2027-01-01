import SwiftUI

struct DevView: View {
    let model: SweepModel
    let compact: Bool
    private var dev: DevModel { model.development }

    var body: some View {
        switch dev.page {
        case .overview: dashboard
        case .partial: DevPartialScan(dev: dev)
        case .folders: DevFolders(model: model)
        case .batch(let kind): DevBatch(model: model, kind: kind, confirming: false)
        case .batchConfirm(let kind): DevBatch(model: model, kind: kind, confirming: true)
        case .group(let kind):
            if let group = dev.groups.first(where: { $0.kind == kind }) {
                DevList(model: model, group: group)
            } else { dashboard }
        case .detail(let item): DevDetail(model: model, item: item)
        case .contents:
            if let plan = dev.plan { DevContents(model: model, plan: plan) }
        case .confirm:
            if let plan = dev.plan { DevConfirmation(model: model, plan: plan) }
        case .executing:
            VStack(spacing: 10) {
                if dev.canStopCleanup {
                    ProgressView(value: Double(dev.completed), total: Double(max(1, dev.actionCount)))
                        .padding(.horizontal, 28).tint(Theme.teal)
                } else { ProgressView() }
                Text(dev.completed == 0 ? "Checking the selection again…" : "\(fileCount(dev.completed)) processed")
                    .fontWeight(.medium)
                Text("Keep the affected tools closed.").hint()
                if dev.canStopCleanup {
                    Button("Stop cleanup") { dev.stopCleanup() }
                }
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
                    Text(dev.queuedReview == nil ? "You can close the panel while the scan runs." :
                        "Cleanup review will start after the scan. Nothing will move until you confirm.")
                        .hint().multilineTextAlignment(.center)
                }
                .padding(22).frame(maxHeight: .infinity)
            } else if let inventory = dev.inventory {
                if dev.groups.isEmpty && inventory.incomplete > 0 {
                    Placeholder(symbol: "folder.badge.questionmark", title: "Partial scan",
                                message: "Some folders could not be checked. Review the paths and try again.")
                } else if dev.groups.isEmpty {
                    Placeholder(symbol: "folder", title: "No build folders found", message: "Add a project folder to expand the scan.")
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            summary(inventory)
                            Hairline()
                            HStack {
                                SectionLabel("\(dev.groups.count) types")
                                Spacer()
                                if inventory.incomplete > 0 {
                                    Button("Partial scan (\(inventory.incomplete.formatted())) ›") { dev.page = .partial }
                                        .buttonStyle(.plain).foregroundStyle(Theme.teal)
                                }
                                Text("Scanned \(inventory.date.formatted(date: .omitted, time: .shortened))")
                                    .foregroundStyle(.secondary)
                            }.font(.system(size: 11)).padding(.horizontal, 20).padding(.vertical, compact ? 7 : 11)
                        }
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
            }
            Hairline()
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Button { dev.message = nil; dev.page = .folders } label: {
                        Label(dev.roots.skipped.isEmpty ? "Scan folders" : "Scan folders · \(dev.roots.skipped.count) skipped",
                              systemImage: "folder")
                    }
                        .buttonStyle(.plain).foregroundStyle(Theme.teal)
                        .disabled(dev.scanStatus != nil)
                    Spacer()
                    AgeMenu(model: model)
                }
                if let message = dev.message { Text(message).hint() }
                if dev.scanStatus != nil {
                    PrimaryAction(title: dev.queuedReview == nil ? "Review cleanup after scan" : "Cancel queued review") {
                        dev.toggleQueuedReview(retention: model.retention)
                    }
                } else if dev.inventory == nil {
                    PrimaryAction(title: "Scan development folders", symbol: "magnifyingglass") { dev.scan() }
                } else if dev.groups.isEmpty, let inventory = dev.inventory, inventory.incomplete > 0 {
                    PrimaryAction(title: "Review partial scan", symbol: "folder.badge.questionmark") { dev.page = .partial }
                } else if dev.groups.isEmpty {
                    PrimaryAction(title: "Add project folder", symbol: "folder.badge.plus") { dev.updateRoots() }
                } else {
                    PrimaryAction(title: "Review cleanup") { dev.beginReview(retention: model.retention) }
                        .help("Check all types for rebuildable files. Nothing moves until you confirm.")
                }
            }
            .padding(.horizontal, 17).padding(.top, 12).padding(.bottom, 16)
        }
    }

    private func locations(_ group: DevGroup) -> String {
        if group.kind == .docker { return group.items.count == 1 ? "1 record" : "\(group.items.count.formatted()) records" }
        if group.items.count == 1 { return "~/" + group.items[0].path }
        return "\(group.items.count.formatted()) folders"
    }

    @ViewBuilder private func summary(_ inventory: DevInventory) -> some View {
        let splits = dev.groups.reduce(into: [Int64](repeating: 0, count: 3)) { parts, group in
            switch group.kind {
            case .node, .environment: parts[0] += group.space.bytes
            case .bytecode, .swift, .dist, .next, .target, .gradleBuild, .xcode: parts[1] += group.space.bytes
            default: parts[2] += group.space.bytes
            }
        }
        let total = splits.reduce(0, +)
        let labels = ["Dependencies", "Builds", "Tool caches"]
        let chart = StorageChart(labels: labels, sizes: splits)
        let count = inventory.items.count == 1 ? "1 location" : "\(inventory.items.count.formatted()) locations"
        if compact {
            CompactSummary(total: total, note: count + " · includes protected files", chart: chart)
                .padding(.horizontal, 19).padding(.top, 4).padding(.bottom, 9)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sizeText(total)).font(.system(size: 34, weight: .semibold, design: .rounded))
                    Text("Measured in \(count), including protected files")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                chart
            }
            .padding(.horizontal, 19).padding(.top, 3).padding(.bottom, 15)
        }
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
            if visible.isEmpty {
                PrimaryAction(title: "Clear filters") {
                    dev.filter = ""
                    dev.checkableOnly = false
                }.padding(16)
            } else {
                PrimaryAction(title: "Review cleanup", detail: visible.count < group.items.count ? "\(visible.count) shown" : nil) {
                    dev.beginReview(retention: model.retention, visible: visible)
                }.padding(16)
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

private struct DevPartialScan: View {
    let dev: DevModel

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Partial scan", back: { dev.page = .overview })
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text("Totals include only files AgentSweep could measure.").hint()
                    if let inventory = dev.inventory {
                        if inventory.incomplete > inventory.issues.count {
                            SectionLabel("First \(inventory.issues.count) of \(inventory.incomplete.formatted()) issues")
                        }
                        ForEach(inventory.issues.indices, id: \.self) { index in
                            let issue = inventory.issues[index]
                            VStack(alignment: .leading, spacing: 4) {
                                Text("~/" + issue.path).fontWeight(.medium).textSelection(.enabled)
                                Text(explanation(issue.reason)).hint()
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
            Hairline()
            HStack(spacing: 18) {
                Button("Scan folders") { dev.message = nil; dev.page = .folders }
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
                PrimaryAction(title: "Scan again", symbol: "arrow.clockwise") {
                    dev.page = .overview
                    dev.scan()
                }
            }.padding(16)
        }
    }

    private func explanation(_ reason: DevScanIssue.Reason) -> String {
        switch reason {
        case .addedFolder: "This added folder is missing or unavailable. Check its location or remove the entry in Scan folders."
        case .unavailable: "Could not read the entire folder. If it’s temporarily unavailable, check it in Finder and scan again. Otherwise, you can leave it out."
        case .depth: "This folder is beyond the 16-level search limit."
        }
    }
}

private struct DevFolders: View {
    let model: SweepModel

    var body: some View {
        @Bindable var dev = model.development
        VStack(spacing: 0) {
            PageHeader("Scan folders", back: dev.leaveFolders)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Toggle("Repeat with agent scans", isOn: $dev.autoScan).toggleStyle(.switch).controlSize(.small)
                    Text("Skip a folder to keep it and its contents out of Development scans and cleanup. This does not change the Agents tab.").hint()
                    folders(dev.roots.skipped, skipping: true)
                    folders(dev.roots.added, skipping: false)
                    SectionLabel("Project locations")
                    Text("Searches up to 16 levels deep. Skips symbolic links, hidden projects and external volumes.").hint()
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
            HStack(spacing: 18) {
                Button { dev.updateRoots(skipping: true) } label: {
                    Label("Skip folder…", systemImage: "eye.slash")
                }.buttonStyle(.plain).foregroundStyle(Theme.teal)
                PrimaryAction(title: "Add project folder", symbol: "folder.badge.plus") { dev.updateRoots() }
            }.disabled(dev.scanStatus != nil).padding(16)
        }
    }

    @ViewBuilder private func folders(_ paths: [String], skipping: Bool) -> some View {
        if !paths.isEmpty {
            SectionLabel(skipping ? "Skipped folders" : "Added folders")
            ForEach(paths, id: \.self) { root in
                HStack {
                    Text("~/" + root).lineLimit(2).truncationMode(.middle).help("~/" + root)
                    Spacer()
                    IconButton(symbol: skipping ? "arrow.uturn.backward.circle" : "minus.circle",
                               label: skipping ? "Remove ~/\(root) from the skip list" : "Stop scanning ~/\(root)") {
                        model.development.updateRoots(skipping: skipping, removing: root)
                    }
                }
            }
        }
    }
}

private struct DevBatch: View {
    let model: SweepModel
    let kind: DevKind?
    let confirming: Bool
    private var dev: DevModel { model.development }
    @State private var expanded = Set<DevKind>()
    @State private var showKept = false
    @State private var expandedReasons = Set<String>()

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(confirming ? "Confirm cleanup" : "Review cleanup", back: {
                if confirming { dev.cancelConfirmation() }
                else { dev.leaveReview() }
            })
            if confirming { confirmation }
            else { review }
        }
    }

    private var progress: some View {
        VStack(spacing: 7) {
            HStack {
                Text("Checking \(dev.checkedKind?.rawValue ?? "development files")…")
                    .lineLimit(1)
                Spacer()
                Text("\(dev.completed.formatted()) of \(dev.batchCount.formatted())")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button("Pause") { dev.pauseBatchCheck() }
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
            }.font(.system(size: 12, weight: .medium))
            ProgressView(value: Double(dev.completed), total: Double(max(1, dev.batchCount)))
                .tint(Theme.teal)
        }.padding(.horizontal, 17).padding(.top, 12)
    }

    private var review: some View {
        let plans = dev.batch
        let chosen = dev.selectedPlans
        let allSelected = chosen.count == plans.count && chosen.allSatisfy { $0.selectedFiles == nil }
        let total = chosen.reduce(Space()) { $0 + $1.space }
        let folders = chosen.filter(\.movesFolder).count
        let groups = Dictionary(grouping: plans, by: \.item.kind)
        let kinds = plans.reduce(into: [DevKind]()) { types, plan in
            if !types.contains(plan.item.kind) { types.append(plan.item.kind) }
        }
        return VStack(spacing: 0) {
            if dev.checking { progress }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !dev.checking && dev.completed < dev.batchCount {
                        Label("Paused after \(dev.completed.formatted()) of \(dev.batchCount.formatted()) locations.", systemImage: "pause.circle")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    if plans.isEmpty {
                        if dev.checking {
                            Text("You can select files as soon as they pass the checks. It’s safe to close the panel while you wait.").hint()
                        } else if dev.canResume(retention: model.retention) {
                            Text("Resume checks to look for files you can move to Trash.").hint()
                        } else {
                            Label("Nothing ready to move", systemImage: "lock")
                                .font(.system(size: 18, weight: .semibold))
                            if !dev.kept.isEmpty {
                                Text("Open a reason to see which locations stayed on disk. You can change the age limit and check again.").hint()
                            }
                        }
                    } else {
                        HStack(spacing: 12) {
                            Text("\(sizeText(dev.verifiedBytes)) verified")
                                .font(.system(size: 21, weight: .semibold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.82)
                            Spacer()
                            if plans.contains(where: \.movesFolder) && plans.contains(where: { !$0.movesFolder }) {
                                Button("Select files only") {
                                    let files = plans.filter { !$0.movesFolder }.map { dev.selected[$0.item.id] ?? $0 }
                                    dev.select(files, include: true, replacing: true)
                                }.buttonStyle(.plain).foregroundStyle(Theme.teal)
                                    .help("Keep your file choices, add other verified files and leave whole folders out.")
                            }
                            Button(allSelected ? "Clear all" : "Select all") {
                                dev.select(plans, include: !allSelected, replacing: true)
                            }.buttonStyle(.plain).foregroundStyle(Theme.teal)
                        }
                        Text(dev.checking
                             ? "Checks continue while you inspect results. Choose Continue to pause and review your selection."
                             : "Select what to move to Trash. Open a row to choose individual files or check how to rebuild a folder.").hint()
                        ForEach(kinds, id: \.self) { type in
                            if let entries = groups[type] { readyGroup(entries) }
                        }
                    }
                    if !dev.kept.isEmpty && !dev.checking {
                        if !plans.isEmpty {
                            Button { showKept.toggle() } label: {
                                Label("Kept on disk · \(dev.kept.count.formatted()) \(dev.kept.count == 1 ? "location" : "locations")",
                                      systemImage: showKept ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 12, weight: .medium))
                            }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 4)
                        }
                        if showKept || plans.isEmpty { exclusions }
                    }
                }.padding(17)
            }
            Hairline()
            VStack(spacing: 10) {
                if !dev.checking && (plans.isEmpty || dev.completed < dev.batchCount) {
                    HStack {
                        Button(dev.canResume(retention: model.retention) ? "Resume checks" : "Check again") {
                            dev.beginReview(retention: model.retention)
                        }
                            .buttonStyle(.plain).foregroundStyle(Theme.teal)
                        Spacer()
                        if plans.isEmpty { AgeMenu(model: model) }
                    }
                }
                if plans.isEmpty {
                    if kind != nil && !dev.checking {
                        PrimaryAction(title: "Review all types") {
                            dev.beginReview(retention: model.retention, allTypes: true)
                        }
                    } else {
                        PrimaryAction(title: kind == nil ? "Back to Development" : "Back to locations") { dev.leaveReview() }
                    }
                } else {
                    HStack {
                        if folders == 0 {
                            Text("\(fileCount(total.count)) selected")
                        } else {
                            Text("\(fileCount(total.count)) · includes \(folders.formatted()) whole \(folders == 1 ? "folder" : "folders")")
                        }
                        Spacer()
                        Text(sizeText(total.bytes)).fontWeight(.semibold)
                    }.font(.system(size: 12)).monospacedDigit()
                    PrimaryAction(title: "Continue", symbol: "chevron.right") { dev.reviewSelection() }
                        .disabled(chosen.isEmpty)
                }
            }.padding(16)
        }
    }

    @ViewBuilder private func readyGroup(_ plans: [DevPlan]) -> some View {
        let kind = plans[0].item.kind
        let choices = plans.compactMap { dev.selected[$0.item.id] }
        let selected = choices.reduce(Space()) { $0 + $1.space }
        let total = plans.reduce(Space()) { $0 + $1.space }
        let partial = selected.count > 0 && selected.count < total.count
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                SelectionBox(count: selected.count, total: total.count, label: "Include \(kind.rawValue)") { include in
                    dev.select(plans, include: include)
                }
                Button {
                    if plans.count == 1 { dev.inspect(plans[0]) }
                    else if expanded.contains(kind) { expanded.remove(kind) }
                    else { expanded.insert(kind) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.rawValue).fontWeight(.medium)
                            Text(partial ? "\(selected.count.formatted()) of \(fileCount(total.count)) selected" :
                                    selectionSummary(plans, count: choices.count))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 3)
                        Text(sizeText(partial ? selected.bytes : total.bytes)).monospacedDigit()
                        Image(systemName: expanded.contains(kind) ? "chevron.down" : "chevron.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(.leading, 7).padding(.trailing, 12)
        }.card()
        if expanded.contains(kind) {
            ForEach(plans, id: \.item.path) { entry in
                HStack(spacing: 9) {
                    let choice = dev.selected[entry.item.id]
                    SelectionBox(count: choice?.space.count ?? 0, total: entry.space.count,
                                 label: "Include \(entry.item.displayPath)") { include in
                        dev.select([entry], include: include)
                    }
                    Button { dev.inspect(entry) } label: { row(choice ?? entry) }.buttonStyle(.plain)
                }.padding(.horizontal, 12).padding(.vertical, 4)
            }
        }
    }

    private func selectionSummary(_ plans: [DevPlan], count: Int) -> String {
        if plans.count == 1 { return plans[0].summary }
        let folders = plans.filter(\.movesFolder).count
        let selected = "\(count.formatted()) of \(plans.count.formatted()) selected"
        if folders > 0 {
            return "\(folders) whole \(folders == 1 ? "folder" : "folders") · " + selected
        }
        switch plans[0].item.kind {
        case .environment: return "Bytecode only · " + selected
        case .node, .next: return "webpack only · " + selected
        default: return "\(count.formatted()) of \(plans.count.formatted()) locations selected"
        }
    }

    private var exclusions: some View {
        let groups = Dictionary(grouping: dev.kept, by: \.reason)
        return ForEach(groups.keys.sorted(), id: \.self) { reason in
            let rows = groups[reason] ?? []
            Button {
                if expandedReasons.contains(reason) { expandedReasons.remove(reason) }
                else { expandedReasons.insert(reason) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "lock").foregroundStyle(.secondary)
                    Text(reason).font(.system(size: 12)).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 3)
                    Text(rows.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: expandedReasons.contains(reason) ? "chevron.down" : "chevron.right")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(12).contentShape(Rectangle())
            }.buttonStyle(.plain).card()
            if expandedReasons.contains(reason) {
                ForEach(rows) { row in
                    DevRow(symbol: row.item.kind.icon, title: row.item.kind.rawValue,
                           subtitle: row.item.displayPath, size: row.item.space.bytes, protected: true) {
                        dev.openItem(row.item)
                        dev.message = reason
                    }
                }
            }
        }
    }

    private var confirmation: some View {
        let plans = dev.selectedPlans
        let total = plans.reduce(Space()) { $0 + $1.space }
        let folders = plans.filter(\.movesFolder).count
        return VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("\(fileCount(total.count)) · \(sizeText(total.bytes))")
                        .font(.system(size: 21, weight: .semibold))
                    if folders > 0 {
                        Label(folders == 1 ? "Includes one whole folder" : "Includes \(folders) whole folders",
                              systemImage: "folder").fontWeight(.medium)
                    }
                    Text("Each selection is checked again. You can restore it from Trash. Space is freed when you empty Trash yourself.").hint()
                    ForEach(plans, id: \.item.path) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            row(entry)
                            SelectedFilePaths(plan: entry)
                            if entry.movesFolder { Text(entry.explanation).hint() }
                            if let path = entry.reference { Text("Keep ~/" + path).hint() }
                        }.padding(12).card()
                    }
                }.padding(17)
            }
            Hairline()
            DevApproval(dev: dev, consent: "I’ve stopped affected builds and checked the selection.") {
                dev.confirmBatch(retention: model.retention)
            }
        }
    }

    private func row(_ entry: DevPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.summary).fontWeight(.medium)
                Spacer()
                Text(sizeText(entry.space.bytes)).monospacedDigit()
                if !confirming { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }
            Text(entry.item.displayPath).font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(confirming ? nil : 1).truncationMode(.middle)
        }.contentShape(Rectangle())
    }
}

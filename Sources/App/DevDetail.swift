import SwiftUI

struct DevDetail: View {
    let model: SweepModel
    let item: DevArtifact
    private var dev: DevModel { model.development }

    var body: some View {
        let block = dev.protection(item, retention: model.retention)
        let items = dev.inventory?.items ?? []
        let missingCopy = item.needsCopy && DevVerifier.peers(for: item, in: items).isEmpty
        let canReviewOthers = dev.batchCount > 0 || items.count > 1
        let failed = dev.message != nil && dev.message != ReviewBlock.separate.message
        VStack(spacing: 0) {
            PageHeader(item.kind.rawValue, back: { dev.leaveItem(item) }) {
                if item.kind != .docker {
                    IconButton(symbol: "folder", label: "Reveal in Finder") { model.reveal(item.path) }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(sizeText(item.space.bytes)).font(.system(size: 30, weight: .semibold, design: .rounded))
                        Text(item.displayPath).font(.system(size: 12, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if item.kind != .docker {
                            Text("\(fileCount(item.space.count)) · Updated \(item.latest.formatted(date: .abbreviated, time: .shortened))").hint()
                        } else if let last = item.docker?.lastUse {
                            Text("Last used \(last.formatted(date: .abbreviated, time: .shortened))").hint()
                        }
                    }
                    if let plan = dev.plan {
                        proof(plan)
                    } else if let block {
                        notice("Protected", symbol: "lock.fill", text: block)
                    } else if dev.checking {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            Text("Verifying rebuild inputs…").fontWeight(.medium)
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
                    } else if missingCopy && !failed {
                        notice("No matching copy", symbol: "lock.fill",
                               text: "This folder stays in place. You can choose a second copy to compare.")
                    } else if dev.message == ReviewBlock.separate.message {
                        notice("Review separately", symbol: "exclamationmark.triangle", text: ReviewBlock.separate.message)
                    } else if let message = dev.message {
                        notice("Protected", symbol: "lock.fill", text: message)
                    }
                    if dev.plan == nil {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionLabel("What AgentSweep checks")
                            Text(item.requirements).hint()
                            if block == nil && item.canCompare {
                                Text(item.referenceHelp).hint()
                            }
                            if block == nil && item.kind.isManagerStore {
                                Text("The package manager can remove unused data directly. A verified copy and separate confirmation are required.").hint()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(19)
            }
            if block == nil || canReviewOthers {
                Hairline()
                VStack(spacing: 12) {
                    if block != nil {
                        reviewOthers
                    } else if let plan = dev.plan, dev.batch.contains(plan) {
                        DevSelectionAction(dev: dev, plan: plan)
                    } else if dev.plan != nil {
                        PrimaryAction(title: "Review verified items") { dev.showConfirmation() }
                    } else if dev.checking {
                        Button("Stop verification") { dev.stop() }.frame(height: 32)
                    } else if missingCopy && !canReviewOthers {
                        PrimaryAction(title: "Choose a separate rebuild…", symbol: "folder") {
                            dev.compare(item, retention: model.retention, pick: true)
                        }
                    } else if canReviewOthers && (missingCopy || failed) {
                        HStack(spacing: 16) {
                            if !missingCopy {
                                Button("Check again") { dev.compare(item, retention: model.retention) }
                            }
                            if item.canCompare { chooseCopy }
                        }.buttonStyle(.plain).foregroundStyle(Theme.teal)
                        reviewOthers
                    } else {
                        if item.canCompare { chooseCopy }
                        PrimaryAction(title: "Check for cleanup",
                                      symbol: "checkmark.shield") {
                            dev.compare(item, retention: model.retention)
                        }
                    }
                }.padding(17)
            }
        }
    }

    private var chooseCopy: some View {
        Button { dev.compare(item, retention: model.retention, pick: true) } label: {
            Label("Choose a separate rebuild…", systemImage: "folder")
        }.buttonStyle(.plain).foregroundStyle(Theme.teal)
    }

    @ViewBuilder private var reviewOthers: some View {
        if dev.batchCount > 0 {
            PrimaryAction(title: "Back to review", symbol: "chevron.left") { dev.leaveItem(item) }
        } else {
            PrimaryAction(title: "Review all types") {
                dev.beginReview(retention: model.retention, allTypes: true)
            }
        }
    }

    private func notice(_ title: String, symbol: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: symbol).fontWeight(.semibold)
            Text(text).hint()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).card()
    }

    @ViewBuilder private func proof(_ plan: DevPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(plan.irreversible ? "Verified for review" : "\(sizeText(plan.space.bytes)) verified",
                  systemImage: "checkmark.shield.fill").fontWeight(.semibold).foregroundStyle(Theme.teal)
            Text(plan.explanation).hint()
            if let copy = plan.reference {
                SectionLabel("Matching copy")
                Button { model.reveal(copy) } label: {
                    Label("~/" + copy, systemImage: "folder").font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }.buttonStyle(.plain).foregroundStyle(Theme.teal)
            }
            if case .files(let files) = plan.proof {
                Button(plan.selectedFiles == nil ? "Choose from \(fileCount(files.count))" : "Edit selected files") {
                    dev.page = .contents
                }.buttonStyle(.plain).foregroundStyle(Theme.teal)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15).card()
        if case .folder = plan.proof, plan.reference != nil {
            Text("Keep the matching copy until you have rebuilt and checked the project. Local tool versions and registry access can change.").hint()
        }
        Text("AgentSweep checks the selection again after you confirm.").hint()
    }
}

private extension DevArtifact {
    var requirements: String {
        switch kind {
        case .node: "AgentSweep can check installed files against the locked archives in your local npm cache. It also checks for older webpack packs. It never runs install scripts."
        case .environment: "Python can reproduce older bytecode from installed source files without removing the environment. Moving the entire environment requires a matching build and pinned dependencies."
        case .next: "Older webpack packs can be rebuilt from the project. Fetch responses and other application data stay in place."
        case .dist: "A build command, source files and matching locked dependencies must be available. Hand-edited output stays protected."
        case .target: "Cargo.toml, Cargo.lock, source files and the generated build folder must match a separate Rust build."
        case .gradleBuild: "A Gradle build file, dependency lock, sources and matching compiled output must be present."
        case .swift: "Only older compiler modules with installed SDK inputs qualify individually. A complete Swift build requires a matching package and separate build."
        case .xcode: "Only older Apple SDK modules in ModuleCache.noindex with matching installed inputs qualify. Other DerivedData stays protected."
        case .bytecode: "The installed Python compiler must reproduce the bytecode from the matching .py file. The isolated check does not run your project or write files."
        case .npm, .pip, .cargo: "Only older package downloads in recognized cache paths with a byte-for-byte match in a separate cache qualify. Other files stay in place."
        case .gradle: fileReview ? "Older build entries and downloaded modules must match an independent cache." :
            "The local Gradle folder needs a build file, dependency lock, sources and matching output."
        case .uv, .pnpm: "The complete store must match a separate, rebuilt store. Unknown cache layouts, active stores and shared files stay protected."
        case .playwright: "Only a completed, inactive browser install with an identical second copy of this revision can qualify. Profiles and automation data stay in place."
        case .docker: "Only an unused, private, immutable base layer with its original image digest on this Mac can qualify. Custom build steps and cache mounts stay protected."
        }
    }

    var referenceHelp: String {
        if hasGeneratedFiles {
            return "To check the whole folder instead, you can choose the same output from a separate build."
        }
        if DevRoots.stores[path] != nil {
            return "Choose the same cache folder from an independent local install."
        }
        return "Choose the same output folder from a clean build of this project in another location. AgentSweep compares both builds without running project scripts."
    }
}

extension DevPlan {
    var movesFolder: Bool {
        if case .folder = proof { return true }
        return false
    }

    var summary: String {
        switch proof {
        case .files(let files):
            if selectedFiles != nil { return "\(space.count.formatted()) of \(fileCount(files.count))" }
            let count = fileCount(space.count)
            switch item.kind {
            case .environment: return "Bytecode only · " + count
            case .next, .node: return "webpack cache · " + count
            default: return count
            }
        case .folder: return "Whole folder · " + fileCount(space.count)
        case .manager, .docker: return "Review separately"
        }
    }

    var explanation: String {
        switch proof {
        case .files:
            switch item.kind {
            case .bytecode, .environment: "Python reproduced this bytecode in memory. The source files and environment stay in place. Python recreates the files on import."
            case .node, .next: "The next build can regenerate these webpack cache files. The app keeps dependencies, build output and fetch responses."
            case .swift, .xcode: "The compiler can regenerate these module caches from installed Apple SDK files. Other build files stay in place."
            default: "These package files match a second local cache byte for byte. Keep the matching cache available for future installs."
            }
        case .folder(let copy):
            if copy.reference == nil {
                "The installed files match the locked npm archives on this Mac. Keep the npm cache and lockfile. Run npm ci in the project to reinstall."
            } else {
                "The build inputs and complete output match. Rebuild with \(copy.instruction)."
            }
        case .manager:
            "The stores match. \(item.kind == .uv ? "uv" : "pnpm") decides which entries are unused. The total store size is not a space estimate."
        case .docker:
            "The local image matches the pinned base digest. Docker returned one unused record for the exact ID and age filter."
        }
    }
}

private struct DevSelectionAction: View {
    let dev: DevModel
    let plan: DevPlan

    var body: some View {
        let included = dev.selected[plan.item.id] != nil
        PrimaryAction(title: included ? "Remove from selection" : "Add to selection", detail: sizeText(plan.space.bytes)) {
            dev.select([plan], include: !included)
            dev.leaveItem(plan.item)
        }
    }
}

struct DevContents: View {
    let model: SweepModel
    let plan: DevPlan
    private var dev: DevModel { model.development }
    @State private var query = ""
    @State private var picked = Set<String>()

    var body: some View {
        if case .files(let files) = plan.proof {
            let inBatch = dev.batch.contains(plan)
            let existing = inBatch ? dev.selected[plan.item.id] : plan
            let matching = query.isEmpty ? files : files.filter { $0.path.localizedCaseInsensitiveContains(query) }
            let checked = matching.lazy.filter { picked.contains($0.path) }.count
            let choice = plan.selectingFiles(picked)
            let removing = inBatch && existing != nil && picked.isEmpty
            let action = inBatch ? "Apply selection" : "Review selected files"
            VStack(spacing: 0) {
                PageHeader("Verified files", back: { dev.leaveContents(plan.item) }) {
                    Text(plan.item.kind.rawValue).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                FileFilter(query: $query, matches: matching.count, checked: checked,
                           caption: fileCount(matching.count)) { include in
                    if include { picked.formUnion(matching.map(\.path)) }
                    else { picked.subtract(matching.map(\.path)) }
                }
                if matching.isEmpty {
                    Placeholder(symbol: "magnifyingglass", title: "No matches", message: "Try a different file name or path.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            DisclosureGroup("How to rebuild") {
                                Text(plan.explanation).hint()
                                if let path = plan.reference { Text("Keep ~/" + path).hint() }
                            }.padding(14)
                            Hairline()
                            ForEach(matching, id: \.path) { file in
                                FileSelectionRow(model: model, path: file.path, fingerprint: file.fingerprint,
                                                 selected: picked.contains(file.path)) { include in
                                    if include { picked.insert(file.path) }
                                    else { picked.remove(file.path) }
                                }
                            }
                        }
                    }.id(query)
                }
                Hairline()
                VStack(spacing: 9) {
                    HStack {
                        Text("\(fileCount(picked.count)) selected")
                        Spacer()
                        Text(sizeText(choice?.space.bytes ?? 0)).fontWeight(.semibold)
                    }.font(.system(size: 12)).monospacedDigit()
                    PrimaryAction(title: removing ? "Remove from selection" : action) {
                        dev.applyFiles(picked)
                    }.disabled(choice == nil && !removing)
                }.padding(16)
            }
            .onAppear {
                if let existing { picked = existing.selectedFiles ?? Set(files.map(\.path)) }
            }
        }
    }
}

struct SelectedFilePaths: View {
    let plan: DevPlan
    @State private var expanded = false

    var body: some View {
        if let paths = plan.selectedFiles {
            DisclosureGroup("Selected files", isExpanded: $expanded) {
                if expanded {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(paths.sorted(), id: \.self) { path in
                            Text(String(path.dropFirst(plan.item.path.count + 1)))
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

struct DevApproval: View {
    @Bindable var dev: DevModel
    let consent: String
    var irreversible = false
    let confirm: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                if irreversible {
                    Label("This bypasses Trash and can’t be undone.", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 13, weight: .semibold))
                }
                Toggle(consent, isOn: $dev.acknowledged)
                    .toggleStyle(.checkbox).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(irreversible ? 12 : 0)
            .background(Color.orange.opacity(irreversible ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 12) {
                Button("Cancel", action: dev.cancelConfirmation).controlSize(.large).keyboardShortcut(.cancelAction)
                PrimaryAction(title: irreversible ? "Prune verified cache" : "Move to Trash", destructive: true,
                              symbol: irreversible ? "exclamationmark.triangle" : "trash", action: confirm)
                    .disabled(!dev.acknowledged || (dev.plan == nil && dev.selected.isEmpty))
            }
        }.padding(16)
    }
}

struct DevConfirmation: View {
    let model: SweepModel
    let plan: DevPlan

    var body: some View {
        let dev = model.development
        VStack(spacing: 0) {
            PageHeader("Confirm cleanup", back: dev.cancelConfirmation)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.system(size: 21, weight: .semibold))
                        Text(plan.item.displayPath).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    }
                    SelectedFilePaths(plan: plan)
                    Text(plan.explanation).hint()
                    if let reference = plan.reference {
                        VStack(alignment: .leading, spacing: 5) {
                            SectionLabel("Kept on disk")
                            Text("~/" + reference).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    if !plan.irreversible {
                        Hairline()
                        Text("You can restore this selection from Trash. It still uses disk space until you empty Trash yourself.").hint()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 12)
            }
            Hairline()
            DevApproval(dev: dev, consent: plan.irreversible ?
                        "I’ve closed affected tools and approve permanent removal of this verified cache data." :
                        "I’ve stopped affected builds and checked the recovery inputs.", irreversible: plan.irreversible) {
                dev.confirm(retention: model.retention)
            }
        }
    }

    private var title: String {
        switch plan.proof {
        case .files: "\(fileCount(plan.space.count)) · \(sizeText(plan.space.bytes))"
        case .folder: "One folder · \(sizeText(plan.space.bytes))"
        case .manager: "Prune unused entries"
        case .docker: "One Docker record · \(sizeText(plan.space.bytes))"
        }
    }
}

struct DevReceipt: View {
    let model: SweepModel
    let outcome: DevOutcome

    var body: some View {
        VStack(spacing: 0) {
            if outcome.toolUnconfirmed {
                Placeholder(symbol: "exclamationmark.triangle", title: "Check the cache again",
                            message: "The tool did not confirm the result. Some data may have changed. Scan again before you retry.")
            } else if outcome.toolFinished {
                Placeholder(symbol: "checkmark.circle", title: "Cache command completed",
                            message: "Scan again to measure the remaining data.")
            } else if let block = outcome.block, block != .cancelled {
                Placeholder(symbol: "exclamationmark.triangle", title: "No files moved",
                            message: block == .notVerified ? "The selection is no longer valid. Scan again to check the current files." : block.message)
            } else {
                TrashReport(outcome: outcome.files)
            }
            HStack(spacing: 12) {
                Button("Done") { finish(rescan: false) }.controlSize(.large).keyboardShortcut(.cancelAction)
                PrimaryAction(title: "Scan again", symbol: "arrow.clockwise") { finish(rescan: true) }
            }.padding(17)
        }
    }

    private func finish(rescan: Bool) {
        model.development.page = .overview
        if rescan { model.development.scan() }
        if rescan || outcome.files.moved.count > 0 || outcome.toolFinished || outcome.toolUnconfirmed { model.refresh() }
    }
}

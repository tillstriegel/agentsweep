import SwiftUI

struct DevDetail: View {
    let model: SweepModel
    let item: DevArtifact
    private var dev: DevModel { model.development }

    var body: some View {
        let block = item.protection(at: Date(), retention: model.retention)
        let hasPeer = !DevVerifier.peers(for: item, in: dev.inventory?.items ?? []).isEmpty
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
                    } else if let message = dev.message {
                        notice("Protected", symbol: "lock.fill", text: message)
                    }
                    if dev.plan == nil {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionLabel("What AgentSweep checks")
                            Text(item.requirements).hint()
                            if item.needsCopy || item.kind == .swift {
                                Text(item.referenceHelp).hint()
                            }
                            if item.kind.isManagerStore {
                                Text("The package manager can remove unused data directly. A verified copy and separate confirmation are required.").hint()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(19)
            }
            if block == nil {
                Hairline()
                VStack(spacing: 12) {
                    if dev.plan != nil {
                        PrimaryAction(title: "Review verified items") { dev.showConfirmation() }
                    } else if dev.checking {
                        Button("Stop verification") { dev.stop() }.frame(height: 32)
                    } else if item.needsCopy && !hasPeer {
                        Text("No matching folder was found in the scan.").hint()
                        PrimaryAction(title: "Choose a separate rebuild…", symbol: "folder") {
                            dev.compare(item, retention: model.retention, pick: true)
                        }
                    } else {
                        if item.needsCopy || item.kind == .swift {
                            Button { dev.compare(item, retention: model.retention, pick: true) } label: {
                                Label("Choose a separate rebuild…", systemImage: "folder")
                            }.buttonStyle(.plain).foregroundStyle(Theme.teal)
                        }
                        PrimaryAction(title: item.needsCopy ? "Check for a local match" : "Verify rebuild inputs",
                                      symbol: "checkmark.shield") {
                            dev.compare(item, retention: model.retention)
                        }
                    }
                }.padding(17)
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
            if case .files = plan.proof {
                Button("Inspect \(fileCount(plan.space.count))") { dev.page = .contents }
                    .buttonStyle(.plain).foregroundStyle(Theme.teal)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15).card()
        if case .folder = plan.proof {
            Text("Keep the matching copy until you have rebuilt and checked the project. Local tool versions and registry access can change.").hint()
        }
        Text("AgentSweep checks the selection again after you confirm.").hint()
    }
}

private extension DevArtifact {
    var requirements: String {
        switch kind {
        case .node: "Dependencies must have a matching package manifest and lockfile. Local installs and unverified changes stay protected."
        case .environment: "A Python environment needs pinned requirements or a project lockfile, a Python executable, and matching installed packages."
        case .dist, .next: "A build command, source files and matching locked dependencies must be available. Hand-edited output stays protected."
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
        if DevRoots.stores[path] != nil {
            return "Check other detected caches or select the same cache folder from an independent local install."
        }
        return "Choose the same output folder from a clean build of this project in another location. AgentSweep compares both builds without running project scripts."
    }
}

private extension DevPlan {
    var explanation: String {
        switch proof {
        case .files:
            switch item.kind {
            case .bytecode: "Python reproduced the cached code in memory from the original source files. It can regenerate the cache on import."
            case .swift, .xcode: "The compiler can regenerate these module caches from installed Apple SDK files. Other build files stay in place."
            default: "These package files match a second local cache byte for byte. Keep the matching cache available for future installs."
            }
        case .folder(let copy):
            "The build inputs and complete output match. Rebuild with \(copy.instruction)."
        case .manager:
            "The stores match. \(item.kind == .uv ? "uv" : "pnpm") decides which entries are unused. The total store size is not a space estimate."
        case .docker:
            "The local image matches the pinned base digest. Docker returned one unused record for the exact ID and age filter."
        }
    }
}

struct DevContents: View {
    let dev: DevModel
    let plan: DevPlan

    var body: some View {
        VStack(spacing: 0) {
            PageHeader("Verified files", back: { dev.leaveContents(plan.item) }) {
                Text(sizeText(plan.space.bytes)).fontWeight(.medium)
            }
            if case .files(let files) = plan.proof {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(files, id: \.path) { file in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(String(file.path.dropFirst(plan.item.path.count + 1)))
                                    .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                                Text(sizeText(file.fingerprint.bytes) + " · " +
                                     file.fingerprint.modified.formatted(date: .abbreviated, time: .shortened)).hint()
                            }
                            Hairline()
                        }
                    }.padding(17)
                }
            }
        }
    }
}

struct DevConfirmation: View {
    let model: SweepModel
    let plan: DevPlan

    var body: some View {
        @Bindable var dev = model.development
        VStack(spacing: 0) {
            PageHeader("Confirm cleanup", back: { dev.acknowledged = false; dev.page = .detail(plan.item) })
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(title).font(.system(size: 21, weight: .semibold))
                        Text(plan.item.displayPath).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    }
                    Text(plan.explanation).hint()
                    if let reference = plan.reference {
                        VStack(alignment: .leading, spacing: 5) {
                            SectionLabel("Kept on disk")
                            Text("~/" + reference).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    Hairline()
                    if plan.irreversible {
                        Label("This action bypasses Trash and cannot be undone.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("You can restore this selection from Trash. It still uses disk space until you empty Trash yourself.").hint()
                    }
                    Toggle(isOn: $dev.acknowledged) {
                        Text(plan.irreversible ? "I’ve closed affected tools and approve permanent removal of this verified cache data." :
                             "I’ve stopped affected builds and checked the recovery inputs.")
                            .fixedSize(horizontal: false, vertical: true)
                    }.toggleStyle(.checkbox)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(19)
            }
            Hairline()
            PrimaryAction(title: plan.irreversible ? "Prune verified cache" : "Move to Trash", destructive: true,
                          symbol: plan.irreversible ? "exclamationmark.triangle" : "trash") {
                dev.confirm(retention: model.retention)
            }.disabled(!dev.acknowledged).padding(17)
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
        VStack {
            Placeholder(symbol: failed ? "exclamationmark.triangle" : "checkmark.circle",
                        title: title, message: message)
            PrimaryAction(title: "Scan again") {
                model.development.page = .overview
                model.development.scan()
                model.refresh()
            }.padding(17)
        }
    }

    private var failed: Bool { outcome.block != nil || outcome.errors > 0 || outcome.toolUnconfirmed }
    private var title: String {
        if outcome.toolUnconfirmed { return "Check the cache again" }
        if outcome.toolFinished { return "Cache command completed" }
        if outcome.block != nil { return "Cleanup stopped" }
        return "\(sizeText(outcome.moved.bytes)) moved to Trash"
    }
    private var message: String {
        if let block = outcome.block { return block.message }
        if outcome.toolUnconfirmed { return "The tool did not confirm the result. Some data may have changed. Scan again before you retry." }
        if outcome.toolFinished { return "Scan again to measure the remaining data." }
        if outcome.errors > 0 { return "\(outcome.errors) items changed or could not be moved. Check the remaining files in Finder." }
        return "Check the project before you empty Trash. AgentSweep never empties Trash."
    }
}

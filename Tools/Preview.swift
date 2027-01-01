import SwiftUI

// Replace the live adapter in this target, including when a preview is clicked.
enum Trash {
    static func development(_ plans: [DevPlan], acknowledged: Bool,
                            progress: @Sendable (Int) -> Void) -> DevOutcome {
        guard acknowledged, let first = plans.first else { return DevOutcome(block: .notVerified) }
        if first.irreversible { return DevOutcome(toolFinished: true) }
        return DevOutcome(files: Outcome(moved: plans.reduce(Space()) { $0 + $1.space }))
    }

    static func execute(_ plan: CleanupPlan, progress: @Sendable (Int) -> Void) -> Outcome {
        let known = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.id, $0.fingerprint) })
        return Cleanup.run(plan, inspect: { known[$0] }, moveToTrash: { _ in }, progress: progress)
    }
}

#if !PANEL_TEST
@main
#endif
struct Preview {
    // Capture the real menu panels without the desktop or menu bar.
    @MainActor @ViewBuilder
    private static func presentation(_ panel: Panel, framed: Bool) -> some View {
        if framed {
            panel
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 11, y: 7)
                .padding(24)
                .background(LinearGradient(
                    colors: [Color(red: 0.63, green: 0.89, blue: 0.84),
                             Color(red: 0.79, green: 0.88, blue: 0.97),
                             Color(red: 0.76, green: 0.72, blue: 0.94)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        } else {
            panel
        }
    }

    static func development(at date: Date = Date()) -> DevInventory {
        var result = DevInventory(date: date)
        func add(_ path: String, _ kind: DevKind, _ mb: Int64, age: Double = 81, reason: String? = nil) {
            result.items.append(DevArtifact(path: path, kind: kind, space: Space(bytes: mb * 1_000_000, count: 231),
                latest: date.addingTimeInterval(-age * 86_400), device: 1, inode: ino_t(result.items.count + 1), blocked: reason))
        }
        add("Development/atlas-web/node_modules", .node, 1260)
        add("Projects/nightly/node_modules", .node, 719, age: 2)
        add("Development/experiments/renderer/node_modules", .node, 430, reason: ReviewBlock.noInputs.message)
        add("Development/newsroom/node_modules", .node, 315)
        add("Projects/catalog/.venv", .environment, 2400)
        add("Projects/sorter/.venv", .environment, 920)
        add("Code/research/.venv", .environment, 785)
        add("Library/Developer/Xcode/DerivedData", .xcode, 3200)
        add("Projects/bridge/.build", .swift, 1300)
        add(".hermes/cache/uv", .uv, 1700)
        add("Library/pnpm/store", .pnpm, 2300)
        add("Development/atlas-web/.next", .next, 745)
        add("Code/research/__pycache__", .bytecode, 21)
        result.dockerStatus = "Docker Desktop is offline or its local builder is unavailable."
        return result
    }

    static func developmentPlan(_ inventory: DevInventory) -> DevPlan {
        let item = inventory.items[0]
        let rebuild = Rebuild(reference: "Code/atlas-clean/node_modules", instruction: "npm ci",
                              stamp: Data(), space: item.space)
        return DevPlan(item: item, retention: Retention(), roots: DevRoots(), reference: rebuild.reference, proof: .folder(rebuild))
    }

    static func mixedReview(_ inventory: DevInventory) -> DevBatchReview {
        var result = DevBatchReview()
        for item in inventory.items {
            if item == inventory.items[0] {
                result.include(developmentPlan(inventory))
                continue
            }
            let prefix: String
            let suffix: String
            let count: Int
            let bytes: Int64
            switch item.kind {
            case .environment:
                prefix = "lib/python3.13/site-packages/demo/__pycache__/module_"
                suffix = ".cpython-313.pyc"
                count = 156
                bytes = 165_000
            case .next:
                prefix = "cache/webpack/client-production/"
                suffix = ".pack"
                count = 24
                bytes = 9_460_000
            case .swift:
                prefix = "Modules/Swift-"
                suffix = ".swiftmodule"
                count = 8
                bytes = 6_950_000
            default:
                let reason: ReviewBlock = item.kind.isManagerStore ? .separate : .noCache
                result.keep(item, item.blocked ?? reason.message)
                continue
            }
            let files = (1...count).map { number in
                let stamp = Fingerprint(device: 1, inode: ino_t(number), size: bytes, bytes: bytes,
                                        modifiedSeconds: 1_755_648_100, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
                return VerifiedFile(path: item.path + "/" + prefix + String(number) + suffix, fingerprint: stamp, evidence: Data())
            }
            result.include(DevPlan(item: item, retention: Retention(), roots: DevRoots(), reference: nil, proof: .files(files)))
        }
        return result
    }

    static func batch() -> [DevPlan] {
        ["search-index", "catalog", "ingestion", "research"].enumerated().map { index, name in
            let folder = "Development/\(name)/src/__pycache__"
            let count = 10 - index * 2
            let stamp = Fingerprint(device: 1, inode: 1, size: 31_300, bytes: 32_768,
                                    modifiedSeconds: 1_755_648_100, modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
            let files = (1...count).map { number in
                VerifiedFile(path: folder + "/stage_\(number).cpython-313.pyc", fingerprint: stamp, evidence: Data())
            }
            let item = DevArtifact(path: folder, kind: .bytecode, space: Space(bytes: Int64(count) * stamp.bytes, count: count),
                                   latest: stamp.modified, device: 1, inode: ino_t(index + 1), blocked: nil)
            return DevPlan(item: item, retention: Retention(), roots: DevRoots(), reference: nil, proof: .files(files))
        }
    }

    static func example(compact: Bool = false, at now: Date = Date()) -> Inventory {
        var locations: [Location] = []
        func add(_ root: String, kind: Kind, count: Int, bytes: Int64, age: Int = 75) {
            let source = Catalog.byRoot[root]!
            var location = Location(source: source)
            if kind == .other {
                location.usage.other = Space(bytes: bytes, count: count)
            } else {
                for index in 0..<count {
                    let subpath: String
                    switch source.rule {
                    case .browser:
                        subpath = "Default/Cache/Cache_Data/" + String(format: "%016x_0", index)
                    case .web:
                        subpath = "example.org-" + String(format: "%016x.md", index)
                    case .codexSession:
                        subpath = "rollout-2025-01-01T10-30-00-00000000-1111-2222-3333-" +
                            String(format: "%012x.jsonl.zst", index)
                    default:
                        subpath = "agent-\(index).log"
                    }
                    let fileBytes = bytes / Int64(count)
                    let stamp = Fingerprint(device: 0, inode: ino_t(index), size: fileBytes, bytes: fileBytes,
                                            modifiedSeconds: Int(now.timeIntervalSince1970) - 86400 * age - index * 30,
                                            modifiedNanos: 0, changedSeconds: 0, changedNanos: 0)
                    location.items.append(Item(source: source, subpath: subpath, kind: kind, fingerprint: stamp))
                    location.usage.add(fileBytes, to: kind)
                }
            }
            locations.append(location)
        }
        add("Library/Caches/Codex", kind: .cache, count: 1824, bytes: 652_000_000)
        add(".codex/sessions", kind: .chats, count: 7832, bytes: 7_300_000_000)
        add(".codex/archived_sessions", kind: .chats, count: 415, bytes: 630_000_000)
        add(".codex/state_5.sqlite", kind: .other, count: 1, bytes: 410_000_000)
        add(".codex/worktrees", kind: .other, count: 23_301, bytes: 2_500_000_000)
        add(".codex/generated_images", kind: .other, count: 12, bytes: 110_000_000)
        add(".hermes/cache/web", kind: .cache, count: 987, bytes: 72_000_000)
        add(".hermes/logs", kind: .logs, count: 85, bytes: 310_000_000)
        add(".hermes/cache/uv", kind: .other, count: 11545, bytes: 4_257_000_000)
        add("Library/Caches/Claude", kind: .cache, count: 431, bytes: 152_000_000)
        add(".claude/file-history", kind: .other, count: 92, bytes: 1_475_000_000)
        add("Library/Caches/ms-playwright", kind: .other, count: 3012, bytes: 920_000_000)
        if !compact {
            add("Library/Application Support/Cursor/logs", kind: .logs, count: 47, bytes: 253_000_000)
            add(".gemini/tmp", kind: .other, count: 3, bytes: 12_000_000)
        }
        return Inventory(date: now, freeBytes: 12_900_000_000, locations: locations)
    }

    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let framed = CommandLine.arguments.contains("--readme")
        // A fixed sample clock keeps the documentation and website examples consistent.
        let sampleDate = DateComponents(year: 2026, month: 12, day: 26, hour: 9, minute: 41)
        let now = framed ? Calendar.current.date(from: sampleDate) ?? Date() : Date()
        let inventory = example(compact: framed, at: now)
        let examples = ["light-overview", "dark-development", "light-review", "dark-verified",
                        "light-activity", "dark-batch"]
        let frames: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]
        for (scheme, appearance) in frames {
            let model = SweepModel(defaults: nil)
            app.appearance = NSAppearance(named: appearance)
            func render(_ name: String, height: CGFloat = 600) throws {
                if framed && !examples.contains("\(scheme)-\(name)") { return }
                let margin: CGFloat = framed ? 48 : 0
                let box = NSRect(x: 0, y: 0, width: Panel.width + margin, height: height + margin)
                let view = NSHostingView(rootView: presentation(Panel(model: model, height: height), framed: framed)
                    .environment(\.colorScheme, scheme == "light" ? .light : .dark))
                let window = NSWindow(contentRect: box, styleMask: .borderless, backing: .buffered, defer: false)
                if framed {
                    window.isOpaque = false
                    window.backgroundColor = .clear
                }
                window.appearance = NSAppearance(named: appearance)
                window.contentView = view
                view.frame = box
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.055))
                let image = view.bitmapImageRepForCachingDisplay(in: box)!
                view.cacheDisplay(in: box, to: image)
                let png = image.representation(using: .png, properties: [:])!
                let documentationNames = ["development": "development-home", "batch": "development-review"]
                let filename = framed ? documentationNames[name] ?? name : name
                try png.write(to: folder.appendingPathComponent("\(scheme)-\(filename).png"))
            }
            model.refresh()
            model.stopScan()
            try render("stopped")
            model.refresh()
            model.finishSampleScan?(nil)
            try render("scan-error")
            model.refresh()
            let samples: [Int64] = [1200, 1700, 2100, 1500, 1820, 1430, 1700, 1900, 2230]
            for (index, amount) in samples.enumerated() {
                var previous = inventory.agents.flatMap(\.locations)
                let i = previous.firstIndex { $0.source.root == ".codex/worktrees" }!
                previous[i].usage.other.bytes = amount * 1_000_000
                let date = inventory.date.addingTimeInterval(Double(index - samples.count) * 86_400)
                model.display(Inventory(date: date, freeBytes: nil, locations: previous), finished: true)
            }
            model.finishSampleScan?(inventory)
            try render("overview")
            try render("overview-small", height: 360)
            model.refresh()
            try render("scanning")
            try render("scanning-small", height: 360)
            model.stopScan()
            try render("previous")
            model.refresh()
            model.finishSampleScan?(inventory)
            model.screen = .development
            let dev = model.development
            let sample = development(at: now)
            dev.previewScan()
            try render("preparing")
            dev.toggleQueuedReview(retention: model.retention)
            try render("queued")
            dev.stop()
            dev.display(sample)
            try render("development")
            try render("development-small", height: 360)
            var partial = DevInventory(date: now)
            partial.recordIssue("Freelance/Beacon", .addedFolder)
            dev.display(partial)
            try render("partial-empty", height: 360)
            partial.items = sample.items
            partial.recordIssue("Development/Horizon/.build")
            partial.recordIssue("Development/" + String(repeating: "module/", count: 16) + "render", .depth)
            dev.display(partial)
            try render("partial-summary")
            dev.page = .partial
            try render("partial")
            try render("partial-small", height: 360)
            dev.page = .overview
            dev.display(sample)
            dev.openGroup(.node)
            try render("projects")
            dev.openItem(sample.items[0])
            try render("requirements")
            dev.message = ReviewBlock.notVerified.message
            try render("no-match", height: 360)
            dev.openItem(sample.items.first { $0.kind == .uv }!)
            try render("no-copy")
            dev.openItem(sample.items[2])
            try render("protected")
            dev.preview(developmentPlan(sample))
            try render("verified")
            dev.showConfirmation()
            try render("project-confirm")
            dev.acknowledged = true
            try render("project-confirm-small", height: 390)
            dev.close()
            let mixed = mixedReview(sample)
            dev.previewBatch(mixed.plans, all: true, excluded: mixed.kept)
            dev.select(mixed.plans.filter { $0.item.kind != .node }, include: true)
            try render("batch")
            try render("batch-small", height: 360)
            if let entry = mixed.plans.first(where: { $0.item.kind == .swift }),
               case .files(let files) = entry.proof {
                dev.inspect(entry)
                try render("project-files")
                try render("project-files-small", height: 360)
                dev.applyFiles(Set(files.prefix(2).map(\.path)))
                try render("project-subset")
                if let subset = dev.selected[entry.item.id] {
                    dev.select([subset], include: true, replacing: true)
                    dev.reviewSelection()
                    try render("subset-confirm")
                    dev.page = .batch(nil)
                }
            }
            dev.select(mixed.plans, include: true)
            try render("batch-folders")
            dev.reviewSelection()
            try render("batch-confirm")
            try render("batch-confirm-small", height: 360)
            dev.previewBatch([], all: true, excluded: mixed.kept)
            try render("kept")
            dev.previewBatch(mixed.plans, all: true, excluded: [], checkingType: .bytecode)
            try render("checking")
            dev.pauseBatchCheck()
            try render("paused")
            dev.close()
            dev.leaveReview()
            dev.openItem(sample.items[6])
            try render("sdk")
            let uv = sample.items.first { $0.kind == .uv }!
            let copy = Rebuild(reference: "Code/rebuilt-cache/uv", instruction: "uv", stamp: Data(), space: uv.space)
            dev.preview(DevPlan(item: uv, retention: Retention(), roots: DevRoots(), reference: copy.reference,
                                proof: .manager(copy, executable: "simulated")))
            dev.showConfirmation()
            try render("prune")
            try render("prune-small", height: 360)
            dev.close()
            dev.page = .folders
            try render("folders")
            dev.chooseFolder = { _ in "Development/client-work" }
            dev.updateRoots(skipping: true)
            try render("skipped")
            try render("skipped-small", height: 360)
            dev.updateRoots(skipping: true, removing: "Development/client-work")
            dev.display(sample)
            try render("folders-restored")
            dev.page = .result(DevOutcome(files: Outcome(moved: Space(bytes: 370_000_000, count: 210),
                                                         changed: 2, failures: 1, stopped: 14), block: .cancelled))
            try render("dev-result")
            try render("dev-result-small", height: 360)
            dev.page = .result(DevOutcome(files: Outcome(failures: 231)))
            try render("dev-failed")
            dev.page = .result(DevOutcome(toolUnconfirmed: true))
            try render("dev-unconfirmed")
            dev.page = .overview
            dev.close()
            model.showActivity()
            try render("activity")
            model.screen = .details(.codex, fromActivity: true)
            try render("growth")
            try render("growth-small", height: 360)
            model.screen = .details(.codex)
            try render("details")
            model.beginReview()
            try render("review")
            try render("review-small", height: 360)
            model.showConfirmation()
            try render("confirm")
            model.screen = .review
            model.setHistory(true)
            try render("unlocked")
            let group = model.review!.groups.first { $0.id.kind == .chats }!
            model.screen = .files(group.id)
            try render("files")
            model.screen = .review
            model.select(Array(group.items.prefix(3)), true)
            try render("history-selected")
            try render("history-selected-small", height: 360)
            model.select(group.items, true)
            model.showConfirmation()
            try render("history")
            try render("history-small", height: 360)
            model.closePanel()
            precondition(model.review == nil && !model.historyAcknowledged)
            model.checkForUpdates = {}
            model.screen = .settings(fromDevelopment: false)
            try render("settings")
            model.showOnboarding()
            try render("tour-preview", height: 360)
            model.showOnboardingStep(.privacy)
            try render("tour-privacy", height: 450)
            model.finishOnboarding()
            model.screen = .done(Outcome(moved: Space(bytes: 370_000_000, count: 210), changed: 2, failures: 1))
            try render("result")
            model.screen = .overview
        }
        print("Rendered sample data for light and dark mode.")
    }
}

import AppKit
import Observation

enum DevPage {
    case overview, folders, group(DevKind), detail(DevArtifact), contents, confirm, executing, result(DevOutcome)
    case batch(DevKind), batchConfirm(DevKind)
}

@MainActor
@Observable
final class DevModel {
    var page: DevPage = .overview
    var acknowledged = false
    var message: String?
    var filter = ""
    var checkableOnly = false
    private(set) var scanStatus: String?
    private(set) var count = 0
    private(set) var inventory: DevInventory?
    private(set) var groups: [DevGroup] = []
    private(set) var checking = false
    private(set) var completed = 0
    private(set) var plan: DevPlan?
    private(set) var batch: [DevPlan] = []
    private(set) var batchCount = 0
    var selected = Set<String>()
    private(set) var roots: [String]
    var autoScan: Bool {
        didSet { defaults?.set(autoScan, forKey: "devAutoScan") }
    }

    @ObservationIgnored var chooseFolder: (String) -> URL? = { _ in nil }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var number = 0
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var lastAttempt: Date?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        roots = (defaults?.stringArray(forKey: "devRoots") ?? []).filter(DevRoots.validExtraRoot)
        autoScan = defaults?.bool(forKey: "devAutoScan") ?? false
    }

    var executing: Bool { if case .executing = page { true } else { false } }

    func scanIfDue(minutes: Int) {
        guard autoScan, minutes > 0, case .overview = page else { return }
        if let lastAttempt, -lastAttempt.timeIntervalSinceNow < Double(minutes) * 60 { return }
        scan()
    }

    func scan() {
        guard task == nil, !executing, plan == nil else { return }
        lastAttempt = Date()
        count = 0
        message = nil
        scanStatus = "Checking local storage…"
        number += 1
        let current = number
        let roots = roots
        task = Task.detached(priority: .utility) { [self] in
            do {
                let disk = try DeveloperDisk()
                let result = try DevScanner(disk: disk).scan(extraRoots: roots, docker: {
                    try DockerQuery(home: disk.home).records()
                }) { label, count in
                    Task { @MainActor in
                        guard number == current, scanStatus != nil else { return }
                        scanStatus = label
                        self.count = count
                    }
                }
                await finish(result, number: current)
            } catch { await finish(nil, number: current) }
        }
    }

    private func finish(_ result: DevInventory?, number: Int) {
        guard self.number == number else { return }
        scanStatus = nil
        task = nil
        if let result { display(result) }
        else { message = "Could not scan this home folder. Check access and try again." }
    }

    func display(_ result: DevInventory) {
        inventory = result
        groups = result.groups
        message = nil
    }

    func stop() {
        guard !executing else { return }
        task?.cancel()
        task = nil
        number += 1
        let wasScanning = scanStatus != nil
        scanStatus = nil
        checking = false
        plan = nil
        acknowledged = false
        message = wasScanning ? "Scan stopped." : "Check stopped."
    }

    func close() {
        switch page {
        case .executing, .result: return
        default:
            if checking { stop() }
            plan = nil
            batch = []
            selected = []
            acknowledged = false
            message = nil
            page = .overview
            filter = ""
        }
    }

    func updateRoots(removing: String? = nil) {
        guard task == nil, plan == nil else { return }
        if let removing { roots.removeAll { $0 == removing } }
        else {
            guard let url = chooseFolder("Add a project folder") else { return }
            guard let root = try? DeveloperDisk().relative(url), DevRoots.validExtraRoot(root) else {
                message = "Choose a project folder under your home folder, outside Library and hidden folders."
                return
            }
            guard !(DevRoots.projects + roots).contains(where: { DevRoots.contains($0, root) }) else {
                message = "That folder is already in scope."
                return
            }
            roots.append(root)
        }
        defaults?.set(roots, forKey: "devRoots")
        inventory = nil
        groups = []
        message = nil
        page = .overview
        scan()
    }

    func openGroup(_ kind: DevKind) {
        guard scanStatus == nil, !executing else { return }
        if checking { stop() }
        message = nil
        plan = nil
        batch = []
        selected = []
        acknowledged = false
        page = .group(kind)
    }

    func openItem(_ item: DevArtifact) {
        guard !executing else { return }
        plan = nil
        message = nil
        acknowledged = false
        page = .detail(item)
    }

    func compare(_ item: DevArtifact, retention: Retention, pick: Bool = false) {
        guard task == nil, let inventory, case .detail(let selected) = page, selected == item,
              item.protection(at: Date(), retention: retention) == nil else { return }
        var chosen: String?
        if pick {
            guard let folder = chooseFolder("Choose an independent rebuild") else { return }
            do { chosen = try DeveloperDisk().relative(folder) }
            catch { message = ReviewBlock.notLocal.message; return }
        }
        message = nil
        plan = nil
        acknowledged = false
        checking = true
        number += 1
        let current = number
        let reference = chosen
        let roots = roots
        task = Task.detached(priority: .userInitiated) { [self] in
            do {
                let disk = try DeveloperDisk()
                let verifier = DevVerifier(disk: disk, retention: retention, now: Date(), extraRoots: roots,
                                           docker: { try DockerQuery(home: disk.home).records(filters: $0) })
                let verified: DevPlan
                if let reference { verified = try verifier.verify(item, reference: reference) }
                else { verified = try verifier.findMatch(item, in: inventory.items) }
                await finishCheck(verified, message: nil, number: current)
            } catch {
                let reason = error as? ReviewBlock ?? .unavailable
                let message = reason == .noMatch && !item.needsCopy && reference == nil
                    ? "No older files have all the required rebuild inputs." : reason.message
                await finishCheck(nil, message: message, number: current)
            }
        }
    }

    private func finishCheck(_ verified: DevPlan?, message: String?, number: Int) {
        guard self.number == number else { return }
        task = nil
        checking = false
        self.message = message
        plan = verified
    }

    // Bulk review is restricted to regenerated bytecode and SDK module files.
    // Project folders, manager commands and Docker always have individual reviews.
    func verifyVisible(_ items: [DevArtifact], retention: Retention) {
        guard task == nil, case .group(let kind) = page, let inventory,
              kind.batchFiles || kind.compareProjects else { return }
        let now = Date()
        let eligible = items.filter { $0.kind == kind && $0.protection(at: now, retention: retention) == nil }
        guard !eligible.isEmpty else { return }
        page = .batch(kind)
        batch = []
        selected = []
        checking = true
        completed = 0
        batchCount = eligible.count
        number += 1
        let current = number
        let roots = roots
        task = Task.detached(priority: .utility) { [self] in
            var matches: [DevPlan] = []
            if let disk = try? DeveloperDisk() {
                let verifier = DevVerifier(disk: disk, retention: retention, now: now, extraRoots: roots)
                for (index, item) in eligible.enumerated() {
                    if Task.isCancelled { break }
                    if let verified = try? verifier.findMatch(item, in: inventory.items) {
                        switch verified.proof {
                        case .files where kind.batchFiles, .folder where kind.compareProjects: matches.append(verified)
                        default: break
                        }
                    }
                    if Task.isCancelled { break }
                    await checked(index + 1, number: current)
                }
            }
            await finishBatch(matches, number: current)
        }
    }

    func stopBatchCheck() {
        guard case .batch = page, checking else { return }
        task?.cancel()
    }

    private func checked(_ count: Int, number: Int) {
        guard self.number == number else { return }
        completed = count
    }

    private func finishBatch(_ matches: [DevPlan], number: Int) {
        guard self.number == number else { return }
        task = nil
        checking = false
        batch = matches.sorted { $0.space.bytes > $1.space.bytes }
    }

    func inspect(_ entry: DevPlan) {
        plan = entry
        acknowledged = false
        if case .folder = entry.proof { page = .detail(entry.item) }
        else { page = .contents }
    }

    func leaveItem(_ item: DevArtifact) {
        if batch.isEmpty { openGroup(item.kind) }
        else { leaveContents(item) }
    }

    func leaveContents(_ item: DevArtifact) {
        if batch.isEmpty { page = .detail(item) }
        else {
            plan = nil
            page = .batch(item.kind)
        }
    }

    var selectedPlans: [DevPlan] { batch.filter { selected.contains($0.item.path) } }

    func confirmBatch(retention: Retention) {
        guard case .batchConfirm(let kind) = page, acknowledged, task == nil else { return }
        let chosen = selectedPlans
        guard !chosen.isEmpty, kind.batchFiles,
              chosen.allSatisfy({ entry in
                  guard case .files = entry.proof else { return false }
                  return entry.item.kind == kind && entry.retention == retention && entry.roots == roots
              }) else { return }
        execute(chosen)
    }

    func showConfirmation() {
        guard let plan, case .detail(let item) = page, plan.item == item, !checking else { return }
        acknowledged = false
        page = .confirm
    }

    func confirm(retention: Retention) {
        guard case .confirm = page, let plan, acknowledged, task == nil,
              retention == plan.retention, plan.roots == roots else { return }
        execute([plan])
    }

    private func execute(_ plans: [DevPlan]) {
        batch = []
        selected = []
        page = .executing
        acknowledged = false
        completed = 0
        self.plan = nil
        task = Task.detached(priority: .userInitiated) { [self] in
            var outcome = DevOutcome()
            for entry in plans {
                let offset = outcome.moved.count + outcome.errors
                let partial = Trash.development(entry, acknowledged: true) { count in
                    Task { @MainActor in completed = offset + count }
                }
                if plans.count == 1 { outcome = partial; break }
                if partial.block != nil { outcome.errors += entry.space.count }
                else {
                    outcome.moved = outcome.moved + partial.moved
                    outcome.errors += partial.errors
                }
            }
            await finishAction(outcome)
        }
    }

    private func finishAction(_ outcome: DevOutcome) {
        task = nil
        page = .result(outcome)
        inventory = nil
        groups = []
    }

    #if DEV_PREVIEW
    func preview(_ verified: DevPlan) {
        page = .detail(verified.item)
        plan = verified
    }

    func previewBatch(_ entries: [DevPlan]) {
        page = .batch(entries.first?.item.kind ?? .bytecode)
        completed = entries.count + 3
        batchCount = completed
        batch = entries
        selected = []
    }
    #endif
}

import AppKit
import Observation

enum DevPage {
    case overview, folders, group(DevKind), detail(DevArtifact), contents, confirm, executing, result(DevOutcome)
    case batch(DevKind?), batchConfirm(DevKind?)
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
    private(set) var queuedReview: Retention?
    private(set) var count = 0
    private(set) var inventory: DevInventory?
    private(set) var groups: [DevGroup] = []
    private(set) var checking = false
    private(set) var completed = 0
    private(set) var plan: DevPlan?
    private(set) var batch: [DevPlan] = []
    private(set) var kept: [DevKept] = []
    private(set) var checkedKind: DevKind?
    private(set) var verifiedBytes: Int64 = 0
    private(set) var batchCount = 0
    private(set) var actionCount = 0
    private(set) var canStopCleanup = false
    private var scope: DevKind?
    private var reviewItems: [DevArtifact] = []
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
        guard task == nil, !executing, plan == nil, case .overview = page else { return }
        clearReview()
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
        let pending = queuedReview
        queuedReview = nil
        guard let result else {
            message = "Could not scan this home folder. Check access and try again."
            return
        }
        display(result)
        if let pending { beginReview(retention: pending) }
    }

    func toggleQueuedReview(retention: Retention) {
        guard scanStatus != nil, case .overview = page else { return }
        queuedReview = queuedReview == nil ? retention : nil
    }

    func retentionChanged(_ retention: Retention) {
        if queuedReview != nil { queuedReview = retention }
        if case .batch = page, !batch.isEmpty || checking { leaveReview() }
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
        queuedReview = nil
        checking = false
        plan = nil
        acknowledged = false
        message = wasScanning ? "Scan stopped." : "Check stopped."
    }

    func close() {
        switch page {
        case .executing, .result: return
        case .batch where checking:
            // A long read-only check can finish with the panel closed. Never keep consent.
            selected = []
            acknowledged = false
        default:
            if checking { stop() }
            clearReview()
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
        clearReview()
        page = .group(kind)
    }

    private func clearReview() {
        plan = nil
        message = nil
        batch = []
        kept = []
        reviewItems = []
        scope = nil
        batchCount = 0
        selected = []
        acknowledged = false
        checkedKind = nil
        verifiedBytes = 0
    }

    func openItem(_ item: DevArtifact) {
        guard !executing else { return }
        stopBatchCheck()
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
                await finishCheck(nil, message: reason.message, number: current)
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

    func beginReview(retention: Retention, visible: [DevArtifact]? = nil, allTypes: Bool = false) {
        guard task == nil, let inventory else { return }
        let items: [DevArtifact]
        let kind: DevKind?
        switch page {
        case .overview:
            items = inventory.items
            kind = nil
        case .group(let group):
            items = (visible ?? []).filter { $0.kind == group }
            kind = group
        case .batch(let group):
            items = allTypes ? inventory.items : reviewItems
            kind = allTypes ? nil : group
        default: return
        }
        guard !items.isEmpty else { return }
        clearReview()
        scope = kind
        reviewItems = items
        page = .batch(kind)
        checking = true
        completed = 0
        batchCount = items.count
        number += 1
        let current = number
        #if DEV_PREVIEW
        if let sampleReview {
            finishBatch(sampleReview, number: current)
            return
        }
        #endif
        let roots = roots
        task = Task.detached(priority: .utility) { [self] in
            guard let disk = try? DeveloperDisk() else {
                var result = DevBatchReview()
                for item in items { result.keep(item, ReviewBlock.notLocal.message) }
                await finishBatch(result, number: current)
                return
            }
            let verifier = DevVerifier(disk: disk, retention: retention, now: Date(), extraRoots: roots)
            let result = verifier.review(items, in: inventory.items) { snapshot, type in
                Task { @MainActor in
                    guard number == current, checking, snapshot.checked >= completed else { return }
                    updateBatch(snapshot)
                    checkedKind = type
                }
            }
            await finishBatch(result, number: current)
        }
    }

    func stopBatchCheck() {
        guard case .batch = page, checking else { return }
        task?.cancel()
        number += 1
        task = nil
        checking = false
    }

    func leaveReview() {
        let group = scope
        if checking { stop() }
        clearReview()
        page = group.map(DevPage.group) ?? .overview
    }

    private func finishBatch(_ result: DevBatchReview, number: Int) {
        guard self.number == number else { return }
        task = nil
        checking = false
        updateBatch(result)
    }

    private func updateBatch(_ result: DevBatchReview) {
        completed = result.checked
        verifiedBytes = result.space.bytes
        batch = result.plans
        kept = result.kept
    }

    func inspect(_ entry: DevPlan) {
        stopBatchCheck()
        plan = entry
        acknowledged = false
        if case .folder = entry.proof { page = .detail(entry.item) }
        else { page = .contents }
    }

    func leaveItem(_ item: DevArtifact) {
        if batchCount == 0 { openGroup(item.kind) }
        else {
            if checking { stop() }
            plan = nil
            message = nil
            acknowledged = false
            page = .batch(scope)
        }
    }

    func leaveContents(_ item: DevArtifact) {
        if batch.contains(where: { $0.item.path == item.path }) { leaveItem(item) }
        else { page = .detail(item) }
    }

    var selectedPlans: [DevPlan] { batch.filter { selected.contains($0.item.path) } }

    func reviewSelection() {
        guard case .batch(let kind) = page, !selectedPlans.isEmpty else { return }
        stopBatchCheck()
        acknowledged = false
        page = .batchConfirm(kind)
    }

    func confirmBatch(retention: Retention) {
        guard case .batchConfirm(let kind) = page, acknowledged, task == nil else { return }
        let chosen = selectedPlans
        guard kind == scope, chosen.count == selected.count,
              chosen.allSatisfy({ kind == nil || $0.item.kind == kind }),
              DevBatchReview.canConfirm(chosen, retention: retention, roots: roots) else { return }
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
        clearReview()
        page = .executing
        completed = 0
        actionCount = plans.reduce(0) { $0 + $1.space.count }
        canStopCleanup = !plans.contains(where: \.irreversible)
        number += 1
        let current = number
        task = Task.detached(priority: .userInitiated) { [self] in
            let outcome = Trash.development(plans, acknowledged: true) { count in
                Task { @MainActor in
                    guard number == current, executing else { return }
                    completed = max(completed, count)
                }
            }
            await finishAction(outcome)
        }
    }

    func stopCleanup() {
        guard executing, canStopCleanup else { return }
        canStopCleanup = false
        task?.cancel()
    }

    private func finishAction(_ outcome: DevOutcome) {
        task = nil
        canStopCleanup = false
        page = .result(outcome)
        inventory = nil
        groups = []
    }

    #if DEV_PREVIEW
    var sampleReview: DevBatchReview?

    func previewScan(_ result: DevInventory? = nil) {
        if let result { finish(result, number: number) }
        else { scanStatus = "Checking local storage…" }
    }

    func preview(_ verified: DevPlan) {
        page = .detail(verified.item)
        plan = verified
    }

    func previewBatch(_ entries: [DevPlan], all: Bool = false, excluded: [DevKept] = [], checkingType: DevKind? = nil) {
        clearReview()
        scope = all ? nil : entries.first?.item.kind
        page = .batch(scope)
        kept = excluded
        completed = entries.count + excluded.count
        checking = checkingType != nil
        checkedKind = checkingType
        batchCount = checking ? completed + 21 : completed
        batch = entries
        verifiedBytes = entries.reduce(0) { $0 + $1.space.bytes }
    }
    #endif
}

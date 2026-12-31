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
    private enum Check { case item, batch }
    private var check: Check?
    var checking: Bool { check != nil }
    private(set) var completed = 0
    private(set) var plan: DevPlan?
    private var results = DevBatchReview()
    var batch: [DevPlan] { results.plans }
    var kept: [DevKept] { results.kept }
    private(set) var checkedKind: DevKind?
    var verifiedBytes: Int64 { results.space.bytes }
    private(set) var batchCount = 0
    private(set) var actionCount = 0
    private(set) var canStopCleanup = false
    private var scope: DevKind?
    private var reviewRetention: Retention?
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
        check = nil
        plan = nil
        acknowledged = false
        message = wasScanning ? "Scan stopped." : "Check stopped."
    }

    func close() {
        switch page {
        case .executing, .result: return
        case _ where check == .batch:
            // A long read-only check can finish with the panel closed. Never keep consent.
            selected = []
            acknowledged = false
            plan = nil
            page = .batch(scope)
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
                message = "Choose a local project in your home folder. Avoid hidden folders, app bundles, libraries, dependencies and history."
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
        results = DevBatchReview()
        reviewRetention = nil
        reviewItems = []
        scope = nil
        batchCount = 0
        selected = []
        acknowledged = false
        checkedKind = nil
    }

    func openItem(_ item: DevArtifact) {
        guard !executing else { return }
        pauseBatchCheck()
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
        check = .item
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
        check = nil
        self.message = message
        plan = verified
    }

    func canResume(retention: Retention) -> Bool {
        guard case .batch = page else { return false }
        return !checking && completed < batchCount && reviewRetention == retention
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
        if allTypes || !canResume(retention: retention) {
            clearReview()
            scope = kind
            reviewItems = items
            reviewRetention = retention
            completed = 0
            batchCount = items.count
        }
        let previous = results
        page = .batch(kind)
        check = .batch
        acknowledged = false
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
            let result = verifier.review(items, in: inventory.items, continuing: previous) { snapshot, type in
                Task { @MainActor in
                    guard number == current, checking, snapshot.checked >= completed else { return }
                    updateBatch(snapshot)
                    checkedKind = type
                }
            }
            await finishBatch(result, number: current)
        }
    }

    func pauseBatchCheck() {
        guard case .batch = page, check == .batch else { return }
        task?.cancel()
        number += 1
        task = nil
        check = nil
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
        check = nil
        selected.formIntersection(result.plans.map(\.item.id))
        updateBatch(result)
    }

    private func updateBatch(_ result: DevBatchReview) {
        completed = result.checked
        results = result
    }

    func inspect(_ entry: DevPlan) {
        guard case .batch = page, batch.contains(entry) else { return }
        plan = entry
        acknowledged = false
        if case .folder = entry.proof { page = .detail(entry.item) }
        else { page = .contents }
    }

    func leaveItem(_ item: DevArtifact) {
        if batchCount == 0 { openGroup(item.kind) }
        else {
            if check == .item { stop() }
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
        pauseBatchCheck()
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
        for entry in entries { results.include(entry) }
        for row in excluded { results.keep(row.item, row.reason) }
        reviewItems = all ? inventory?.items ?? [] : entries.map(\.item) + excluded.map(\.item)
        reviewRetention = entries.first?.retention ?? Retention()
        completed = results.checked
        check = checkingType == nil ? nil : .batch
        checkedKind = checkingType
        batchCount = checking ? max(reviewItems.count, completed + 1) : completed
    }
    #endif
}

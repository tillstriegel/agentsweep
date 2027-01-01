import AppKit
import Observation

enum Screen {
    case overview, development, details(Agent, fromActivity: Bool = false), activity
    case settings(fromDevelopment: Bool), onboarding, limits, review, files(ItemGroup.ID)
    case confirmation, moving, done(Outcome)
}

enum OnboardingStep: Equatable {
    case preview, privacy
}

enum AgentScan: Equatable {
    case idle, scanning(String), stopped, failed
}

@MainActor
@Observable
final class SweepModel {
    var screen: Screen = .overview
    private(set) var onboardingStep: OnboardingStep = .preview
    private(set) var onboardingPending: Bool
    @ObservationIgnored private var onboardingReturn: Screen = .overview
    static let onboardingKey = "hasSeenAgentSweepTour"
    let development: DevModel
    private(set) var inventory: Inventory?
    private(set) var cacheByAgent: [Agent: Space] = [:]
    private(set) var cacheTotal = Space()
    private(set) var change: Int64?
    private(set) var history: UsageHistory
    var compareDays = false
    private(set) var historySaveFailed = false
    private(set) var scan: AgentScan = .idle
    private(set) var measuringOther = false
    private(set) var retention: Retention
    private(set) var review: Review?
    private(set) var completed = 0
    private(set) var movingCount = 0
    private(set) var stopping = false
    var historyAcknowledged = false
    var menuSize: Bool {
        didSet {
            defaults?.set(menuSize, forKey: "menuSize")
            updateIcon()
        }
    }
    var intervalMinutes: Int {
        didSet { defaults?.set(intervalMinutes, forKey: "intervalMinutes") }
    }

    @ObservationIgnored var updateIcon: () -> Void = {}
    @ObservationIgnored var checkForUpdates: (() -> Void)?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var moveTask: Task<Void, Never>?
    @ObservationIgnored private var scanNumber = 0
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var reviewOrigin: Screen = .overview
    #if DEV_PREVIEW
    @ObservationIgnored private(set) var finishSampleScan: ((Inventory?) -> Void)?
    #endif

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        development = DevModel(defaults: defaults)
        intervalMinutes = defaults?.object(forKey: "intervalMinutes") as? Int ?? 60
        menuSize = defaults?.bool(forKey: "menuSize") ?? false
        retention = Retention(days: defaults?.integer(forKey: "days") ?? 7)
        let savedHistory = defaults?.data(forKey: "usageByDay")
        history = UsageHistory(saved: savedHistory)
        // Existing installations that already have local scan history can replay the tour in Settings.
        onboardingPending = defaults != nil && defaults?.bool(forKey: Self.onboardingKey) != true && savedHistory == nil
    }

    /// The launch and tour completion share the ordinary startup scan path.
    func startAtLaunch() {
        if onboardingPending { screen = .onboarding }
        else { startLaunchScans() }
    }

    private func startLaunchScans() {
        if inventory == nil { refresh() }
        development.scanIfDue(minutes: intervalMinutes)
    }

    func showOnboarding() {
        guard case .settings(let fromDevelopment) = screen else { return }
        onboardingReturn = .settings(fromDevelopment: fromDevelopment)
        onboardingStep = .preview
        screen = .onboarding
    }

    func showOnboardingStep(_ step: OnboardingStep) {
        guard case .onboarding = screen else { return }
        onboardingStep = step
    }

    func finishOnboarding() {
        guard case .onboarding = screen else { return }
        screen = onboardingReturn
        onboardingStep = .preview
        if onboardingPending {
            onboardingPending = false
            defaults?.set(true, forKey: Self.onboardingKey)
            startLaunchScans()
        }
    }

    func scanIfDue() {
        guard !onboardingPending, intervalMinutes > 0, review == nil, !development.executing else { return }
        development.scanIfDue(minutes: intervalMinutes)
        if let lastAttempt, -lastAttempt.timeIntervalSinceNow < Double(intervalMinutes) * 60 { return }
        refresh()
    }

    func showActivity() {
        compareDays = history.days.count >= 3
        screen = .activity
    }

    var activityBaseline: Measurement? {
        if compareDays { return history.days.count > 1 ? history.days.first : nil }
        return history.previous
    }

    var activityMatchesScan: Bool {
        guard let inventory, !measuringOther, scan != .failed, inventory.incomplete.isEmpty else { return false }
        return inventory.date == history.days.last?.date
    }

    func refresh() {
        if case .scanning = scan { return }
        guard !onboardingPending, moveTask == nil, review == nil else { return }
        lastAttempt = Date()
        scan = .scanning("Checking folders…")
        scanNumber += 1
        let number = scanNumber
        #if DEV_PREVIEW
        // A simulated cleanup must never trigger a rescan of the user's home.
        finishSampleScan = { [weak self] in self?.finishScan($0, number: number) }
        #else
        scanTask = Task.detached(priority: .utility) { [self] in
            do {
                let snapshot = try Scanner().scan(progress: { source, index in
                    Task { @MainActor in
                        guard number == scanNumber, case .scanning = scan else { return }
                        scan = .scanning("Checking \(source.agent.rawValue) · \(index + 1) of \(Catalog.sources.count)")
                    }
                }, candidatesReady: { partial in
                    Task { @MainActor in
                        guard number == scanNumber, case .scanning = scan else { return }
                        if inventory == nil { display(partial, finished: false) }
                    }
                })
                await finishScan(snapshot, number: number)
            } catch {
                await finishScan(nil, number: number)
            }
        }
        #endif
    }

    func stopScan() {
        guard case .scanning = scan else { return }
        scanNumber += 1
        scanTask?.cancel()
        scanTask = nil
        scan = .stopped
        discardPartialScan()
    }

    private func discardPartialScan() {
        guard measuringOther else { return }
        measuringOther = false
        if review != nil {
            review = nil
            historyAcknowledged = false
            screen = .overview
        }
        inventory = nil
        updateTotals()
    }

    private func finishScan(_ snapshot: Inventory?, number: Int) {
        guard number == scanNumber, case .scanning = scan else { return }
        scanTask = nil
        if let snapshot {
            scan = .idle
            display(snapshot, finished: true)
        } else {
            scan = .failed
            discardPartialScan()
        }
    }

    func display(_ snapshot: Inventory, finished: Bool) {
        inventory = snapshot
        measuringOther = !finished
        updateTotals()
        if finished && snapshot.incomplete.isEmpty {
            history.record(snapshot)
            change = history.previous.map { snapshot.usage.total.bytes - $0.total }
            do {
                try defaults?.set(history.encoded(), forKey: "usageByDay")
                historySaveFailed = false
            } catch {
                historySaveFailed = true
            }
        } else {
            change = nil
        }
    }

    private func updateTotals() {
        var byAgent: [Agent: Space] = [:]
        for item in inventory?.candidates(retention: retention) ?? [] where item.kind == .cache {
            byAgent[item.source.agent, default: Space()].add(item.bytes)
        }
        cacheByAgent = byAgent
        cacheTotal = byAgent.values.reduce(Space(), +)
        updateIcon()
    }

    func setAge(days: Int) {
        let age = Retention(days: days)
        guard age != retention else { return }
        retention = age
        development.retentionChanged(age)
        defaults?.set(age.days, forKey: "days")
        updateTotals()
        if let current = review, let inventory {
            historyAcknowledged = false
            review = Review(inventory: inventory, agent: current.agent, retention: age,
                            preserving: current.selection)
        }
    }

    func beginReview(agent: Agent? = nil) {
        guard let inventory, moveTask == nil, scan != .failed else { return }
        if case .details = screen { reviewOrigin = screen }
        else { reviewOrigin = .overview }
        historyAcknowledged = false
        review = Review(inventory: inventory, agent: agent, retention: retention)
        screen = .review
    }

    func setHistory(_ enabled: Bool) {
        historyAcknowledged = false
        review?.setHistoryEnabled(enabled)
    }

    func select(_ items: [Item], _ checked: Bool) {
        historyAcknowledged = false
        review?.select(items, checked)
    }

    func leaveReview() {
        screen = reviewOrigin
        review = nil
        historyAcknowledged = false
    }

    func closePanel() {
        switch screen {
        case .moving, .done, .onboarding: return
        case .development: development.close()
        default:
            historyAcknowledged = false
            review = nil
            screen = .overview
        }
    }

    func showConfirmation() {
        guard case .review = screen, let review, !review.selection.isEmpty else { return }
        historyAcknowledged = false
        screen = .confirmation
    }

    func confirmMove() {
        guard case .confirmation = screen, moveTask == nil,
              let plan = review?.confirm(historyAcknowledged: historyAcknowledged) else { return }
        stopScan()
        scan = .idle
        review = nil
        historyAcknowledged = false
        completed = 0
        stopping = false
        movingCount = plan.items.count
        screen = .moving
        moveTask = Task.detached(priority: .userInitiated) { [self] in
            let outcome = Trash.execute(plan) { count in
                Task { @MainActor in completed = count }
            }
            await finishMove(outcome)
        }
    }

    func stopMove() {
        stopping = true
        moveTask?.cancel()
    }

    private func finishMove(_ outcome: Outcome) {
        moveTask = nil
        screen = .done(outcome)
        inventory = nil
        updateTotals()
        refresh()
    }

    func reveal(_ relative: String) {
        guard Rule.validPath(relative) else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(relative)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

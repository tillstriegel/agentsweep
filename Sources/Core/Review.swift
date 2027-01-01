import Foundation

struct ItemGroup: Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let agent: Agent
        let kind: Kind
        let archived: Bool

        init(_ item: Item) {
            agent = item.source.agent
            kind = item.kind
            archived = item.source.root == ".codex/archived_sessions"
        }

        var title: String { archived ? "Archived chats" : kind.rawValue }
    }

    let id: ID
    let items: [Item]
    let space: Space

    init(id: ID, items: [Item]) {
        self.id = id
        self.items = items.sorted {
            $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id
        }
        self.space = items.space
    }
}

struct Review: Sendable {
    let agent: Agent?
    let groups: [ItemGroup]
    let retention: Retention
    private(set) var historyEnabled = false
    private(set) var selection = Set<String>()

    init(inventory: Inventory, agent: Agent? = nil, retention: Retention,
         preserving previousSelection: Set<String>? = nil) {
        self.agent = agent
        self.retention = retention
        let candidates = inventory.candidates(for: agent, retention: retention)
        groups = Dictionary(grouping: candidates, by: ItemGroup.ID.init)
            .map(ItemGroup.init).sorted { $0.space.bytes > $1.space.bytes }
        selection = Set(candidates.lazy.filter { $0.kind == .cache }.map(\.id))
        if let previousSelection { selection.formIntersection(previousSelection) }
    }

    var selected: [Item] {
        groups.flatMap { group in group.items.filter { selection.contains($0.id) } }
    }

    // The panels only need counts and sizes. Build the full list of selected files at confirmation.
    struct Summary {
        var byGroup: [ItemGroup.ID: Space] = [:]
        var total = Space()
        var history = Space()

        subscript(_ group: ItemGroup) -> Space { byGroup[group.id] ?? Space() }
    }

    func selectedSpace(in items: [Item]) -> Space {
        var amount = Space()
        for item in items where selection.contains(item.id) { amount.add(item.bytes) }
        return amount
    }

    var summary: Summary {
        var result = Summary()
        guard !selection.isEmpty else { return result }
        for group in groups where historyEnabled || !group.id.kind.needsOptIn {
            let amount = selectedSpace(in: group.items)
            result.byGroup[group.id] = amount
            result.total = result.total + amount
            if group.id.kind.needsOptIn { result.history = result.history + amount }
        }
        return result
    }

    mutating func setHistoryEnabled(_ enabled: Bool) {
        historyEnabled = enabled
        if !enabled {
            for group in groups where group.id.kind.needsOptIn { select(group.items, false) }
        }
    }

    mutating func select(_ items: [Item], _ checked: Bool) {
        for item in items {
            if !checked {
                selection.remove(item.id)
            } else if item.kind == .cache || (item.kind.needsOptIn && historyEnabled) {
                selection.insert(item.id)
            }
        }
    }

    // Only the confirmation screen can turn the current, explicit selection into a plan.
    func confirm(historyAcknowledged: Bool) -> CleanupPlan? {
        let items = selected
        guard !items.isEmpty else { return nil }
        let hasHistory = items.contains { $0.kind.needsOptIn }
        guard !hasHistory || (historyEnabled && historyAcknowledged) else { return nil }
        return CleanupPlan(items: items, retention: retention, historyApproved: hasHistory)
    }
}

struct CleanupPlan: Sendable {
    let items: [Item]
    let retention: Retention
    let historyApproved: Bool

    fileprivate init(items: [Item], retention: Retention, historyApproved: Bool) {
        self.items = items
        self.retention = retention
        self.historyApproved = historyApproved
    }
}

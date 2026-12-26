import Foundation

struct Space: Equatable, Sendable {
    var bytes: Int64 = 0
    var count = 0

    mutating func add(_ size: Int64) {
        bytes += size
        count += 1
    }

    static func + (left: Self, right: Self) -> Self {
        Self(bytes: left.bytes + right.bytes, count: left.count + right.count)
    }
}

struct Breakdown: Sendable {
    var caches = Space()
    var history = Space()
    var other = Space()
    var total: Space { caches + history + other }

    mutating func add(_ bytes: Int64, to kind: Kind) {
        switch kind {
        case .cache: caches.add(bytes)
        case .logs, .chats: history.add(bytes)
        case .other: other.add(bytes)
        }
    }

    static func + (left: Self, right: Self) -> Self {
        Self(caches: left.caches + right.caches, history: left.history + right.history,
             other: left.other + right.other)
    }
}

// mtime alone does not distinguish an edited file from a replacement with an old timestamp.
struct Fingerprint: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: Int64
    let bytes: Int64
    let modifiedSeconds: Int
    let modifiedNanos: Int
    let changedSeconds: Int
    let changedNanos: Int

    var modified: Date {
        Date(timeIntervalSince1970: Double(modifiedSeconds) + Double(modifiedNanos) / 1e9)
    }
}

struct Item: Identifiable, Sendable {
    let source: Source
    let subpath: String
    let kind: Kind
    let fingerprint: Fingerprint
    let id: String
    var bytes: Int64 { fingerprint.bytes }

    init(source: Source, subpath: String, kind: Kind, fingerprint: Fingerprint) {
        self.source = source
        self.subpath = subpath
        self.kind = kind
        self.fingerprint = fingerprint
        id = source.root + "/" + subpath
    }
}

extension Sequence where Element == Item {
    var space: Space { reduce(into: Space()) { $0.add($1.bytes) } }
}

struct Location: Identifiable, Sendable {
    let source: Source
    var usage = Breakdown()
    var items: [Item] = []
    var incomplete = false
    var id: String { source.id }
}

struct AgentUsage: Identifiable, Sendable {
    let agent: Agent
    let locations: [Location]
    let usage: Breakdown
    var id: Agent { agent }

    init(agent: Agent, locations: [Location]) {
        self.agent = agent
        self.locations = locations.sorted { $0.usage.total.bytes > $1.usage.total.bytes }
        usage = locations.reduce(Breakdown()) { $0 + $1.usage }
    }
}

struct Inventory: Sendable {
    let date: Date
    let freeBytes: Int64?
    let agents: [AgentUsage]
    let usage: Breakdown
    let incomplete: [Source]

    init(date: Date, freeBytes: Int64?, locations: [Location]) {
        self.date = date
        self.freeBytes = freeBytes
        incomplete = locations.filter(\.incomplete).map(\.source)
        usage = locations.reduce(Breakdown()) { $0 + $1.usage }
        let byAgent = Dictionary(grouping: locations.filter { $0.usage.total.count > 0 }) { $0.source.agent }
        agents = byAgent.map(AgentUsage.init).sorted { $0.usage.total.bytes > $1.usage.total.bytes }
    }

    func candidates(for agent: Agent? = nil, retention: Retention) -> [Item] {
        agents.filter { agent == nil || $0.agent == agent }
            .flatMap(\.locations).flatMap(\.items).filter {
                retention.permits($0.kind, modified: $0.fingerprint.modified, at: date)
            }
    }
}

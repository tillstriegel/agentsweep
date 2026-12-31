import Foundation

// Store daily totals only. File names, project names and selections stay out of preferences.
struct Measurement: Codable, Sendable {
    private struct Categories: Codable, Sendable {
        let caches: Int64
        let history: Int64
        let other: Int64
    }

    let date: Date
    let bytesBySource: [String: Int64]
    // Older versions saved totals without a breakdown. Keep those readings useful.
    private let categories: [String: Categories]?
    var total: Int64 { bytesBySource.values.reduce(0, +) }

    init(_ inventory: Inventory) {
        date = inventory.date
        bytesBySource = Dictionary(uniqueKeysWithValues: inventory.agents.map {
            ($0.agent.rawValue, $0.usage.total.bytes)
        })
        categories = Dictionary(uniqueKeysWithValues: inventory.agents.map {
            ($0.agent.rawValue, Categories(caches: $0.usage.caches.bytes,
                                           history: $0.usage.history.bytes, other: $0.usage.other.bytes))
        })
    }

    func bytes(for agent: Agent) -> Int64 { bytesBySource[agent.rawValue, default: 0] }

    func changes(for agent: Agent, since before: Measurement) -> [Int64]? {
        guard let categories, let prior = before.categories else { return nil }
        let empty = Categories(caches: 0, history: 0, other: 0)
        let current = categories[agent.rawValue] ?? empty
        let previous = prior[agent.rawValue] ?? empty
        return [current.caches - previous.caches, current.history - previous.history, current.other - previous.other]
    }
}

struct UsageHistory: Sendable {
    private(set) var days: [Measurement]
    private(set) var previous: Measurement?

    init(saved: Data? = nil, now: Date = Date(), calendar: Calendar = .current) {
        if let saved,
           let readings = try? PropertyListDecoder().decode([Measurement].self, from: saved) {
            let range = Self.window(ending: now, calendar: calendar)
            days = readings.suffix(30).filter { range.contains($0.date) }
        } else {
            days = []
        }
    }

    private static func window(ending now: Date, calendar: Calendar) -> ClosedRange<Date> {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        return start...now
    }

    mutating func record(_ inventory: Inventory, calendar: Calendar = .current) {
        guard inventory.incomplete.isEmpty else { return }
        let current = Measurement(inventory)
        let today = calendar.startOfDay(for: current.date)
        let range = Self.window(ending: current.date, calendar: calendar)
        previous = days.last { range.contains($0.date) }
        days = days.filter { range.contains($0.date) && $0.date < today }
        days.append(current)
    }

    func encoded() throws -> Data {
        try PropertyListEncoder().encode(days)
    }
}

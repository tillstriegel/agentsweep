import Foundation

// Store daily totals only. File names, project names and selections stay out of preferences.
struct Measurement: Codable, Sendable {
    let date: Date
    let bytesBySource: [String: Int64]
    var total: Int64 { bytesBySource.values.reduce(0, +) }

    init(_ inventory: Inventory) {
        date = inventory.date
        bytesBySource = Dictionary(uniqueKeysWithValues: inventory.agents.map {
            ($0.agent.rawValue, $0.usage.total.bytes)
        })
    }

    func bytes(for agent: Agent) -> Int64 { bytesBySource[agent.rawValue, default: 0] }
}

struct UsageHistory: Sendable {
    private(set) var days: [Measurement]
    private(set) var previous: Measurement?

    init(saved: Data? = nil) {
        if let saved,
           let readings = try? PropertyListDecoder().decode([Measurement].self, from: saved) {
            days = Array(readings.suffix(30))
        } else {
            days = []
        }
    }

    mutating func record(_ inventory: Inventory, calendar: Calendar = .current) {
        guard inventory.incomplete.isEmpty else { return }
        let current = Measurement(inventory)
        previous = days.last
        let today = calendar.startOfDay(for: current.date)
        let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        days = days.filter { $0.date >= start && $0.date < today }
        days.append(current)
    }

    func encoded() throws -> Data {
        try PropertyListEncoder().encode(days)
    }
}

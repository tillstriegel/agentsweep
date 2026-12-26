import Foundation

// A read-only diagnostic. It prints aggregate sizes and catalog labels, never file names.
@main
struct ScanReport {
    static func main() throws {
        let start = Date()
        let inventory = try Scanner().scan(candidatesReady: { partial in
            print("Review ready in \(String(format: "%.2f", -start.timeIntervalSinceNow)) s")
            print("First pass measured \(partial.usage.total.count) files")
        })
        print("Scan took \(String(format: "%.2f", -start.timeIntervalSinceNow)) s")
        let format = { (value: Int64) in ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
        print("Measured \(format(inventory.usage.total.bytes)) in \(inventory.usage.total.count) files")
        print("Home volume available \(format(inventory.freeBytes ?? 0))")
        print("Incomplete locations \(inventory.incomplete.count)")
        for source in inventory.incomplete { print("  \(source.agent.rawValue) / \(source.title)") }
        for agent in inventory.agents {
            print("\(agent.agent.rawValue)  \(format(agent.usage.total.bytes))")
            for location in agent.locations where location.usage.total.bytes > 1_000_000 {
                print("  \(location.source.title)  \(format(location.usage.total.bytes))  matched \(location.items.count)")
            }
        }
        for days in [1, 7, 30, 90] {
            let items = inventory.candidates(retention: Retention(days: days))
            print("Age \(days)d")
            for kind in [Kind.cache, .logs, .chats] {
                let space = items.filter { $0.kind == kind }.space
                print("  \(kind.rawValue)  \(space.count)  \(format(space.bytes))")
            }
        }
        if CommandLine.arguments.contains("--verify") {
            let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
            let caches = inventory.candidates(retention: Retention()).filter { $0.kind == .cache }
            let valid = caches.filter { Fingerprint.read(home + $0.id) == $0.fingerprint }
            print("Metadata recheck: \(valid.count) of \(caches.count) eligible caches unchanged.")
        }
    }
}

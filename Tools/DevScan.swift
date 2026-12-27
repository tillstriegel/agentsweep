import Foundation

@main
struct DevScan {
    static func main() throws {
        let start = Date()
        let disk = try DeveloperDisk()
        let inventory = try DevScanner(disk: disk).scan()
        let size = { (value: Int64) in ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
        print("Development scan took \(String(format: "%.2f", -start.timeIntervalSinceNow)) s")
        print("\(inventory.items.count) folders · \(size(inventory.space.bytes)) · \(inventory.incomplete) incomplete")
        for group in inventory.groups {
            let unblocked = group.items.filter { $0.protection(at: start, retention: Retention()) == nil }
            print("\(group.kind.rawValue): \(group.items.count) · \(size(group.space.bytes)) · \(unblocked.count) available for verification")
            if CommandLine.arguments.contains("--verify"), group.kind.isManagerStore {
                let matching = group.items.filter { item in
                    (try? DevVerifier.managerPath(item, disk: disk)) != nil
                }
                print("  The installed manager recognized \(matching.count) of \(group.items.count) locations.")
            }
            if CommandLine.arguments.contains("--verify"), [.swift, .xcode, .bytecode].contains(group.kind) {
                let checker = DevVerifier(disk: disk, retention: Retention(), now: start)
                var matching = Space()
                let sample = unblocked.prefix(10)
                for item in sample {
                    if let verified = try? checker.verify(item) { matching = matching + verified.space }
                }
                print("  Checked \(sample.count) locations. Matched \(matching.count) files · \(size(matching.bytes))")
            }
        }
        if CommandLine.arguments.contains("--review") {
            let started = Date()
            let verifier = DevVerifier(disk: disk, retention: Retention(), now: start)
            var firstResult: TimeInterval?
            var current: DevKind?
            let review = verifier.review(inventory.items, in: inventory.items) { result, type in
                if current != type {
                    current = type
                    let line = "\(Int(-started.timeIntervalSinceNow)) s · \(result.checked) checked · \(size(result.space.bytes)) verified · checking \(type.rawValue)\n"
                    FileHandle.standardError.write(Data(line.utf8))
                }
                if firstResult == nil && !result.plans.isEmpty { firstResult = -started.timeIntervalSinceNow }
            }
            if let firstResult { print("First result in \(String(format: "%.2f", firstResult)) s") }
            print("Read-only review took \(String(format: "%.2f", -started.timeIntervalSinceNow)) s")
            print("\(review.checked) checked · \(review.kept.count) kept · \(size(review.space.bytes)) verified")
            for (kind, plans) in Dictionary(grouping: review.plans, by: \.item.kind) {
                let total = plans.reduce(Space()) { $0 + $1.space }
                print("  \(kind.rawValue) · \(plans.count) locations · \(total.count) files · \(size(total.bytes))")
            }
            for (message, entries) in Dictionary(grouping: review.kept, by: \.reason) {
                print("  \(entries.count) kept · \(message)")
            }
        }
    }
}

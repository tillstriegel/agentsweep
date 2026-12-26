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
    }
}

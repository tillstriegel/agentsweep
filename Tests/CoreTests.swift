import Foundation

private enum TestError: Error { case expectedFailure }

@main
struct CoreTests {
    private static let uuid = "00000000-1111-2222-3333-444444444444"
    private static let name = "rollout-2025-01-02T03-04-05-\(uuid).jsonl"
    private static let scanDate = Date().addingTimeInterval(100 * 86_400)

    private static func check(_ value: @autoclosure () -> Bool, _ label: String,
                              line: UInt = #line) {
        guard value() else { fatalError("Line \(line) • \(label)") }
    }

    static func main() throws {
        rules()
        try dailyMeasurements()
        try scannerAndReview()
        print("PASS  All core checks. Trash operations were simulated.")
    }

    private static func dailyMeasurements() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dayZero = calendar.startOfDay(for: scanDate)
        let source = Catalog.byRoot[".codex/sessions"]!
        func snapshot(day: Int, bytes: Int64, incomplete: Bool = false) -> Inventory {
            let date = dayZero.addingTimeInterval(Double(day) * 86_400)
            let usage = Breakdown(history: Space(bytes: bytes, count: 1))
            let location = Location(source: source, usage: usage, incomplete: incomplete)
            return Inventory(date: date, freeBytes: nil, locations: [location])
        }
        var history = UsageHistory()
        for day in 1...35 {
            history.record(snapshot(day: day, bytes: Int64(day)), calendar: calendar)
        }
        check(history.days.count == 30 && history.days.first?.total == 6, "Retain a rolling 30-day window")
        history.record(snapshot(day: 35, bytes: 42), calendar: calendar)
        check(history.days.count == 30 && history.previous?.total == 35, "Keep only the latest reading per day")
        history.record(snapshot(day: 36, bytes: 0, incomplete: true), calendar: calendar)
        check(history.days.last?.bytes(for: .codex) == 42, "Do not report partial scans as reductions")
        let saved = try history.encoded()
        check(saved.range(of: Data(source.root.utf8)) == nil, "Do not save file paths in usage data")
        let next = snapshot(day: 37, bytes: 51)
        var restored = UsageHistory(saved: saved, now: next.date, calendar: calendar)
        restored.record(next, calendar: calendar)
        check(restored.previous?.total == 42 && restored.days.count == 29, "Compare after restart and skip missing days")
        let delta = restored.days.last!.changes(for: .codex, since: restored.previous!)
        check(delta == [0, 9, 0], "Distinguish history growth from caches and view-only files")
        let empty = Measurement(Inventory(date: next.date, freeBytes: nil, locations: []))
        check(empty.changes(for: .codex, since: restored.days.last!) == [0, -51, 0], "Disappearing source")
        check(restored.days.last!.changes(for: .codex, since: empty) == [0, 51, 0], "New source")

        let legacy = try PropertyListSerialization.data(fromPropertyList: [
            ["date": next.date, "bytesBySource": ["Codex": 50]]
        ], format: .binary, options: 0)
        var upgraded = UsageHistory(saved: legacy, now: next.date, calendar: calendar)
        upgraded.record(next, calendar: calendar)
        check(upgraded.previous?.total == 50, "Preserve totals from earlier releases")
        check(upgraded.days.last!.changes(for: .codex, since: upgraded.previous!) == nil,
              "Do not invent category changes for older versions")
        let muchLater = snapshot(day: 70, bytes: 100)
        let expired = UsageHistory(saved: saved, now: muchLater.date, calendar: calendar)
        check(expired.days.isEmpty, "Do not show expired readings while a new scan is pending")
        restored.record(muchLater, calendar: calendar)
        check(restored.previous == nil && restored.days.count == 1, "Do not compare with expired readings")
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        for month in [3, 10, 12] {
            let first = calendar.date(from: DateComponents(year: 2026, month: month, day: 15, hour: 23, minute: 45))!
            var rolling = UsageHistory()
            for offset in 0...33 {
                let date = calendar.date(byAdding: .day, value: offset, to: first)!
                rolling.record(Inventory(date: date, freeBytes: nil, locations: []), calendar: calendar)
            }
            check(rolling.days.count == 30 && rolling.days.first?.date == calendar.date(byAdding: .day, value: 4, to: first),
                  "Keep calendar days across clock changes and the new year")
        }
        print("PASS  Source totals, rolling window, partial scans and restart")
    }

    private static func rules() {
        check(Catalog.byRoot.count == Catalog.sources.count, "Source paths must be unique")
        for source in Catalog.sources {
            check(Rule.validPath(source.root), "Source roots must be relative")
            check(!source.root.contains(".."), "No traversal in catalog")
            let others = Catalog.sources.filter { $0.root.hasPrefix(source.root + "/") }
            check(others.isEmpty || (source.rule == .hermesOther &&
                Set(others.map(\.root)) == [".hermes/cache/uv", ".hermes/cache/pnpm", ".hermes/cache/web"]),
                "Only allow explicitly partitioned roots")
        }

        let patterns: [(Rule, String, Kind)] = [
            (.browser, "Default/Cache/Cache_Data/1234567890abcdef_0", .cache),
            (.browser, "Default/Code Cache/js/1234567890abcdef_1", .cache),
            (.browser, "Default/Cache/Cache_Data/index", .other),
            (.browser, "Local Storage/1234567890abcdef_0", .other),
            (.browser, "Code Cache/js/chat.jsonl", .other),
            (.codexCatalog, "remote_plugin_catalog/1234567890abcdef.json", .cache),
            (.codexCatalog, "other/1234567890abcdef.json", .other),
            (.codexCatalog, "codex_apps_tools/history.jsonl", .other),
            (.web, "example.org-1234567890abcdef.cache.md", .cache),
            (.web, "private-notes.md", .other),
            (.claudeCache, "changelog.md", .cache),
            (.claudeCache, "session.jsonl", .other),
            (.hermesSession, "request_dump_local_123.json", .logs),
            (.hermesSession, "sessions.json", .other),
            (.geminiSession, "project/chats/session-2025-01-01T10-40-42.json", .chats),
            (.geminiSession, "project/temp/session-2025-01-01.json", .other),
            (.geminiSession, "project/logs.json", .other),
            (.geminiCache, "Logs/app.log", .logs),
            (.geminiCache, "Updates/app.log", .other),
            (.log, "server.log.1.gz", .logs), (.log, "state.db", .other),
            (.log, "config.jsonl", .other), (.log, "server.log.lock", .other),
            (.codexSession, "2025/01/02/\(name).zst", .chats),
            (.codexSession, name, .chats),
            (.codexSession, "2025/01/02/\(name).backup", .other),
            (.codexSession, "unrelated/\(name)", .other),
            (.codexSession, "history.jsonl", .other),
            (.claudeSession, "example/\(uuid).jsonl", .chats),
            (.claudeSession, "example/\(uuid)/subagents/\(uuid).jsonl", .other),
            (.claudeSession, "example/memory/MEMORY.md", .other),
            (.uuidSession, "project/\(uuid).jsonl", .chats),
            (.piSession, "--path--/2025-01-02T11-10-10-123Z_\(uuid).jsonl", .chats),
            (.openClawSession, "main/sessions/\(uuid).jsonl", .chats),
            (.openClawSession, "main/agent/\(uuid).jsonl", .other),
            (.inventory, "user-data.log", .other)
        ]
        for (rule, path, expected) in patterns {
            check(rule.classify(path, root: "root") == expected, "Unexpected classification for \(path)")
        }
        for path in ["/server.log", "x/../server.log", "./server.log", "x//server.log", "a\0b.log",
                     "agent\nfile.log", "folder/.hidden/a.log", ".history.log", ""] {
            check(Rule.log.classify(path, root: "logs") == .other, "Unsafe path accepted")
        }

        let retention = Retention()
        for kind in [Kind.logs, .chats, .cache] {
            let days: Double = kind == .cache ? 7 : 30
            let cutoff = scanDate.addingTimeInterval(-days * 86_400)
            check(!retention.permits(kind, modified: cutoff, at: scanDate), "Exclude cutoff itself")
            check(retention.permits(kind, modified: cutoff.addingTimeInterval(-1), at: scanDate),
                  "Include files just before cutoff")
            check(!Retention(days: 180).permits(kind, modified: cutoff, at: scanDate), "Keep newer files")
        }
        check(!Retention(days: 1).permits(.chats, modified: scanDate.addingTimeInterval(-15 * 86_400),
                                           at: scanDate), "Never shorten history below 30 days")
        print("PASS  Catalog boundaries, file formats and age cutoffs")
    }

    private static func scannerAndReview() throws {
        // Fresh, tiny fixtures only. There is intentionally no cleanup or modification of existing files.
        let manager = FileManager.default
        let home = manager.currentDirectoryPath + "/.build/TestHomes/" + UUID().uuidString
        func put(_ path: String) throws {
            let url = URL(fileURLWithPath: home + "/" + path)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 65, count: 8192).write(to: url, options: .withoutOverwriting)
        }
        let cache = "Library/Caches/Codex/Default/Cache/Cache_Data/"
        let regular = cache + "abcdef1234567890_0"
        let linked = cache + "0123456789abcdef_1"
        let index = cache + "index"
        let log = ".hermes/logs/server.log.2"
        let chat = ".codex/sessions/2025/01/02/" + name + ".zst"
        let archive = ".codex/archived_sessions/" + name
        let second = ".claude/cache/changelog.md"
        let store = ".hermes/cache/pnpm/store/first"
        let database = ".hermes/state.db"
        let outside = "private/user.log"
        for path in [regular, linked, index, log, chat, archive, second, store, database, outside] { try put(path) }
        try manager.linkItem(atPath: home + "/" + linked, toPath: home + "/" + cache + "1123456789abcdef_1")
        try manager.createSymbolicLink(atPath: home + "/.hermes/logs/alias.log", withDestinationPath: home + "/" + outside)
        try manager.createSymbolicLink(atPath: home + "/.hermes/logs/nested", withDestinationPath: home + "/private")
        try manager.createSymbolicLink(atPath: home + "/.codex/log", withDestinationPath: home + "/private")
        try manager.createSymbolicLink(atPath: home + "/.factory", withDestinationPath: home + "/private")

        var early: Inventory?
        let inventory = try Scanner(home: home).scan(at: scanDate, candidatesReady: { early = $0 })
        let candidates = inventory.candidates(retention: Retention())
        let expected = Set([regular, log, chat, archive, second])
        check(Set(candidates.map(\.id)) == expected, "Scan only known files, reject links")
        check(Set(early!.candidates(retention: Retention()).map(\.id)) == expected, "First pass is complete for review")
        check(inventory.usage.total.count == 9, "Count a hard link and nested package store once")
        check(inventory.usage.other.count == 4, "Keep database, store, index and hard links view only")
        check(inventory.incomplete.contains { $0.root == ".codex/log" }, "Report skipped roots")
        check(inventory.candidates(for: .codex, retention: Retention()).count == 3, "Agent filter")
        for item in candidates {
            check(Fingerprint.read(home + "/" + item.id) == item.fingerprint, "Revalidation agrees with scan")
        }
        for path in [linked, ".hermes/logs/alias.log", ".hermes/logs/nested/user.log",
                     ".codex/log/user.log", ".hermes/logs", "missing"] {
            check(Fingerprint.read(home + "/" + path) == nil, "Never allow linked, absent or non-file paths")
        }
        print("PASS  Real directory scan, sizes, nested roots, symlinks, hard links and file identity")

        var review = Review(inventory: inventory, retention: Retention())
        check(review.selection == [regular, second], "Select eligible caches only")
        let archived = review.groups.first { $0.id.archived }!
        check(archived.items.map(\.id) == [archive], "Keep archived sessions separate from active sessions")
        let updated = Review(inventory: inventory, retention: Retention(days: 1), preserving: [second, chat])
        check(updated.selection == [second] && !updated.historyEnabled, "An age change must not expand the selection")
        review.select(candidates, true)
        check(review.selection == [regular, second], "Bulk select cannot bypass opt-in")
        let cachePlan = review.confirm(historyAcknowledged: true)!
        check(!cachePlan.historyApproved && cachePlan.items.count == 2, "No history permission for cache-only plan")
        review.setHistoryEnabled(true)
        check(review.selection == [regular, second], "Enabling history must not select it")
        review.select(candidates, true)
        check(review.confirm(historyAcknowledged: false) == nil, "Require a second confirmation")
        let approved = review.confirm(historyAcknowledged: true)!
        check(approved.items.count == 5 && approved.historyApproved, "Explicit history confirmation")
        review.setHistoryEnabled(false)
        check(review.selection == [regular, second], "Relocking removes sensitive selection")
        review.select(candidates, false)
        check(review.confirm(historyAcknowledged: true) == nil, "Forbid empty plans")
        print("PASS  History gate, acknowledgement, default selection and relocking")

        let eligible = approved.items
        for mask in 0..<(1 << eligible.count) {
            var sample = review
            sample.setHistoryEnabled(true)
            let subset = eligible.indices.filter { mask & (1 << $0) != 0 }.map { eligible[$0] }
            sample.select(subset, true)
            for enabled in [true, false] {
                sample.setHistoryEnabled(enabled)
                let summary = sample.summary
                let actual = sample.confirm(historyAcknowledged: true)?.items ?? []
                check(summary.total == actual.space, "Selected size must match confirmation")
                check(summary.history == actual.filter { $0.kind.needsOptIn }.space, "History size must match consent")
                for group in sample.groups {
                    check(summary[group] == actual.filter { ItemGroup.ID($0) == group.id }.space, "Group size must match selection")
                }
            }
        }
        print("PASS  Review totals match every subset of caches, logs and chats before and after relocking")

        var attempts: [String] = []
        let successful = Cleanup.run(cachePlan, now: scanDate, inspect: { Fingerprint.read(home + "/" + $0) },
                                     moveToTrash: { attempts.append($0) })
        check(successful.moved.count == 2 && Set(attempts) == [regular, second], "Send only checked caches")
        let result = Cleanup.run(approved, now: scanDate, inspect: { path in
            if path == chat { return nil }
            if path == regular { return Fingerprint.read(home + "/" + second) }
            return Fingerprint.read(home + "/" + path)
        }, moveToTrash: { path in
            if path == log { throw TestError.expectedFailure }
            check(path == second || path == archive, "Only unchanged, approved files pass")
        })
        check(result.moved.count == 2 && result.changed == 2 && result.failures == 1, "Partial failure")
        let earlyRun = Cleanup.run(approved, now: Date(), inspect: { Fingerprint.read(home + "/" + $0) },
                                   moveToTrash: { _ in fatalError("Age check bypassed") })
        check(earlyRun.changed == 5, "Recheck retention at execution time")
        let stopped = Cleanup.run(approved, now: scanDate, inspect: { _ in nil },
                                  moveToTrash: { _ in fatalError("Moved after stop") }, cancelled: { true })
        check(stopped.stopped == 5 && stopped.processed == 0, "Cancellation")
        let fake = Item(source: Catalog.byRoot[".codex/sessions"]!, subpath: "../cache/item",
                        kind: .cache, fingerprint: candidates[0].fingerprint)
        let forged = Inventory(date: scanDate, freeBytes: nil, locations: [
            Location(source: fake.source, usage: inventory.usage, items: [fake])
        ])
        let badPlan = Review(inventory: forged, retention: Retention()).confirm(historyAcknowledged: false)!
        let blocked = Cleanup.run(badPlan, now: scanDate, inspect: { _ in fake.fingerprint },
                                  moveToTrash: { _ in fatalError("Policy bypass") })
        check(blocked.changed == 1, "Reapply source policy for every approved path")
        for path in expected { check(manager.fileExists(atPath: home + "/" + path), "Fixtures are intact") }
        print("PASS  Simulated move, changed and missing files, cancellation, failure and policy checks")
    }
}

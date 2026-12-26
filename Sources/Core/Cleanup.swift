import Foundation

struct Outcome: Sendable {
    var moved = Space()
    var changed = 0
    var failures = 0
    var stopped = 0
    var processed: Int { moved.count + changed + failures }
}

enum Cleanup {
    // All operations on disk are injected. Tests and previews do not link the Trash adapter.
    static func run(
        _ plan: CleanupPlan,
        now: Date = Date(),
        inspect: (String) -> Fingerprint?,
        moveToTrash: (String) throws -> Void,
        cancelled: () -> Bool = { Task.isCancelled },
        progress: (Int) -> Void = { _ in }
    ) -> Outcome {
        var result = Outcome()
        var visited = Set<String>()
        for item in plan.items {
            if cancelled() {
                result.stopped = plan.items.count - result.processed
                break
            }
            defer {
                if result.processed % 20 == 0 { progress(result.processed) }
            }
            // Recompute the policy from the built-in catalog. Never rely on a UI label or a path prefix.
            guard let source = Catalog.byRoot[item.source.root], source == item.source,
                  source.rule.classify(item.subpath, root: source.root) == item.kind,
                  !item.kind.needsOptIn || plan.historyApproved,
                  plan.retention.permits(item.kind, modified: item.fingerprint.modified, at: now),
                  visited.insert(item.id).inserted, inspect(item.id) == item.fingerprint else {
                result.changed += 1
                continue
            }
            do {
                try moveToTrash(item.id)
                result.moved.add(item.bytes)
            } catch {
                // A failed Trash operation is final for this item. Never use a deletion fallback.
                result.failures += 1
            }
        }
        return result
    }
}

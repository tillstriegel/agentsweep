import Foundation

struct DevKept: Identifiable, Sendable {
    let item: DevArtifact
    let reason: String
    var id: String { item.id }
}

struct DevBatchReview: Sendable {
    private(set) var plans: [DevPlan] = []
    private(set) var kept: [DevKept] = []
    private(set) var space = Space()
    var checked: Int { plans.count + kept.count }

    // Only one side of a pair may be offered. This also keeps npm's recovery
    // archives out of a batch that uses them to verify a local installation.
    private var targets = PathIndex()
    private var recovery = PathIndex()

    // Index parents on both sides. A new selection only needs to check its own
    // path components, even when thousands of recovery copies are already in use.
    private struct PathIndex: Sendable {
        private(set) var paths = Set<String>()
        private var parents = Set<String>()

        mutating func insert(_ path: String) {
            guard paths.insert(path).inserted else { return }
            for index in path.indices where path[index] == "/" { parents.insert(String(path[..<index])) }
        }

        func overlaps(_ path: String) -> Bool {
            guard !paths.isEmpty else { return false }
            if paths.contains(path) || parents.contains(path) { return true }
            return path.indices.contains { path[$0] == "/" && paths.contains(String(path[..<$0])) }
        }
    }

    func isRecovery(_ item: DevArtifact) -> Bool {
        recovery.paths.contains(item.path.lowercased())
    }

    func canUseAsCopy(_ item: DevArtifact) -> Bool {
        !targets.paths.contains(item.path.lowercased())
    }

    mutating func keep(_ item: DevArtifact, _ reason: String) {
        kept.append(DevKept(item: item, reason: reason))
    }

    mutating func include(_ plan: DevPlan) {
        guard !plan.irreversible else { return keep(plan.item, ReviewBlock.separate.message) }
        let path = plan.item.path.lowercased()
        var references = plan.reference.map { [$0.lowercased()] } ?? []
        if case .folder(let copy) = plan.proof, !copy.packageInputs.isEmpty {
            references += DevRoots.stores.compactMap { $0.value == .npm ? $0.key.lowercased() : nil }
        }
        guard !targets.overlaps(path), !recovery.overlaps(path),
              !references.contains(where: {
                  targets.overlaps($0) || DevRoots.contains($0, path) || DevRoots.contains(path, $0)
              }) else {
            return keep(plan.item, ReviewBlock.recovery.message)
        }
        targets.insert(path)
        for reference in references { recovery.insert(reference) }
        plans.append(plan)
        space = space + plan.space
    }

    static func canConfirm(_ plans: [DevPlan], retention: Retention, roots: DevRoots) -> Bool {
        guard !plans.isEmpty else { return false }
        var review = Self()
        for plan in plans {
            guard plan.retention == retention, plan.roots == roots, plan.space.count > 0 else { return false }
            review.include(plan)
            guard review.kept.isEmpty else { return false }
        }
        return true
    }
}

extension DevVerifier {
    // All checks are read-only. Report why a location did not qualify instead of
    // silently dropping errors. Never run package managers or Docker in a batch.
    func review(_ items: [DevArtifact], in inventory: [DevArtifact],
                continuing previous: DevBatchReview = DevBatchReview(),
                progress: (DevBatchReview, DevKind) -> Void = { _, _ in }) -> DevBatchReview {
        // Resume with the recovery paths as well as the visible rows. A later
        // check must not offer a copy that an earlier result needs.
        var result = previous
        let finished = Set(previous.plans.map(\.item.id) + previous.kept.map(\.id))
        // A whole folder can only match another with the same number of files.
        // Keep the original inventory order within each bucket for the 12-copy limit.
        let byCount = Dictionary(grouping: inventory.lazy.filter(\.canCompare), by: \.space.count)
        var pending: [DevKind: [DevArtifact]] = [:]
        for item in items {
            if Task.isCancelled { return result }
            if finished.contains(item.id) { continue }
            if let reason = item.protection(at: now, retention: retention) {
                result.keep(item, reason)
            } else if item.kind.isManagerStore || item.kind == .docker {
                result.keep(item, ReviewBlock.separate.message)
            } else {
                pending[item.kind, default: []].append(item)
            }
        }

        // Make small, independent checks available before large environments.
        // Throttle snapshots so showing progress does not copy every intermediate array.
        let first: [DevKind] = [.next, .swift, .xcode, .node, .bytecode]
        let order = first + DevKind.allCases.filter { !first.contains($0) && $0 != .environment } + [.environment]
        var lastUpdate = Date.distantPast
        var lastKind: DevKind?
        for kind in order {
            guard let group = pending[kind] else { continue }
            let sorted = group.sorted {
                if kind == .bytecode || $0.space.bytes == $1.space.bytes { return $0.path < $1.path }
                return $0.space.bytes < $1.space.bytes
            }
            let step = kind == .bytecode ? 96 : 1
            for index in stride(from: 0, to: sorted.count, by: step) {
                if Task.isCancelled { return result }
                if kind != lastKind || lastUpdate.timeIntervalSinceNow < -0.2 {
                    progress(result, kind)
                    lastUpdate = Date()
                    lastKind = kind
                }
                do {
                    try autoreleasepool {
                        if kind == .bytecode {
                            let chunk = Array(sorted[index...].prefix(step))
                            try checkBytecode(chunk, into: &result)
                        } else if result.isRecovery(sorted[index]) {
                            result.keep(sorted[index], ReviewBlock.recovery.message)
                        } else {
                            let item = sorted[index]
                            let candidates = item.comparesArchives ? inventory : byCount[item.space.count] ?? []
                            let plan = try findMatch(item, in: candidates, allowing: result.canUseAsCopy)
                            result.include(plan)
                        }
                    }
                } catch is CancellationError { return result }
                catch {
                    for item in sorted[index...].prefix(step) {
                        result.keep(item, (error as? ReviewBlock ?? .unavailable).message)
                    }
                }
            }
        }
        return result
    }

    private func checkBytecode(_ items: [DevArtifact], into result: inout DevBatchReview) throws {
        let caches = CacheFiles(disk: disk, retention: retention, now: now)
        var compiler = PythonCache()
        var candidates: [DevArtifact] = []
        let valid = items.filter { (try? checkFolder($0)) != nil }
        let permitted = try GitGuard.permitted(valid.map(\.path), disk: disk)
        for item in items {
            do {
                try Task.checkCancellation()
                try checkFolder(item)
                guard permitted.contains(item.path) else { throw ReviewBlock.tracked }
                try caches.collectPython(item, into: &compiler)
                candidates.append(item)
            } catch is CancellationError { throw CancellationError() }
            catch { result.keep(item, (error as? ReviewBlock ?? .unavailable).message) }
        }
        do {
            let files = try compiler.verified(on: disk)
            let groups = Dictionary(grouping: files) { ($0.path as NSString).deletingLastPathComponent }
            for item in candidates {
                guard let matches = groups[item.path] else {
                    result.keep(item, ReviewBlock.noCache.message)
                    continue
                }
                result.include(DevPlan(item: item, retention: retention, roots: disk.roots, reference: nil,
                                       proof: .files(matches.sorted { $0.path < $1.path })))
            }
        } catch is CancellationError { throw CancellationError() }
        catch {
            for item in candidates { result.keep(item, (error as? ReviewBlock ?? .unavailable).message) }
        }
    }
}

import Foundation
import Darwin

struct DevPlan: Equatable, Sendable {
    enum Proof: Equatable, Sendable {
        case files([VerifiedFile])
        case folder(Rebuild)
        case manager(Rebuild, executable: String)
        case docker(DockerRecord)
    }

    let item: DevArtifact
    let retention: Retention
    let roots: DevRoots
    let reference: String?
    let proof: Proof
    private(set) var space: Space
    private(set) var selectedFiles: Set<String>?

    init(item: DevArtifact, retention: Retention, roots: DevRoots, reference: String?, proof: Proof) {
        self.item = item
        self.retention = retention
        self.roots = roots
        self.reference = reference
        self.proof = proof
        if case .files(let files) = proof {
            space = files.reduce(into: Space()) { $0.add($1.fingerprint.bytes) }
        } else {
            space = item.space
        }
    }

    // Keep every verified file in the proof, even when only some are selected.
    // A changed input or a different set of eligible files must invalidate the plan.
    func selectingFiles(_ paths: Set<String>) -> Self? {
        guard case .files(let files) = proof, !paths.isEmpty else { return nil }
        var unmatched = paths
        var amount = Space()
        for file in files where paths.contains(file.path) {
            guard unmatched.remove(file.path) != nil else { return nil }
            amount.add(file.fingerprint.bytes)
        }
        guard unmatched.isEmpty else { return nil }
        var copy = self
        copy.selectedFiles = amount.count == files.count ? nil : paths
        copy.space = amount
        return copy
    }

    func matches(_ checked: Self) -> Bool {
        guard item.id == checked.item.id else { return false }
        if let selectedFiles { return self == checked.selectingFiles(selectedFiles) }
        return self == checked
    }

    var irreversible: Bool {
        switch proof {
        case .manager, .docker: true
        default: false
        }
    }
}

struct DevVerifier {
    let disk: DeveloperDisk
    let retention: Retention
    let now: Date
    var docker: ([String]) throws -> [DockerRecord] = { _ in throw ReviewBlock.unsupported }
    var manager: (DevArtifact, DeveloperDisk) throws -> String = managerPath
    var inactive: (String) throws -> Void = checkIdle

    static func toolEnvironment(home: String) -> [String: String] {
        ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "COREPACK_HOME": home + "/.cache/node/corepack",
         "COREPACK_ENABLE_NETWORK": "0", "COREPACK_ENABLE_PROJECT_SPEC": "0", "COREPACK_DEFAULT_TO_LATEST": "0",
         "npm_config_offline": "true", "npm_config_ignore_scripts": "true",
         "npm_config_userconfig": "/dev/null", "npm_config_globalconfig": "/dev/null"]
    }

    static func managerPath(_ item: DevArtifact, disk: DeveloperDisk) throws -> String {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/sandbox-exec") else { throw ReviewBlock.unsupported }
        let home = disk.home
        let paths = item.kind == .uv ? [home + "/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv"] :
            [home + "/Library/pnpm/pnpm", "/opt/homebrew/bin/pnpm", "/usr/local/bin/pnpm"]
        guard let path = paths.first(where: FileManager.default.isExecutableFile) else { throw ReviewBlock.unsupported }
        let root = home + "/" + item.path
        let args = item.kind == .uv ? ["cache", "dir", "--cache-dir", root, "--offline", "--no-config"] :
            ["--store-dir", root, "store", "path"]
        let readOnly = "(version 1) (allow default) (deny network*) (deny file-write*)"
        let response = try LocalTool.run("/usr/bin/sandbox-exec", ["-p", readOnly, path] + args,
                                         environment: toolEnvironment(home: home), output: true)
        let actual = String(decoding: response.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard response.status == 0 else { throw ReviewBlock.unsupported }
        if item.kind == .pnpm {
            guard (actual as NSString).deletingLastPathComponent == root,
                  ["v3", "v10", "v11"].contains((actual as NSString).lastPathComponent),
                  let version = disk.metadata(item.path + "/" + (actual as NSString).lastPathComponent),
                  version.st_mode & S_IFMT == S_IFDIR
            else { throw ReviewBlock.unsupported }
        } else if actual != root { throw ReviewBlock.unsupported }
        return path
    }

    static func checkIdle(_ path: String) throws {
        let response = try LocalTool.run("/usr/sbin/lsof", ["-nP", "+w", "-F", "p", "+D", path],
                                         seconds: 45, output: true, includeWarnings: true)
        guard response.status == 1, response.data.isEmpty else { throw ReviewBlock.inUse }
    }

    func checkFolder(_ item: DevArtifact) throws {
        guard disk.roots.permitted(item.path, kind: item.kind),
              let info = disk.metadata(item.path), info.st_mode & S_IFMT == S_IFDIR,
              info.st_ino == item.inode, info.st_dev == item.device, !DeveloperDisk.protected(info)
        else { throw ReviewBlock.changed }
    }

    func verify(_ item: DevArtifact, reference: String? = nil) throws -> DevPlan {
        try Task.checkCancellation()
        if let reference, disk.roots.skips(reference, includingChildren: true) { throw ReviewBlock.unsafe }
        guard item.blocked == nil else { throw ReviewBlock.notVerified }
        guard item.protection(at: now, retention: retention) == nil else { throw ReviewBlock.recent }
        let proof: DevPlan.Proof
        if let record = item.docker {
            guard item == record.artifact, reference == nil, record.rebuildable, record.lastUse != nil,
                  try docker(record.filters(retention: retention)) == [record] else { throw ReviewBlock.changed }
            proof = .docker(record)
        } else {
            try checkFolder(item)
            let caches = CacheFiles(disk: disk, retention: retention, now: now)
            if reference == nil && item.hasGeneratedFiles {
                if item.kind == .node, retention.permits(.cache, modified: item.latest, at: now),
                   disk.metadata(item.path + "/.package-lock.json") != nil {
                    do {
                        let install = try Rebuild.npm(item, on: disk, now: now, retention: retention)
                        try inactive(disk.home + "/" + item.path)
                        proof = .folder(install)
                    } catch let reason as ReviewBlock where [.noArchive, .noInputs, .noMatch].contains(reason) {
                        guard disk.metadata(item.path + "/.cache/webpack") != nil else { throw reason }
                        proof = .files(try caches.check(item, reference: nil))
                    }
                } else {
                    proof = .files(try caches.check(item, reference: nil))
                }
            } else if item.fileReview && item.kind != .swift {
                guard item.needsCopy, reference != nil else { throw ReviewBlock.notVerified }
                proof = .files(try caches.check(item, reference: reference))
            } else {
                guard item.canCompare, let reference else { throw ReviewBlock.notVerified }
                guard retention.permits(.cache, modified: item.latest, at: now) else { throw ReviewBlock.recent }
                let copy = try Rebuild.compare(item, to: reference, on: disk, now: now, retention: retention)
                try inactive(disk.home + "/" + item.path)
                if item.kind.isManagerStore {
                    proof = .manager(copy, executable: try manager(item, disk))
                } else { proof = .folder(copy) }
            }
        }
        return DevPlan(item: item, retention: retention, roots: disk.roots, reference: reference, proof: proof)
    }

    static func peers(for item: DevArtifact, in candidates: [DevArtifact],
                      allowing: (DevArtifact) -> Bool = { _ in true }) -> [DevArtifact] {
        let name = (item.path as NSString).lastPathComponent
        var matches: [DevArtifact] = []
        for candidate in candidates {
            guard candidate.kind == item.kind, candidate.path != item.path, candidate.inode != item.inode else { continue }
            if !item.comparesArchives {
                guard candidate.space.count == item.space.count,
                      item.kind.isManagerStore || (candidate.path as NSString).lastPathComponent == name else { continue }
            }
            guard allowing(candidate) else { continue }
            matches.append(candidate)
            if matches.count == 12 { break }
        }
        return matches
    }

    // Prefer local regeneration. A separate build is a fallback for whole folders.
    func findMatch(_ item: DevArtifact, in candidates: [DevArtifact],
                   allowing: (DevArtifact) -> Bool = { _ in true }) throws -> DevPlan {
        var failure = ReviewBlock.notVerified
        if !item.needsCopy {
            do { return try verify(item) }
            catch let reason as ReviewBlock {
                guard item.canCompare, [.noCache, .noMatch, .noArchive, .noInputs].contains(reason) else { throw reason }
                failure = reason
            }
        }
        if !item.comparesArchives && !retention.permits(.cache, modified: item.latest, at: now) { throw ReviewBlock.recent }
        let peers = Self.peers(for: item, in: candidates, allowing: allowing)
        // A missing recipe will fail for every peer. Test it once before comparing
        // virtual environments, including ones that only contained newer bytecode.
        if !peers.isEmpty && item.kind == .environment {
            _ = try BuildInputs.read(for: .environment, parent: (item.path as NSString).deletingLastPathComponent, disk: disk)
        }
        for other in peers {
            do { return try verify(item, reference: other.path) }
            catch let reason as ReviewBlock {
                if [.recent, .tracked, .inUse, .changed, .unsupported].contains(reason) { throw reason }
                failure = reason
            }
        }
        throw failure
    }
}

struct DevOutcome: Sendable {
    var files = Outcome()
    var block: ReviewBlock?
    var toolFinished = false
    var toolUnconfirmed = false
}

enum DevCleanup {
    // Recheck nearby Python caches together, just as in the read-only review.
    // Only plans that still match in full can reach the same per-file checks.
    static func execute(_ plans: [DevPlan], acknowledged: Bool, verifier: DevVerifier,
                        trash: (String) throws -> Void, native: (DevPlan) throws -> Void,
                        progress: (Int) -> Void = { _ in }) -> DevOutcome {
        if plans.count == 1 {
            return execute(plans[0], acknowledged: acknowledged, verifier: verifier,
                           trash: trash, native: native, progress: progress)
        }
        guard acknowledged, DevBatchReview.canConfirm(plans, retention: verifier.retention, roots: verifier.disk.roots)
        else { return DevOutcome(block: .notVerified) }
        var result = DevOutcome()
        var remaining = plans[...]
        while let first = remaining.first {
            if Task.isCancelled { result.block = .cancelled; break }
            if first.item.kind == .bytecode {
                let chunk = remaining.prefix(48).prefix { $0.item.kind == .bytecode }
                let checked = verifier.review(chunk.map(\.item), in: []).plans
                for entry in chunk {
                    if Task.isCancelled { result.block = .cancelled; break }
                    guard checked.contains(where: entry.matches), case .files(let files) = entry.proof else {
                        result.files.changed += entry.space.count
                        continue
                    }
                    moveFiles(files, selected: entry.selectedFiles, on: verifier.disk,
                              trash: trash, progress: progress, into: &result)
                }
                remaining = remaining.dropFirst(chunk.count)
            } else {
                let offset = result.files.processed
                let partial = execute(first, acknowledged: acknowledged, verifier: verifier,
                                      trash: trash, native: native) { progress(offset + $0) }
                result.files.moved = result.files.moved + partial.files.moved
                result.files.failures += partial.files.failures
                result.files.changed += partial.files.changed
                if partial.block == .cancelled { result.block = .cancelled; break }
                if partial.block != nil { result.files.changed += first.space.count }
                remaining = remaining.dropFirst()
            }
            progress(result.files.processed)
        }
        if result.block == .cancelled {
            let total = plans.reduce(0) { $0 + $1.space.count }
            result.files.stopped = total - result.files.processed
        }
        return result
    }

    // All side effects are supplied by the release target. Rebuild the plan from scratch
    // and compare it with the exact proof and options the user just reviewed.
    static func execute(_ plan: DevPlan, acknowledged: Bool, verifier: DevVerifier,
                        trash: (String) throws -> Void, native: (DevPlan) throws -> Void,
                        progress: (Int) -> Void = { _ in }) -> DevOutcome {
        var result = DevOutcome()
        do {
            guard acknowledged, plan.retention == verifier.retention, plan.roots == verifier.disk.roots
            else { throw ReviewBlock.notVerified }
            let checked = try verifier.verify(plan.item, reference: plan.reference)
            guard plan.matches(checked) else { throw ReviewBlock.changed }
            try Task.checkCancellation()
            let disk = verifier.disk
            switch checked.proof {
            case .manager, .docker:
                if case .manager(let copy, _) = checked.proof { try copy.recheck(checked.item, on: disk) }
                try Task.checkCancellation()
                do {
                    try native(checked)
                    result.toolFinished = true
                } catch { result.toolUnconfirmed = true }
            case .folder(let copy):
                try copy.recheck(checked.item, on: disk)
                try Task.checkCancellation()
                guard let info = disk.metadata(plan.item.path), info.st_ino == plan.item.inode,
                      info.st_mode & S_IFMT == S_IFDIR else { throw ReviewBlock.changed }
                do {
                    try trash(checked.item.path)
                    result.files.moved = checked.space
                } catch { result.files.failures = checked.space.count }
            case .files(let files):
                moveFiles(files, selected: plan.selectedFiles, on: disk,
                          trash: trash, progress: progress, into: &result)
            }
        } catch is CancellationError { result.block = .cancelled }
        catch let reason as ReviewBlock { result.block = reason }
        catch { result.block = .unavailable }
        if result.block == .cancelled {
            result.files.stopped = plan.space.count - result.files.processed
        }
        return result
    }

    private static func moveFiles(_ files: [VerifiedFile], selected: Set<String>?, on disk: DeveloperDisk,
                                  trash: (String) throws -> Void,
                                  progress: (Int) -> Void, into result: inout DevOutcome) {
        for file in files where selected?.contains(file.path) ?? true {
            if Task.isCancelled { result.block = .cancelled; return }
            defer {
                if result.files.processed % 20 == 1 { progress(result.files.processed) }
            }
            guard file.inputUnchanged(on: disk),
                  let info = disk.metadata(file.path), Fingerprint.eligible(info) == file.fingerprint,
                  !DeveloperDisk.protected(info) else {
                result.files.changed += 1
                continue
            }
            do {
                try trash(file.path)
                result.files.moved.add(file.fingerprint.bytes)
            } catch { result.files.failures += 1 }
        }
    }
}

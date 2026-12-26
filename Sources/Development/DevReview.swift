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
    let roots: [String]
    let reference: String?
    let proof: Proof

    var irreversible: Bool {
        switch proof {
        case .manager, .docker: true
        default: false
        }
    }

    var space: Space {
        if case .files(let files) = proof {
            return files.reduce(into: Space()) { $0.add($1.fingerprint.bytes) }
        }
        return item.space
    }
}

struct DevVerifier {
    let disk: DeveloperDisk
    let retention: Retention
    let now: Date
    var extraRoots: [String] = []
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

    func verify(_ item: DevArtifact, reference: String? = nil) throws -> DevPlan {
        try Task.checkCancellation()
        guard item.blocked == nil else { throw ReviewBlock.notVerified }
        guard item.protection(at: now, retention: retention) == nil else { throw ReviewBlock.recent }
        let proof: DevPlan.Proof
        if let record = item.docker {
            guard item == record.artifact, reference == nil, record.rebuildable, record.lastUse != nil,
                  try docker(record.filters(retention: retention)) == [record] else { throw ReviewBlock.changed }
            proof = .docker(record)
        } else {
            guard DevRoots.permitted(item.path, kind: item.kind, extraRoots: extraRoots),
                  let info = disk.metadata(item.path), info.st_mode & S_IFMT == S_IFDIR,
                  info.st_ino == item.inode, info.st_dev == item.device, !DeveloperDisk.protected(info)
            else { throw ReviewBlock.changed }
            if item.fileReview && !(item.kind == .swift && reference != nil) {
                guard item.needsCopy == (reference != nil) else { throw ReviewBlock.notVerified }
                let files = try CacheFiles(disk: disk, retention: retention, now: now)
                    .check(item, reference: reference)
                proof = .files(files)
            } else {
                guard let reference else { throw ReviewBlock.notVerified }
                let copy = try Rebuild.compare(item, to: reference, on: disk, now: now, retention: retention)
                try inactive(disk.home + "/" + item.path)
                if item.kind.isManagerStore {
                    proof = .manager(copy, executable: try manager(item, disk))
                } else { proof = .folder(copy) }
            }
        }
        return DevPlan(item: item, retention: retention, roots: extraRoots, reference: reference, proof: proof)
    }

    static func peers(for item: DevArtifact, in candidates: [DevArtifact]) -> [DevArtifact] {
        candidates.filter { candidate in
            candidate.kind == item.kind && candidate.path != item.path && candidate.inode != item.inode &&
                (item.fileReview || candidate.space.count == item.space.count)
        }
    }

    // Try independent local copies first. Keep the comparison bounded for large workspaces.
    func findMatch(_ item: DevArtifact, in candidates: [DevArtifact]) throws -> DevPlan {
        if !item.needsCopy { return try verify(item) }
        let peers = Self.peers(for: item, in: candidates)
        var failure = ReviewBlock.notVerified
        for other in peers.prefix(12) {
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
    var moved = Space()
    var errors = 0
    var block: ReviewBlock?
    var toolFinished = false
    var toolUnconfirmed = false
}

enum DevCleanup {
    // All side effects are supplied by the release target. Rebuild the plan from scratch
    // and compare it with the exact proof and options the user just reviewed.
    static func execute(_ plan: DevPlan, acknowledged: Bool, verifier: DevVerifier,
                        trash: (String) throws -> Void, native: (DevPlan) throws -> Void,
                        progress: (Int) -> Void = { _ in }) -> DevOutcome {
        var result = DevOutcome()
        do {
            guard acknowledged, plan.retention == verifier.retention, plan.roots == verifier.extraRoots
            else { throw ReviewBlock.notVerified }
            let checked = try verifier.verify(plan.item, reference: plan.reference)
            guard checked == plan else { throw ReviewBlock.changed }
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
                    result.moved = checked.space
                } catch { result.errors = 1 }
            case .files(let files):
                for (index, file) in files.enumerated() {
                    try Task.checkCancellation()
                    guard file.inputUnchanged(on: disk),
                          let info = disk.metadata(file.path), Fingerprint.eligible(info) == file.fingerprint,
                          !DeveloperDisk.protected(info) else {
                        result.errors += 1
                        continue
                    }
                    do {
                        try trash(file.path)
                        result.moved.add(file.fingerprint.bytes)
                    } catch { result.errors += 1 }
                    if index % 20 == 0 { progress(index + 1) }
                }
            }
        } catch is CancellationError { result.block = .cancelled }
        catch let reason as ReviewBlock { result.block = reason }
        catch { result.block = .unavailable }
        return result
    }
}

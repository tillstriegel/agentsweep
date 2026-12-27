import Foundation

// Only the app links this adapter. The test, scan and preview executables cannot call it.
enum Trash {
    static func execute(_ plan: CleanupPlan, progress: @Sendable (Int) -> Void) -> Outcome {
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        return Cleanup.run(plan, inspect: { Fingerprint.read(home + $0) }, moveToTrash: { path in
            try autoreleasepool {
                let url = URL(fileURLWithPath: home + path, isDirectory: false)
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        }, progress: progress)
    }
}

extension Trash {
    static func development(_ plans: [DevPlan], acknowledged: Bool,
                            progress: @Sendable (Int) -> Void) -> DevOutcome {
        guard let plan = plans.first else { return DevOutcome(block: .notVerified) }
        guard let disk = try? DeveloperDisk() else { return DevOutcome(block: .notLocal) }
        let verifier = DevVerifier(disk: disk, retention: plan.retention, now: Date(), extraRoots: plan.roots,
                                   docker: { try DockerQuery(home: disk.home).records(filters: $0) })
        return DevCleanup.execute(plans, acknowledged: acknowledged, verifier: verifier, trash: { path in
            try autoreleasepool {
                let url = URL(fileURLWithPath: disk.home + "/" + path)
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        }, native: { checked in
            switch checked.proof {
            case .docker(let record):
                let query = try DockerQuery(home: disk.home)
                let filters = try record.filters(retention: checked.retention)
                guard try query.records(filters: filters) == [record] else { throw ReviewBlock.changed }
                let result = try LocalTool.run(DockerQuery.buildx,
                    ["prune", "--builder", "default"] + filters + ["--force"],
                    environment: query.environment, seconds: 90)
                guard result.status == 0, try !query.records().contains(where: { $0.id == record.id })
                else { throw ReviewBlock.unavailable }
            case .manager(_, let executable):
                try pruneStore(checked.item, disk: disk, using: executable)
            default: throw ReviewBlock.unsupported
            }
        }, progress: progress)
    }

    private static func pruneStore(_ item: DevArtifact, disk: DeveloperDisk, using executable: String) throws {
        guard DevRoots.stores[item.path] == item.kind, item.kind.isManagerStore,
              try DevVerifier.managerPath(item, disk: disk) == executable,
              disk.metadata(item.path)?.st_ino == item.inode else { throw ReviewBlock.changed }
        // Keep the package manager's writes inside the verified store. Refuse to run
        // without this restriction, even when the host does not support sandbox-exec.
        let profile = """
            (version 1)
            (allow default)
            (deny network*)
            (deny file-write*)
            (allow file-write* (subpath (param "STORE")))
            """
        let root = disk.home + "/" + item.path
        let args = item.kind == .uv
            ? ["cache", "prune", "--cache-dir", root, "--offline", "--no-config", "--no-python-downloads"]
            : ["--store-dir", root, "store", "prune"]
        let result = try LocalTool.run("/usr/bin/sandbox-exec",
            ["-D", "STORE=" + root, "-p", profile, executable] + args,
            environment: DevVerifier.toolEnvironment(home: disk.home),
            seconds: 120)
        guard result.status == 0 else { throw ReviewBlock.unavailable }
    }
}

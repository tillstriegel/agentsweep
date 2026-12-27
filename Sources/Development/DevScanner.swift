import Darwin
import Foundation

final class DevScanner {
    private let disk: DeveloperDisk
    private var seenFolders = Set<ino_t>()
    private var sharedFiles = Set<ino_t>()
    private var result = DevInventory(date: Date())

    init(disk: DeveloperDisk) { self.disk = disk }

    func scan(extraRoots: [String] = [], at date: Date = Date(), docker: (() throws -> [DockerRecord])? = nil,
              progress: (String, Int) -> Void = { _, _ in }) throws -> DevInventory {
        result = DevInventory(date: date)
        seenFolders = []
        sharedFiles = []
        if let docker {
            progress("Docker", 0)
            do {
                let records = try docker()
                result.items += records.map(\.artifact)
                result.dockerStatus = records.isEmpty ? "Docker has no build records." : "Local Docker builder checked."
            } catch is CancellationError { throw CancellationError() }
            catch { result.dockerStatus = "Docker Desktop is offline or its local builder is unavailable." }
        }
        for (root, kind) in DevRoots.stores.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard disk.metadata(root) != nil else { continue }
            progress(kind.rawValue, result.items.count)
            try measure(root, kind: kind, inputs: nil)
        }
        for root in DevRoots.browsers where disk.metadata(root) != nil {
            progress(DevKind.playwright.rawValue, result.items.count)
            do {
                try disk.directory(root) { name, info in
                    guard info.st_mode & S_IFMT == S_IFDIR, DevRoots.browserInstall(name) else { return }
                    try self.measure(root + "/" + name, kind: .playwright, inputs: nil)
                }
            } catch is CancellationError { throw CancellationError() }
            catch { result.incomplete += 1 }
        }
        let roots = DevRoots.projects + extraRoots.filter(DevRoots.validExtraRoot)
        for root in Set(roots).sorted() {
            try Task.checkCancellation()
            guard disk.metadata(root) != nil else { continue }
            progress(root, result.items.count)
            try search(root, depth: 0, progress: progress)
        }
        return result
    }

    private func search(_ folder: String, depth: Int, progress: (String, Int) -> Void) throws {
        try Task.checkCancellation()
        guard depth <= 16 else { result.incomplete += 1; return }
        var names = Set<String>()
        var folders: [(String, ino_t)] = []
        do {
            let info = try disk.directory(folder) { name, info in
                guard info.st_dev == self.disk.device, !DeveloperDisk.offline(info) else { return }
                if info.st_mode & S_IFMT == S_IFREG { names.insert(name) }
                if info.st_mode & S_IFMT == S_IFDIR { folders.append((name, info.st_ino)) }
            }
            guard seenFolders.insert(info.st_ino).inserted else { return }
        } catch is CancellationError { throw CancellationError() }
        catch { result.incomplete += 1; return }

        for (name, inode) in folders {
            try Task.checkCancellation()
            guard !seenFolders.contains(inode), Rule.validPath(name) else { continue }
            let path = folder + "/" + name
            var kind = DevRoots.kind(name: name, parentNames: names)
            if kind == .environment || DevRoots.environments.contains(folder) {
                if disk.metadata(path + "/pyvenv.cfg") != nil { kind = .environment }
                else if name != ".venv" { kind = nil }
            }
            if let kind {
                if result.items.count % 20 == 0 || kind != .bytecode { progress(kind.rawValue, result.items.count) }
                try measure(path, kind: kind, inputs: names)
            } else if !name.hasPrefix(".") && !Self.excluded(name) {
                try search(path, depth: depth + 1, progress: progress)
            }
        }
    }

    private static func excluded(_ name: String) -> Bool {
        ["vendor", "Pods", "DerivedData", "Carthage", "Library", "System", "Trash"].contains(name)
            || ["app", "bundle", "framework", "photoslibrary", "xcodeproj", "xcworkspace"].contains((name as NSString).pathExtension)
    }

    private func measure(_ path: String, kind: DevKind, inputs: Set<String>?) throws {
        guard let root = disk.metadata(path), root.st_mode & S_IFMT == S_IFDIR,
              seenFolders.insert(root.st_ino).inserted else { return }
        var usage = Space()
        var latest = DeveloperDisk.modified(root)
        var oldestFile = Date.distantFuture
        var blocked: String?
        // A virtual environment can contain independently reproducible Python caches
        // even when we cannot verify the environment as a whole.
        if let inputs, kind != .swift, kind != .environment, !BuildInputs.hasRecipe(kind, in: inputs) {
            blocked = ReviewBlock.noInputs.message
        }
        if kind == .environment, disk.metadata(path + "/pyvenv.cfg") == nil {
            blocked = ReviewBlock.noInputs.message
        }
        if kind == .cargo, path != ".cargo/registry/cache" {
            blocked = "Source checkouts and indexes can contain local work. Only package archives can be verified."
        }
        if kind == .pnpm, path.hasSuffix("/pnpm") {
            blocked = "Only a versioned pnpm store can be verified."
        }
        do {
            try disk.walk(path) { _, info in
                let modified = DeveloperDisk.modified(info)
                latest = max(latest, modified)
                if DeveloperDisk.protected(info), kind.isManagerStore || (!kind.isGlobal && kind != .swift && kind != .bytecode) {
                    blocked = ReviewBlock.unsafe.message
                }
                guard info.st_mode & S_IFMT == S_IFREG else { return }
                oldestFile = min(oldestFile, modified)
                if info.st_nlink > 1 && !sharedFiles.insert(info.st_ino).inserted { return }
                usage.add(max(0, info.st_blocks) * 512)
            }
        } catch is CancellationError { throw CancellationError() }
        catch {
            result.incomplete += 1
            blocked = ReviewBlock.unavailable.message
        }
        guard usage.bytes > 0 || blocked == ReviewBlock.unavailable.message else { return }
        result.items.append(DevArtifact(path: path, kind: kind, space: usage, latest: latest,
                                        device: root.st_dev, inode: root.st_ino, blocked: blocked, oldestFile: oldestFile))
    }
}

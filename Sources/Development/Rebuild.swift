import CryptoKit
import Darwin
import Foundation

// Length prefixes prevent a path or a file from changing the boundary between two fields.
struct Evidence {
    private var hash = SHA256()

    mutating func add(_ data: Data) {
        var count = UInt64(data.count).bigEndian
        withUnsafeBytes(of: &count) { hash.update(bufferPointer: $0) }
        hash.update(data: data)
    }

    mutating func add(_ text: String) { add(Data(text.utf8)) }
    func digest() -> Data { Data(hash.finalize()) }
}

struct Rebuild: Equatable, Sendable {
    let reference: String?
    let instruction: String
    let stamp: Data
    let space: Space
    var originalIdentity: Data = Data()
    var referenceIdentity: Data = Data()
    var packageInputs: [VerifiedFile] = []

    func recheck(_ item: DevArtifact, on disk: DeveloperDisk) throws {
        try GitGuard.check(item.path, disk: disk)
        if let reference {
            try Self.independent(item.path, reference, disk: disk)
            guard try Tree.identity(of: reference, on: disk) == referenceIdentity else { throw ReviewBlock.changed }
        } else {
            guard item.kind == .node, !packageInputs.isEmpty else { throw ReviewBlock.notVerified }
            for input in packageInputs {
                guard let info = disk.metadata(input.path), Fingerprint.eligible(info) == input.fingerprint,
                      !DeveloperDisk.protected(info) else { throw ReviewBlock.changed }
            }
        }
        guard try Tree.identity(of: item.path, on: disk) == originalIdentity else { throw ReviewBlock.changed }
    }

    static func npm(_ item: DevArtifact, on disk: DeveloperDisk, now: Date, retention: Retention) throws -> Self {
        guard item.kind == .node, retention.permits(.cache, modified: item.latest, at: now) else { throw ReviewBlock.recent }
        try GitGuard.check(item.path, disk: disk)
        let install = try NpmInstall.check(item.path, on: disk)
        let original = try Tree.inspect(item.path, kind: .node, on: disk, install: install)
        guard original.inode == item.inode, original.space == item.space else { throw ReviewBlock.changed }
        guard retention.permits(.cache, modified: original.latest, at: now) else { throw ReviewBlock.recent }
        return Self(reference: nil, instruction: "npm ci", stamp: original.contents, space: original.space,
                    originalIdentity: original.identity, packageInputs: install.inputs)
    }

    static func compare(_ item: DevArtifact, to reference: String, on disk: DeveloperDisk,
                        now: Date, retention: Retention) throws -> Rebuild {
        let path = item.path
        try independent(path, reference, disk: disk)
        let parent = (path as NSString).deletingLastPathComponent
        let other = (reference as NSString).deletingLastPathComponent
        var evidence = Evidence()
        let instruction: String
        if item.kind == .playwright {
            let name = (path as NSString).lastPathComponent
            guard name == (reference as NSString).lastPathComponent, DevRoots.browserInstall(name) else {
                throw ReviewBlock.noMatch
            }
            instruction = "the same Playwright browser revision"
        } else if item.kind.isManagerStore {
            guard DevRoots.stores[path] == item.kind, item.kind != .pnpm || path.hasSuffix("/store") || path == ".pnpm-store"
            else { throw ReviewBlock.unsupported }
            instruction = "the verified \(item.kind.rawValue) copy"
        } else {
            guard (path as NSString).lastPathComponent == (reference as NSString).lastPathComponent else {
                throw ReviewBlock.sameTree
            }
            let inputs = try BuildInputs.read(for: item.kind, parent: parent, disk: disk)
            guard inputs == (try BuildInputs.read(for: item.kind, parent: other, disk: disk)) else {
                throw ReviewBlock.noMatch
            }
            for (file, data) in inputs.files.sorted(by: { $0.key < $1.key }) {
                evidence.add(file)
                evidence.add(data)
            }
            instruction = inputs.instruction
        }

        try GitGuard.check(path, disk: disk)
        let original = try Tree.inspect(path, kind: item.kind, on: disk)
        guard original.inode == item.inode, original.space == item.space else { throw ReviewBlock.changed }
        guard retention.permits(.cache, modified: original.latest, at: now) else { throw ReviewBlock.recent }
        let rebuilt = try Tree.inspect(reference, kind: item.kind, on: disk)
        guard original.contents == rebuilt.contents else { throw ReviewBlock.noMatch }
        evidence.add(original.identity)
        evidence.add(rebuilt.identity)
        evidence.add(original.contents)
        return Rebuild(reference: reference, instruction: instruction, stamp: evidence.digest(), space: original.space,
                       originalIdentity: original.identity, referenceIdentity: rebuilt.identity)
    }

    static func independent(_ path: String, _ reference: String, disk: DeveloperDisk) throws {
        guard Rule.validPath(path), Rule.validPath(reference),
              !DevRoots.contains(path.lowercased(), reference.lowercased()),
              !DevRoots.contains(reference.lowercased(), path.lowercased()),
              !reference.split(separator: "/").contains(where: {
                  [".trash", ".git", ".ssh", "sessions", "chats", "logs", "backups"].contains($0.lowercased())
              }),
              let original = disk.metadata(path), let other = disk.metadata(reference),
              original.st_mode & S_IFMT == S_IFDIR, other.st_mode & S_IFMT == S_IFDIR,
              !DeveloperDisk.protected(original), !DeveloperDisk.protected(other), original.st_ino != other.st_ino
        else { throw ReviewBlock.sameTree }
    }
}

private struct Tree {
    let inode: ino_t
    let contents: Data
    let identity: Data
    let space: Space
    let latest: Date

    private struct Entry {
        let digest: Data
        let identity: String
        let mode: mode_t
    }

    private static func stamp(_ info: stat) -> String {
        "\(info.st_ino):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec):\(info.st_size):\(info.st_mode):\(info.st_nlink)"
    }

    // Checks for edits made while the other copy was being hashed or the tool was checked.
    static func identity(of root: String, on disk: DeveloperDisk) throws -> Data {
        var entries = [String: String]()
        try disk.walk(root) { path, info in
            let name = String(path.dropFirst(root.count + 1))
            guard entries[name] == nil, !DeveloperDisk.protected(info) else { throw ReviewBlock.changed }
            entries[name] = stamp(info)
        }
        var evidence = Evidence()
        for name in entries.keys.sorted() {
            evidence.add(name)
            evidence.add(entries[name]!)
        }
        return evidence.digest()
    }

    static func inspect(_ root: String, kind: DevKind, on disk: DeveloperDisk, install: NpmInstall? = nil) throws -> Self {
        var entries: [String: Entry] = [:]
        var latest = Date.distantPast
        var space = Space()
        var inode: ino_t = 0
        try disk.walk(root) { path, info in
            guard !DeveloperDisk.protected(info) else { throw ReviewBlock.unsafe }
            latest = max(latest, DeveloperDisk.modified(info))
            if path == root { inode = info.st_ino }
            let name = String(path.dropFirst(root.count + 1))
            guard name.isEmpty || (Rule.validPath(name) && allowed(name, kind: kind)), entries[name] == nil else {
                throw ReviewBlock.unsafe
            }
            let digest: Data
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                if let install, !name.isEmpty, !install.directories.contains(name) { throw ReviewBlock.noMatch }
                digest = Data()
            case S_IFREG:
                guard info.st_nlink == 1, !disk.hasResourceFork(path) else { throw ReviewBlock.unsafe }
                space.add(info.st_blocks * 512)
                digest = try content(path, name: name, root: root, kind: kind, disk: disk)
                if let install, install.files[name] != digest { throw ReviewBlock.noMatch }
            case S_IFLNK:
                digest = try disk.safeLink(path: path, root: root, name: name, kind: kind)
                if let install, install.links[name] != String(data: digest, encoding: .utf8) { throw ReviewBlock.unsafe }
            default: throw ReviewBlock.unsafe
            }
            entries[name] = Entry(digest: digest, identity: stamp(info), mode: info.st_mode)
        }
        guard space.bytes > 0, recognized(entries, kind: kind) else { throw ReviewBlock.unsafe }
        if let install, space.count != install.files.count { throw ReviewBlock.noMatch }
        if kind == .environment {
            let config = try disk.read(root + "/pyvenv.cfg", maxBytes: 65_536)
            guard let text = String(data: config, encoding: .utf8),
                  text.split(whereSeparator: \.isNewline).contains(where: { $0.hasPrefix("home = /") }),
                  FileManager.default.isExecutableFile(atPath: disk.home + "/" + root + "/bin/python")
            else { throw ReviewBlock.noInputs }
        }
        var contents = Evidence()
        var identity = Evidence()
        for name in entries.keys.sorted() {
            try Task.checkCancellation()
            let entry = entries[name]!
            contents.add(name)
            contents.add(String(entry.mode))
            contents.add(entry.digest)
            identity.add(name)
            identity.add(entry.identity)
        }
        return Self(inode: inode, contents: contents.digest(), identity: identity.digest(),
                    space: space, latest: latest)
    }

    private static func content(_ path: String, name: String, root: String, kind: DevKind,
                                disk: DeveloperDisk) throws -> Data {
        if kind == .pnpm {
            if name == "v11/index.db" {
                guard try disk.read(path, maxBytes: 16, prefixOnly: true) == Data("SQLite format 3\0".utf8)
                else { throw ReviewBlock.unsafe }
            } else if name.contains("/files/") {
                guard let match = name.wholeMatch(of: /v(?:3|10|11)\/files\/([a-f0-9]{2})\/([a-f0-9]{126})(?:-exec)?/),
                      try disk.packageID(path) == String(match.1) + match.2 else { throw ReviewBlock.unsafe }
            }
        }
        if kind == .uv && name == "CACHEDIR.TAG" {
            let signature = Data("Signature: 8a477f597d28d172789f06886806bc55".utf8)
            guard try disk.read(path, maxBytes: signature.count, prefixOnly: true) == signature
            else { throw ReviewBlock.unsafe }
        }
        // venv writes the install path to these text files. Nothing else is normalized.
        if kind == .environment, name == "pyvenv.cfg" || name.hasPrefix("bin/") {
            let full = disk.home + "/" + root
            if let data = try? disk.read(path, maxBytes: 512 * 1024),
               let text = String(data: data, encoding: .utf8), !text.contains("\0"),
               !text.contains("<VENV_ROOT>"), (name == "pyvenv.cfg" || name == "bin/activate"
                || name == "bin/activate.fish" || name == "bin/activate.csh" || text.hasPrefix("#!" + full + "/bin/python")) {
                let normalized = text.replacingOccurrences(of: full, with: "<VENV_ROOT>")
                return Data(SHA256.hash(data: Data(normalized.utf8)))
            }
        }
        return try disk.digest(path)
    }

    private static func allowed(_ path: String, kind: DevKind) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if kind == .pnpm && path == "v11/index.db" { return true }
        if [".git", ".hg", ".svn", ".ssh", ".env", ".aws", ".gnupg", ".npmrc", ".pypirc", ".netrc",
            ".ds_store", "credentials", "credentials.json", "sessions", "chats", "history", "logs",
            "auth.json", "id_rsa", "id_ed25519", "checkouts", "repositories", "archives", "profiles",
            ".codex", ".claude", ".cursor", ".gemini", ".hermes", "session", "transcripts", "chat-history",
            "chat_history", "history.json", "history.jsonl", "chatstorage", "workspacestorage"].contains(name)
            || name.contains(".jsonl.") || name.contains(".sqlite-") || name.contains(".db-")
            || name.hasPrefix(".env.") || name.hasPrefix("__editable__") || name.contains(".log.") || name.hasSuffix(".dsym")
            || ["log", "jsonl", "ndjson", "sqlite", "sqlite3", "db", "pem", "key", "p12", "kdbx", "xcarchive", "xcuserstate",
                "mobileprovision", "egg-link"].contains((name as NSString).pathExtension) { return false }
        let top = path.split(separator: "/").first!
        switch kind {
        case .environment: return ["bin", "include", "lib", "lib64", "share", "pyvenv.cfg", ".gitignore", "CACHEDIR.TAG"].contains(top)
        case .uv:
            return [".gitignore", ".lock", "CACHEDIR.TAG"].contains(top)
                || top.wholeMatch(of: /(?:archive|builds|interpreter|sdists|simple|wheels|flat-index)-v[0-9]+/) != nil
        case .pnpm:
            let parts = path.split(separator: "/")
            return ["v3", "v10", "v11"].contains(top)
                && (parts.count == 1 || ["files", "links", "projects", "index"].contains(parts[1]))
        default: return true
        }
    }

    private static func recognized(_ entries: [String: Entry], kind: DevKind) -> Bool {
        func file(_ path: String) -> Bool { entries[path].map { $0.mode & S_IFMT == S_IFREG } == true }
        switch kind {
        case .node: return entries.keys.contains { $0.hasSuffix("/package.json") && file($0) }
        case .environment:
            return file("pyvenv.cfg") && entries["bin/python"] != nil &&
                entries.keys.contains { $0.hasSuffix(".dist-info/RECORD") && file($0) }
        case .swift: return file("build.db") || file("debug.yaml") || file("release.yaml")
        case .target: return file(".rustc_info.json") || file("CACHEDIR.TAG")
        case .next: return file("BUILD_ID") || file("build-manifest.json")
        case .gradleBuild: return entries["classes"] != nil || entries["libs"] != nil
        case .gradle: return entries["buildOutputCleanup"] != nil
        case .dist: return entries.keys.contains { name in
            file(name) && ["js", "mjs", "cjs", "html", "css", "whl", "gz"].contains((name as NSString).pathExtension)
        }
        case .uv: return file("CACHEDIR.TAG") && entries.keys.contains { $0.hasPrefix("wheels-v") }
        case .pnpm: return entries.keys.contains { $0.wholeMatch(of: /v[0-9]+\/files\/[a-f0-9]{2}\/[a-f0-9]{126}(-exec)?/) != nil }
        case .playwright:
            return file("INSTALLATION_COMPLETE") && entries.contains { name, entry in
                file(name) && entry.mode & 0o111 != 0 &&
                    ["ffmpeg-mac", "chrome-headless-shell", "Chromium", "firefox", "pw_run.sh"].contains((name as NSString).lastPathComponent)
            }
        default: return false
        }
    }
}

extension DeveloperDisk {
    func hasResourceFork(_ path: String) -> Bool {
        let count = getxattr(home + "/" + path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW)
        return count > 0 || count == -1 && errno != ENOATTR && errno != ENOTSUP
    }

    func safeLink(path: String, root: String, name: String, kind: DevKind) throws -> Data {
        let parent = (path as NSString).deletingLastPathComponent
        let fd = open(home + "/" + parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw ReviewBlock.unsafe }
        defer { close(fd) }
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let count = readlinkat(fd, (path as NSString).lastPathComponent, &buffer, buffer.count)
        guard count > 0, count < buffer.count, let target = String(bytes: buffer.prefix(count), encoding: .utf8)
        else { throw ReviewBlock.unsafe }
        let python = kind == .environment && name.wholeMatch(of: /bin\/python(3(\.[0-9]+)?)?/) != nil
        if python, target.wholeMatch(of: /(?:\/(?:usr\/bin|opt\/homebrew\/bin|usr\/local\/bin)\/)?python(3(\.[0-9]+)?)?/) != nil {
            if target.hasPrefix("/") && !FileManager.default.isExecutableFile(atPath: target) { throw ReviewBlock.unsafe }
            return Data(target.utf8)
        }
        guard kind == .node || kind == .uv || kind == .pnpm || kind == .playwright, !target.hasPrefix("/"),
              !target.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw ReviewBlock.unsafe }
        var components = parent.split(separator: "/")
        let floor = root.split(separator: "/").count
        for part in target.split(separator: "/") {
            if part == ".." {
                guard components.count > floor else { throw ReviewBlock.unsafe }
                components.removeLast()
            } else if part != "." { components.append(part) }
        }
        guard components.count > floor, metadata(components.joined(separator: "/")) != nil else { throw ReviewBlock.unsafe }
        return Data(target.utf8)
    }
}

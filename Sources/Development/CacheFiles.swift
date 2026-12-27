import CryptoKit
import Darwin
import Foundation

struct VerifiedFile: Equatable, Sendable {
    let path: String
    let fingerprint: Fingerprint
    let evidence: Data
    var input: String? = nil

    func inputUnchanged(on disk: DeveloperDisk) -> Bool {
        guard let input else { return true }
        guard let metadata = disk.metadata(input), Fingerprint.eligible(metadata) != nil,
              !DeveloperDisk.protected(metadata) else { return false }
        return (try? disk.digest(input)) == evidence
    }
}

// Verify only the entries with recovery inputs. A mixed cache is never a directory move.
struct CacheFiles {
    let disk: DeveloperDisk
    let retention: Retention
    let now: Date

    func check(_ item: DevArtifact, reference: String?) throws -> [VerifiedFile] {
        let root = item.path
        if let reference { try Rebuild.independent(root, reference, disk: disk) }
        if !item.kind.isGlobal { try GitGuard.check(root, disk: disk) }
        if item.kind == .node || item.kind == .next {
            return try webpack(item)
        }
        if item.kind == .bytecode || item.kind == .environment {
            var python = PythonCache()
            try collectPython(item, into: &python)
            let files = try python.verified(on: disk)
            guard !files.isEmpty else { throw ReviewBlock.noCache }
            return files.sorted { $0.path < $1.path }
        }
        var result: [VerifiedFile] = []
        try disk.walk(root) { path, info in
            guard let stamp = Fingerprint.eligible(info),
                  retention.permits(.cache, modified: stamp.modified, at: now), !DeveloperDisk.protected(info),
                  Rule.validPath(path) else { return }
            let name = String(path.dropFirst(root.count + 1))
            let input: Data?
            switch item.kind {
            case .xcode, .swift: input = try module(path: path, name: name, kind: item.kind)
            case .cargo, .npm, .pip, .gradle:
                guard let reference, Self.archive(name, kind: item.kind) else { return }
                let peer = reference + "/" + name
                guard let metadata = disk.metadata(peer), let copy = Fingerprint.eligible(metadata),
                      !DeveloperDisk.protected(metadata), copy.inode != stamp.inode, copy.size == stamp.size,
                      try validPayload(path: path, name: name, kind: item.kind) else { return }
                let digest = try disk.digest(peer)
                guard try disk.digest(path) == digest else { return }
                input = digest
            default: throw ReviewBlock.unsupported
            }
            guard let input, !disk.hasResourceFork(path) else { return }
            result.append(VerifiedFile(path: path, fingerprint: stamp, evidence: input,
                                       input: reference.map { $0 + "/" + name }))
        }
        guard !result.isEmpty else { throw reference == nil ? ReviewBlock.noCache : ReviewBlock.noMatch }
        return result.sorted { $0.path < $1.path }
    }

    // The environment itself stays intact. Only compiler output beside a readable
    // source module qualifies, even for environments without a dependency lock.
    func collectPython(_ item: DevArtifact, into python: inout PythonCache) throws {
        let env = item.kind == .environment
        let root = item.path
        if env {
            let config = try disk.read(root + "/pyvenv.cfg", maxBytes: 65_536)
            guard String(decoding: config, as: UTF8.self).split(whereSeparator: \.isNewline)
                .contains(where: { $0.hasPrefix("home = /") }) else { throw ReviewBlock.noInputs }
        }
        try disk.walk(env ? root + "/lib" : root) { path, info in
            guard path.hasSuffix(".pyc"), let stamp = Fingerprint.eligible(info),
                  retention.permits(.cache, modified: stamp.modified, at: now), !DeveloperDisk.protected(info),
                  Rule.validPath(path) else { return }
            let directory = (path as NSString).deletingLastPathComponent
            if env {
                let relative = directory.dropFirst(root.count + 1)
                guard relative.wholeMatch(of: /lib\/python3\.[0-9]+\/site-packages\/(?:[a-zA-Z0-9_]+\/)*__pycache__/)
                        != nil else { return }
            } else if directory != root { return }
            try python.consider(path: path, name: (path as NSString).lastPathComponent,
                                root: directory, stamp: stamp, disk: disk)
        }
    }

    // Restrict webpack cleanup to serialized packs. Next.js also keeps application
    // data (including fetch responses) under cache/, which must stay untouched.
    private func webpack(_ item: DevArtifact) throws -> [VerifiedFile] {
        let root = item.path + (item.kind == .next ? "/cache/webpack" : "/.cache/webpack")
        guard disk.metadata(root) != nil else { throw ReviewBlock.noCache }
        let parent = (item.path as NSString).deletingLastPathComponent
        let inputs = try BuildInputs.read(for: item.kind == .next ? .next : .dist, parent: parent, disk: disk)
        let source = parent + "/package.json"
        let digest = try disk.digest(source)
        guard let manifest = inputs.files["package.json"], Data(SHA256.hash(data: manifest)) == digest
        else { throw ReviewBlock.changed }
        var result: [VerifiedFile] = []
        try disk.walk(root) { path, info in
            guard let stamp = Fingerprint.eligible(info), !DeveloperDisk.protected(info),
                  retention.permits(.cache, modified: stamp.modified, at: now),
                  path.dropFirst(root.count + 1).wholeMatch(of: /(?:client|server|edge-server|default)-(?:development|production)(?:-fallback)?\/(?:index|[0-9]+)\.pack(?:\.gz)?(?:\.old)?/) != nil,
                  !disk.hasResourceFork(path) else { return }
            let compressed = path.hasSuffix(".gz") || path.hasSuffix(".gz.old")
            let header: Data
            let size: Int64
            if compressed {
                guard stamp.size <= 64 * 1024 * 1024 else { return }
                let bytes = try disk.read(path, maxBytes: 64 * 1024 * 1024)
                guard let decoded = try? Gzip.decode(bytes, limit: 128 * 1024 * 1024) else { return }
                header = decoded
                size = Int64(decoded.count)
            } else {
                header = try disk.read(path, maxBytes: 65_536, prefixOnly: true)
                size = stamp.size
            }
            guard Self.validPack(header, size: size) else { return }
            result.append(VerifiedFile(path: path, fingerprint: stamp, evidence: digest, input: source))
        }
        guard !result.isEmpty else { throw ReviewBlock.noCache }
        return result.sorted { $0.path < $1.path }
    }

    // webpack's FileMiddleware stores a version, section count and signed
    // lengths. Negative lengths describe references, which we never follow.
    private static func validPack(_ header: Data, size: Int64) -> Bool {
        guard header.count >= 12, header.starts(with: [0x77, 0x70, 0x63, 0x01]) else { return false }
        return header.withUnsafeBytes { bytes in
            let count = Int(bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            let start = 8 + 4 * count
            guard count > 0, start <= min(header.count, 65_536) else { return false }
            var total = Int64(start)
            for offset in stride(from: 8, to: start, by: 4) {
                let length = Int64(bytes.loadUnaligned(fromByteOffset: offset, as: Int32.self))
                guard length >= 0 || length < -8 else { return false }
                total += abs(length)
            }
            return total == size && total > start
        }
    }

    private func validPayload(path: String, name: String, kind: DevKind) throws -> Bool {
        if kind == .npm {
            let id = name.split(separator: "/").suffix(3).joined()
            return try disk.packageID(path) == id
        }
        let header = try disk.read(path, maxBytes: 512, prefixOnly: true)
        let zip = header.starts(with: [0x50, 0x4b, 0x03, 0x04])
        let gzip = header.starts(with: [0x1f, 0x8b, 0x08])
        switch kind {
        case .cargo: return gzip
        case .pip: return zip || (name.hasSuffix(".body") && gzip)
        case .gradle:
            if name.hasSuffix(".pom") { return header.range(of: Data("<project".utf8)) != nil }
            if name.hasSuffix(".module") { return header.range(of: Data("\"formatVersion\"".utf8)) != nil }
            return zip || (name.hasPrefix("build-cache-1/") && gzip)
        default: return false
        }
    }

    static func archive(_ path: String, kind: DevKind) -> Bool {
        switch kind {
        case .cargo:
            path.wholeMatch(of: /[a-z0-9._-]+-[a-f0-9]{16}\/[A-Za-z0-9_-]+-[0-9]+\.[0-9]+\.[0-9]+[-+.A-Za-z0-9_]*\.crate/) != nil
        case .npm:
            path.wholeMatch(of: /content-v2\/sha512\/[0-9a-f]{2}\/[0-9a-f]{2}\/[0-9a-f]{124}/) != nil
        case .pip:
            path.wholeMatch(of: /wheels\/(?:[a-f0-9]{2}\/){3}[a-f0-9]{40,64}\/[A-Za-z0-9_.+-]+\.whl/) != nil
                || path.wholeMatch(of: /http-v2\/(?:[a-f0-9]\/){5}[a-f0-9]{56}\.body/) != nil
        case .gradle:
            path.wholeMatch(of: /build-cache-1\/[a-f0-9]{32}/) != nil ||
                path.wholeMatch(of: /modules-2\/files-2\.1\/[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+\/[A-Za-z0-9._+-]+\/[0-9a-f]{40}\/[A-Za-z0-9._+-]+\.(?:jar|aar|pom|module)/) != nil
        default: false
        }
    }

    private func module(path: String, name: String, kind: DevKind) throws -> Data? {
        let components = name.split(separator: "/")
        guard let last = components.last,
              let match = last.wholeMatch(of: /([A-Za-z_][A-Za-z0-9_]*)-[A-Z0-9]{6,20}\.(swiftmodule|pcm)/) else { return nil }
        var folders = components.dropLast()
        if match.2 == "pcm" {
            guard folders.last?.wholeMatch(of: /[A-Z0-9]{6,20}/) != nil else { return nil }
            folders = folders.dropLast()
        }
        if kind == .xcode {
            guard folders == ["ModuleCache.noindex"] else { return nil }
        } else {
            guard folders == ["Modules"] || folders == ["ModuleCache"] ||
                    (folders.count == 3 && folders.last == "ModuleCache" && ["release", "debug"].contains(folders[1])
                     && folders[0].hasSuffix("-apple-macosx")) else { return nil }
        }
        let header = try disk.read(path, maxBytes: 131_072, prefixOnly: true)
        let module = String(match.1)
        guard header.count > 16_384, header.range(of: Data(module.utf8)) != nil else { return nil }
        let swift = match.2 == "swiftmodule"
        if swift {
            guard header.starts(with: [0xe2, 0x9c, 0xa8, 0x0e]),
                  header.range(of: Data("Apple Swift version".utf8)) != nil,
                  header.range(of: Data(".swiftinterface".utf8)) != nil else { return nil }
        } else {
            guard header.range(of: Data(".modulemap".utf8)) != nil,
                  header.range(of: Data("CPCH".utf8)) != nil,
                  header.starts(with: Data("CPCH".utf8)) ||
                    header.starts(with: [0xcf, 0xfa, 0xed, 0xfe]) && header.range(of: Data("__clangast".utf8)) != nil
            else { return nil }
        }
        let tools = [("/Library/Developer/CommandLineTools/usr/bin/swiftc",
                      "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"),
                     ("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc",
                      "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk")]
        let manager = FileManager.default
        for (compiler, sdk) in tools where manager.isExecutableFile(atPath: compiler) {
            let framework = sdk + "/System/Library/Frameworks/" + module + ".framework/Modules/"
            let roots = [sdk + "/usr/lib/swift/" + module + ".swiftmodule", framework + module + ".swiftmodule"]
            let inputs = swift ? roots.flatMap { directory in
                ((try? manager.contentsOfDirectory(atPath: directory)) ?? [])
                    .filter {
                        #if arch(arm64)
                        ["arm64e-apple-macos.swiftinterface", "arm64-apple-macos.swiftinterface"].contains($0)
                        #else
                        $0 == "x86_64-apple-macos.swiftinterface"
                        #endif
                    }
                    .map { directory + "/" + $0 }
            } : [framework + "module.modulemap"]
            if let source = inputs.sorted().first(where: manager.isReadableFile),
               let content = try? Data(contentsOf: URL(fileURLWithPath: source)), !content.isEmpty {
                return Data(SHA256.hash(data: content))
            }
        }
        return nil
    }
}

import Darwin
import Foundation
import CryptoKit

// All scan, comparison and revalidation paths are relative to one local home volume.
struct DeveloperDisk: Sendable {
    let home: String
    let device: dev_t
    let roots: DevRoots

    init(home: String = FileManager.default.homeDirectoryForCurrentUser.path, roots: DevRoots = DevRoots()) throws {
        self.home = home
        self.roots = roots
        let fd = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw ReviewBlock.notLocal }
        defer { close(fd) }
        var state = stat()
        var volume = statfs()
        guard fstat(fd, &state) == 0, fstatfs(fd, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw ReviewBlock.notLocal }
        device = state.st_dev
    }

    func relative(_ url: URL) throws -> String {
        let path = url.standardizedFileURL.path
        guard url.isFileURL, path.hasPrefix(home + "/") else { throw ReviewBlock.notLocal }
        let result = String(path.dropFirst(home.count + 1))
        guard Rule.validPath(result) else { throw ReviewBlock.notLocal }
        _ = try directory(result)
        return result
    }

    @discardableResult
    func directory(_ path: String, visit: ((String, stat) throws -> Void)? = nil) throws -> stat {
        guard Rule.validPath(path), !roots.skips(path) else { throw ReviewBlock.unsafe }
        let fd = open(home + "/" + path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw errno == ENOENT ? ReviewBlock.unavailable : ReviewBlock.notLocal }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == device, !Self.offline(info) else {
            throw ReviewBlock.notLocal
        }
        if let visit { try Directory.read(fd, includingSpecial: true, visit: visit) }
        return info
    }

    static func offline(_ info: stat) -> Bool { info.st_flags & UInt32(SF_DATALESS) != 0 }
    static func protected(_ info: stat) -> Bool {
        let flags = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_DATALESS)
        return info.st_uid != getuid() || info.st_flags & flags != 0 || info.st_mode & 0o6000 != 0
    }

    static func modified(_ info: stat) -> Date {
        Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
    }

    func metadata(_ path: String) -> stat? {
        guard Rule.validPath(path), !roots.skips(path) else { return nil }
        let fd = open(home + "/" + path, O_EVTONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == device, !Self.offline(info) else { return nil }
        return info
    }

    func read(_ path: String, maxBytes: Int = 4_194_304, prefixOnly: Bool = false) throws -> Data {
        var data = Data()
        try stream(path, limit: maxBytes, prefixOnly: prefixOnly) { data.append($0) }
        return data
    }

    func digest(_ path: String) throws -> Data {
        var hash = SHA256()
        try stream(path, limit: Int.max, prefixOnly: false) { hash.update(data: $0) }
        return Data(hash.finalize())
    }

    func packageID(_ path: String) throws -> String {
        var hash = SHA512()
        try stream(path, limit: Int.max, prefixOnly: false) { hash.update(data: $0) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func stream(_ path: String, limit: Int, prefixOnly: Bool,
                        consume: (Data) -> Void) throws {
        guard let initial = metadata(path), initial.st_mode & S_IFMT == S_IFREG,
              prefixOnly || initial.st_size <= limit else { throw ReviewBlock.unavailable }
        let fd = open(home + "/" + path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ReviewBlock.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        func unchanged() -> Bool {
            var info = stat()
            return fstat(fd, &info) == 0 && info.st_dev == device && info.st_ino == initial.st_ino
                && info.st_mode & S_IFMT == S_IFREG && info.st_size == initial.st_size
                && info.st_ctimespec.tv_sec == initial.st_ctimespec.tv_sec
                && info.st_ctimespec.tv_nsec == initial.st_ctimespec.tv_nsec
        }
        guard unchanged() else { throw ReviewBlock.changed }
        var remaining = min(limit, Int(initial.st_size))
        while remaining > 0 {
            try Task.checkCancellation()
            guard let block = try handle.read(upToCount: min(remaining, 256 * 1024)), !block.isEmpty
            else { throw ReviewBlock.changed }
            consume(block)
            remaining -= block.count
        }
        guard unchanged() else { throw ReviewBlock.changed }
    }

    // The visitor sees links as entries. It never descends into them.
    func walk(_ path: String, depth: Int = 0, visit: (String, stat) throws -> Void) throws {
        guard depth < 80, depth != 0 || (Rule.validPath(path) && !roots.skips(path, includingChildren: true))
        else { throw ReviewBlock.unsafe }
        let fd = open(home + "/" + path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw ReviewBlock.unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == device, !Self.offline(info) else {
            throw ReviewBlock.notLocal
        }
        if depth == 0 { try visit(path, info) }
        try Directory.read(fd, includingSpecial: true) { name, entry in
            guard entry.st_dev == device, !Self.offline(entry) else { throw ReviewBlock.notLocal }
            let child = path + "/" + name
            try visit(child, entry)
            if entry.st_mode & S_IFMT == S_IFDIR {
                try walk(child, depth: depth + 1, visit: visit)
            }
        }
        var after = stat()
        guard fstat(fd, &after) == 0 && info.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec
                && info.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else { throw ReviewBlock.changed }
    }
}

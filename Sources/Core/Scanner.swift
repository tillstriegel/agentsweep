import Darwin
import Foundation

extension Fingerprint {
    static func eligible(_ info: stat) -> Fingerprint? {
        let immutable = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_DATALESS)
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_flags & immutable == 0, info.st_size > 0, info.st_blocks > 0 else { return nil }
        return Fingerprint(
            device: info.st_dev, inode: info.st_ino, size: info.st_size, bytes: info.st_blocks * 512,
            modifiedSeconds: info.st_mtimespec.tv_sec, modifiedNanos: info.st_mtimespec.tv_nsec,
            changedSeconds: info.st_ctimespec.tv_sec, changedNanos: info.st_ctimespec.tv_nsec
        )
    }

    // O_EVTONLY obtains a metadata handle. O_NOFOLLOW_ANY rejects symlinks in any component.
    static func read(_ path: String) -> Fingerprint? {
        let fd = open(path, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return nil }
        return eligible(info)
    }
}

enum ScanError: Error { case unavailableHome }

/// One walk per scan. Each directory is opened relative to its parent, without following links.
final class Scanner {
    private let home: String
    private var device: dev_t = 0
    private var seenLinks = Set<ino_t>()

    init(home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        self.home = home
    }

    func scan(sources: [Source] = Catalog.sources, at date: Date = Date(),
              progress: (Source, Int) -> Void = { _, _ in },
              candidatesReady: (Inventory) -> Void = { _ in }) throws -> Inventory {
        let fd = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw ScanError.unavailableHome }
        defer { close(fd) }
        var info = stat()
        var volume = statfs()
        guard fstat(fd, &info) == 0, fstatfs(fd, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw ScanError.unavailableHome }
        device = info.st_dev
        seenLinks.removeAll(keepingCapacity: true)
        var locations: [Location] = []
        let available = Int64(volume.f_bavail) * Int64(volume.f_bsize)
        let quick = sources.filter { !$0.rule.isInventory }
        let rest = sources.filter { $0.rule.isInventory }
        for (index, source) in (quick + rest).enumerated() {
            try Task.checkCancellation()
            if index == quick.count {
                candidatesReady(Inventory(date: date, freeBytes: available, locations: locations))
            }
            progress(source, index)
            var location = Location(source: source)
            try scanRoot(source, from: fd, location: &location)
            if location.incomplete || location.usage.total.count > 0 { locations.append(location) }
        }
        return Inventory(date: date, freeBytes: available, locations: locations)
    }

    private func scanRoot(_ source: Source, from homeFD: Int32, location: inout Location) throws {
        guard Rule.validPath(source.root) else { location.incomplete = true; return }
        let fd = openat(homeFD, source.root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return }
            // A few inventory roots are single files, such as database sidecars.
            guard errno == ENOTDIR, source.rule == .inventory else {
                location.incomplete = true
                return
            }
            let file = openat(homeFD, source.root, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard file >= 0 else { location.incomplete = true; return }
            defer { close(file) }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_dev == device, info.st_mode & S_IFMT == S_IFREG
            else { location.incomplete = true; return }
            record(info, path: "", location: &location)
            return
        }
        try visit(fd, prefix: "", depth: 0, location: &location)
    }

    private func visit(_ fd: Int32, prefix: String, depth: Int, location: inout Location) throws {
        defer { close(fd) }
        var info = stat()
        guard depth < 80, fstat(fd, &info) == 0, info.st_dev == device,
              info.st_flags & UInt32(SF_DATALESS) == 0 else {
            location.incomplete = true
            return
        }
        let rule = location.source.rule
        let inventoryOnly = rule.isInventory
        do {
            try Directory.read(fd) { name, child in
                guard child.st_dev == device, child.st_flags & UInt32(SF_DATALESS) == 0 else { return }
                if child.st_mode & S_IFMT == S_IFREG {
                    record(child, path: inventoryOnly ? "" : prefix + name, location: &location)
                    return
                }
                if rule == .hermesOther && depth == 0 && ["pnpm", "uv", "web"].contains(name) { return }
                if rule == .openClawSession && depth == 1 && name != "sessions" { return }
                let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else {
                    if errno != ENOENT { location.incomplete = true }
                    return
                }
                try visit(next, prefix: inventoryOnly ? "" : prefix + name + "/",
                          depth: depth + 1, location: &location)
            }
        } catch is Directory.Failure {
            location.incomplete = true
        }
    }

    private func record(_ info: stat, path: String, location: inout Location) {
        guard info.st_flags & UInt32(SF_DATALESS) == 0 else { return }
        if info.st_nlink > 1 && !seenLinks.insert(info.st_ino).inserted { return }
        let source = location.source
        let kind = source.rule.classify(path, root: source.root)
        if kind != .other, let stamp = Fingerprint.eligible(info) {
            location.usage.add(stamp.bytes, to: kind)
            location.items.append(Item(source: source, subpath: path, kind: kind, fingerprint: stamp))
        } else {
            location.usage.add(max(0, info.st_blocks) * 512, to: .other)
        }
    }
}

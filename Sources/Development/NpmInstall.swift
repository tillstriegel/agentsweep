import CryptoKit
import Foundation
import zlib

// A lockfile describes a desired install. Check the actual files against local
// package archives as well, without invoking npm, extracting files or using a network.
struct NpmInstall {
    let files: [String: Data]
    let links: [String: String]
    let directories: Set<String>
    let inputs: [VerifiedFile]

    static func check(_ root: String, on disk: DeveloperDisk) throws -> Self {
        let project = (root as NSString).deletingLastPathComponent
        let recipe = try BuildInputs.read(for: .node, parent: project, disk: disk)
        guard recipe.instruction == "npm ci", let lock = recipe.files["package-lock.json"] else {
            throw ReviewBlock.noInputs
        }
        let hidden = try disk.read(root + "/.package-lock.json", maxBytes: 16_777_216)
        let installed = try packages(hidden, hidden: true)
        let locked = try packages(lock, hidden: false)
        guard !installed.isEmpty, installed[""] == nil else { throw ReviewBlock.noInputs }
        for (path, entry) in locked where path != "" && installed[path] == nil {
            guard entry["optional"] as? Bool == true else { throw ReviewBlock.noInputs }
        }
        var files = [".package-lock.json": Data(SHA256.hash(data: hidden))]
        var links = [String: String]()
        var inputs = try recipe.files.keys.sorted().map { key in
            try evidence(project + "/" + key, bytes: recipe.files[key]!, disk: disk)
        }
        let stores = DevRoots.stores.filter { $0.value == .npm }.keys.sorted()
        for key in installed.keys.sorted() {
            try Task.checkCancellation()
            guard key.wholeMatch(of: /node_modules\/(?:@[A-Za-z0-9._-]+\/)?[A-Za-z0-9._-]+(?:\/node_modules\/(?:@[A-Za-z0-9._-]+\/)?[A-Za-z0-9._-]+)*/) != nil,
                  Rule.validPath(key), let entry = installed[key], let expected = locked[key],
                  (entry as NSDictionary).isEqual(to: expected), entry["hasInstallScript"] == nil,
                  let version = entry["version"] as? String, let integrity = entry["integrity"] as? String,
                  let sha = Data(base64Encoded: String(integrity.dropFirst(7))), sha.count == 64
            else { throw ReviewBlock.noInputs }
            let hex = sha.map { String(format: "%02x", $0) }.joined()
            let suffix = "/content-v2/sha512/\(hex.prefix(2))/\(hex.dropFirst(2).prefix(2))/\(hex.dropFirst(4))"
            guard let archive = stores.map({ $0 + suffix }).first(where: { disk.metadata($0) != nil }) else {
                throw ReviewBlock.noArchive
            }
            let bytes = try disk.read(archive, maxBytes: 64 * 1024 * 1024)
            guard Data(SHA512.hash(data: bytes)) == sha else { throw ReviewBlock.noArchive }
            inputs.append(try evidence(archive, bytes: bytes, disk: disk))
            let directory = String(key.dropFirst("node_modules/".count))
            let contents = try Gzip.decode(bytes, limit: 256 * 1024 * 1024)
            try verifyPackage(contents, directory: directory, version: version, files: &files, links: &links)
        }
        // Every directory must belong to a checked package or one of its bin links.
        var directories = Set<String>()
        for name in Array(files.keys) + links.keys {
            var parent = (name as NSString).deletingLastPathComponent
            while !parent.isEmpty && directories.insert(parent).inserted {
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        return Self(files: files, links: links, directories: directories, inputs: inputs)
    }

    private static func packages(_ data: Data, hidden: Bool) throws -> [String: [String: Any]] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = json["lockfileVersion"] as? Int, [2, 3].contains(version),
              let entries = json["packages"] as? [String: [String: Any]] else { throw ReviewBlock.noInputs }
        if hidden {
            guard Set(json.keys).isSubset(of: ["name", "version", "lockfileVersion", "requires", "packages"]),
                  json["name"] == nil || json["name"] is String,
                  json["version"] == nil || json["version"] is String,
                  json["requires"] == nil || json["requires"] as? Bool == true else { throw ReviewBlock.noInputs }
        }
        return entries
    }

    private static func evidence(_ path: String, bytes: Data, disk: DeveloperDisk) throws -> VerifiedFile {
        guard let info = disk.metadata(path), let fingerprint = Fingerprint.eligible(info),
              !DeveloperDisk.protected(info) else { throw ReviewBlock.noInputs }
        return VerifiedFile(path: path, fingerprint: fingerprint, evidence: Data(SHA256.hash(data: bytes)), input: path)
    }

    // Only the plain regular files in an npm tarball are supported. Refuse links,
    // extended headers, ambiguous paths, missing terminators and unknown layouts.
    private static func verifyPackage(_ data: Data, directory: String, version: String,
                                      files: inout [String: Data], links: inout [String: String]) throws {
        var offset = 0
        var foundManifest = false
        while offset + 512 <= data.count {
            try Task.checkCancellation()
            let header = data[offset..<offset + 512]
            if header.allSatisfy({ $0 == 0 }) {
                guard foundManifest, data.count - offset >= 1024, data[offset...].allSatisfy({ $0 == 0 })
                else { throw ReviewBlock.noMatch }
                return
            }
            func field(_ start: Int, _ length: Int) -> String? {
                let bytes = data[(offset + start)..<(offset + start + length)].prefix { $0 != 0 }
                return String(bytes: bytes, encoding: .utf8)
            }
            let checksum = header.enumerated().reduce(0) { $0 + ((148..<156).contains($1.offset) ? 32 : Int($1.element)) }
            guard [0, 48].contains(data[offset + 156]), field(257, 5) == "ustar",
                  let sum = field(148, 8), Int(sum.trimmingCharacters(in: .whitespaces), radix: 8) == checksum,
                  let prefix = field(345, 155), let file = field(0, 100),
                  let length = field(124, 12), let size = Int(length.trimmingCharacters(in: .whitespaces), radix: 8),
                  size >= 0, size <= data.count - offset - 512 else { throw ReviewBlock.noMatch }
            let path = prefix.isEmpty ? file : prefix + "/" + file
            guard path.hasPrefix("package/"), Rule.validPath(path), !path.split(separator: "/").contains("node_modules")
            else { throw ReviewBlock.unsafe }
            let relative = String(path.dropFirst(8))
            let full = directory + "/" + relative
            guard files[full] == nil else { throw ReviewBlock.unsafe }
            offset += 512
            let bytes = data[offset..<offset + size]
            files[full] = Data(SHA256.hash(data: bytes))
            if relative == "package.json" {
                guard let manifest = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                      let name = manifest["name"] as? String,
                      name == directory || directory.hasSuffix("/node_modules/" + name),
                      manifest["version"] as? String == version else { throw ReviewBlock.noMatch }
                if let scripts = manifest["scripts"] as? [String: Any],
                   !Set(scripts.keys).isDisjoint(with: ["preinstall", "install", "postinstall"]) {
                    throw ReviewBlock.noInputs
                }
                foundManifest = true
                var bins = manifest["bin"] as? [String: String] ?? [:]
                if let bin = manifest["bin"] as? String { bins[(name as NSString).lastPathComponent] = bin }
                let base = directory.range(of: "node_modules/", options: .backwards).map { String(directory[..<$0.upperBound]) } ?? ""
                for (key, target) in bins where !key.contains("/") && Rule.validPath(key) {
                    let script = target.hasPrefix("./") ? String(target.dropFirst(2)) : target
                    guard Rule.validPath(script) else { throw ReviewBlock.unsafe }
                    links[base + ".bin/" + key] = "../" + directory.dropFirst(base.count) + "/" + script
                }
            }
            offset += (size + 511) / 512 * 512
        }
        throw ReviewBlock.noMatch
    }
}

enum Gzip {
    static func decode(_ data: Data, limit: Int) throws -> Data {
        guard !data.isEmpty, limit > 0 else { throw ReviewBlock.noMatch }
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw ReviewBlock.unsupported }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { bytes in
            stream.next_in = UnsafeMutablePointer(mutating: bytes.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: min(limit, 65_536))
            while output.count < limit {
                try Task.checkCancellation()
                let capacity = min(buffer.count, limit - output.count)
                stream.avail_out = uInt(capacity)
                let status = buffer.withUnsafeMutableBufferPointer { block in
                    stream.next_out = block.baseAddress
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let written = capacity - Int(stream.avail_out)
                output.append(contentsOf: buffer.prefix(written))
                if status == Z_STREAM_END && stream.avail_in == 0 { return output }
                guard status == Z_OK, written > 0 else { throw ReviewBlock.noMatch }
            }
            throw ReviewBlock.noMatch
        }
    }
}

import Foundation
import Darwin

struct DockerRecord: Equatable, Sendable {
    let engine: String
    let id: String
    let size: Int64
    let lastUse: Date?
    let digest: String?
    let rebuildable: Bool

    var artifact: DevArtifact {
        DevArtifact(path: id, kind: .docker, space: Space(bytes: size, count: 1), latest: lastUse ?? .distantFuture,
                    device: 0, inode: 0, blocked: rebuildable ? nil :
                        "Only unused, private, immutable base layers with a matching local image can be rebuilt.",
                    docker: self)
    }

    // Buildx versions can interpret an id as a pattern. Require a full match and preview it.
    func filters(retention: Retention) throws -> [String] {
        guard rebuildable, Self.validID(id), digest != nil else { throw ReviewBlock.notVerified }
        return ["--filter", "id=^\(id)$", "--filter", "type=regular", "--filter", "until=\(retention.days * 24)h"]
    }

    static func validID(_ value: String) -> Bool { value.wholeMatch(of: /[a-z0-9]{20,64}/) != nil }

    static func parse(_ data: Data, localImages: Set<String>, engine: String) throws -> [Self] {
        guard !engine.isEmpty else { throw ReviewBlock.unsupported }
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var seen = Set<String>()
        return try data.split(separator: 10).map { line in
            guard let json = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let id = json["ID"] as? String, validID(id), seen.insert(id).inserted,
                  let bytes = Int64(json["Size"] as? String ?? (json["Size"] as? NSNumber)?.stringValue ?? ""),
                  bytes >= 0, bytes < 1_000_000_000_000_000 else { throw ReviewBlock.unavailable }
            let date = (json["LastUsedAt"] as? String).flatMap { fractional.date(from: $0) ?? plain.date(from: $0) }
            let description = json["Description"] as? String ?? ""
            let match = description.wholeMatch(of: /pulled from [A-Za-z0-9._\/:-]+@(sha256:[a-f0-9]{64})/)
            let digest = match.map { String($0.1) }
            func flag(_ name: String, is expected: Bool) -> Bool {
                guard let value = json[name] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
                return value.boolValue == expected
            }
            let eligible = flag("Reclaimable", is: true) && flag("Mutable", is: false) && flag("Shared", is: false)
                && json["Type"] as? String == "regular" && date != nil && bytes > 0
                && digest.map(localImages.contains) == true
            return DockerRecord(engine: engine, id: id, size: bytes, lastUse: date, digest: digest, rebuildable: eligible)
        }
    }
}

// Use Docker Desktop's local Unix socket and default builder only. Ignore contexts,
// user-supplied plugins and environment overrides. Never start a stopped daemon.
struct DockerQuery {
    static let buildx = "/Applications/Docker.app/Contents/Resources/cli-plugins/docker-buildx"
    static let docker = "/Applications/Docker.app/Contents/Resources/bin/docker"
    let environment: [String: String]

    init(home: String) throws {
        try DeveloperDisk(home: home).directory(".docker/run")
        let socket = home + "/.docker/run/docker.sock"
        var info = stat()
        guard lstat(socket, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK else {
            throw ReviewBlock.unsupported
        }
        let ping = try LocalTool.run("/usr/bin/curl", ["--disable", "--silent", "--fail", "--max-time", "2",
            "--noproxy", "*", "--unix-socket", socket, "http://localhost/_ping"], seconds: 3, output: true)
        guard ping.status == 0, ping.data == Data("OK".utf8) else { throw ReviewBlock.unavailable }
        let config = home + "/Library/Application Support/AgentSweep/Docker"
        environment = ["DOCKER_HOST": "unix://" + socket, "DOCKER_CONFIG": config,
                       "BUILDX_CONFIG": config + "/buildx", "BUILDX_NO_DEFAULT_LOAD": "1"]
    }

    func records(filters: [String] = []) throws -> [DockerRecord] {
        func data(_ executable: String, _ arguments: [String]) throws -> Data {
            let result = try LocalTool.run(executable, arguments, environment: environment, output: true)
            guard result.status == 0 else { throw ReviewBlock.unavailable }
            return result.data
        }
        let id = try data(Self.docker, ["info", "--format", "{{.ID}}"])
        let images = try data(Self.docker, ["image", "ls", "--digests", "--no-trunc", "--format", "{{.Digest}}"])
        let usage = try data(Self.buildx, ["du", "--builder", "default", "--format=json"] + filters)
        let local = Set(String(decoding: images, as: UTF8.self).split(separator: "\n").map(String.init))
        let engine = String(decoding: id, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return try DockerRecord.parse(usage, localImages: local, engine: engine)
    }
}

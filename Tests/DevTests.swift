import Foundation
import Darwin
import CryptoKit

private struct Fixture {
    let home = FileManager.default.currentDirectoryPath + "/.build/TestHomes/" + UUID().uuidString
    let now = Date().addingTimeInterval(45 * 86_400)

    func put(_ path: String, _ text: String = "fixture data") throws { try put(path, Data(text.utf8)) }
    func put(_ path: String, _ data: Data) throws {
        let url = URL(fileURLWithPath: home + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
    }
    func link(_ path: String, _ target: String) throws {
        let url = URL(fileURLWithPath: home + "/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: target)
    }

    func disk() throws -> DeveloperDisk { try DeveloperDisk(home: home) }
    func inventory(_ roots: [String] = []) throws -> DevInventory {
        try DevScanner(disk: disk()).scan(extraRoots: roots, at: now)
    }

    func verifier() throws -> DevVerifier {
        try DevVerifier(disk: disk(), retention: Retention(), now: now, manager: { _, _ in "simulated" }, inactive: { _ in })
    }
}

private enum TestError: Error { case expected }

@main
struct DevTests {
    private static func check(_ ok: Bool, _ why: String, line: UInt = #line) {
        guard ok else { fatalError("Line \(line) • \(why)") }
    }

    private static func blocked(_ reason: ReviewBlock? = nil, line: UInt = #line, _ test: () throws -> Void) {
        do { try test(); fatalError("Line \(line) • unsafe approval") }
        catch let failure as ReviewBlock {
            check(reason == nil || reason == failure, "Unexpected block \(failure) on line \(line)")
        } catch { fatalError("Line \(line) • \(error)") }
    }

    static func main() throws {
        try discovery()
        try projects()
        try changed()
        try git()
        try caches()
        try docker()
        print("PASS  Development checks. No system cleanup adapters were linked.")
    }

    private static func discovery() throws {
        let f = Fixture()
        try f.put("Development/main/node_modules/pkg/package.json")
        try f.put("Development/main/node_modules/pkg/dist/app.js")
        try f.put("Development/main/.venv/pyvenv.cfg")
        try f.put("Development/main/venv/pyvenv.cfg")
        try f.put("Development/main/env/pyvenv.cfg")
        try f.put("Development/scripts/env/config.json")
        try f.put("Library/Caches/ms-playwright/ffmpeg-1013/INSTALLATION_COMPLETE", Data())
        try f.put("Library/Caches/ms-playwright/ffmpeg-1013/ffmpeg-mac")
        try f.put("Library/Caches/ms-playwright/daemon/user-profile")
        try f.put("Development/main/.build/local.txt")
        try f.put("Development/main/.next/user.log")
        try f.put("Development/main/target/data")
        try f.put("Development/main/dist/no-manifest")
        try f.put("Development/main/__pycache__/orphan.cpython-313.pyc")
        try f.put("Development/main/.git/nested/dist/file")
        try f.put("Development/main/Photos.app/dist/foreign")
        try f.put("Development/main/.env")
        try f.put("Elsewhere/root/dist/file")
        try f.link("Development/aliased", f.home + "/Elsewhere")
        try f.put(".codex/worktrees/123/project/dist/output")
        try f.put(".hermes/environments/local/pyvenv.cfg")
        try f.put(".hermes/cache/uv/other")
        try f.put(".hermes/cache/pnpm/store/other")
        try f.put(".gradle/caches/other")
        try f.put(".cargo/registry/cache/other")
        try f.put(".cargo/git/checkouts/project/src/local.rs")
        try f.put("Library/Caches/pip/other")
        try f.put(".npm/_cacache/other")
        try f.put("Library/Developer/Xcode/DerivedData/project/Build/Products/sample")
        try f.put("Development/gradle/build.gradle")
        try f.put("Development/gradle/build/output")
        let scan = try f.inventory(["Development/main"])
        check(scan.incomplete == 0, "Complete synthetic inventory")
        check(scan.items.count == 21, "Project and tool roots deduplicated \(scan.items.count)")
        check(Set(scan.items.map(\.kind)) == Set(DevKind.allCases.filter { $0 != .docker }), "Find all local types")
        check(scan.items.filter { $0.kind == .dist }.count == 2, "Do not enter dependencies, aliases or packages")
        check(scan.items.first { $0.kind == .node }?.blocked != nil, "No manifest, no cleanup")
        check(try f.inventory(["Elsewhere"]).items.count == scan.items.count + 1, "Opt-in extra folder")
        check(!DevRoots.validExtraRoot("../private") && !DevRoots.validExtraRoot("Library") &&
              !DevRoots.validExtraRoot("Code/.git"), "Reject broad and hidden scan roots")
        let disk = try f.disk()
        blocked { _ = try disk.relative(URL(fileURLWithPath: f.home + "/Development/aliased")) }
        blocked { try disk.walk("../outside") { _, _ in } }
        let verifier = try f.verifier()
        for item in scan.items { blocked { _ = try verifier.verify(item) } }
        print("PASS  Discovery, nested folders, custom roots, ignored paths, symlink boundaries and unknown files")
    }

    static let package = #"{"dependencies":{"left":"1.0.0"},"scripts":{"build":"next build"}}"#
    static let lock = #"{"lockfileVersion":3,"packages":{"":{"dependencies":{"left":"1.0.0"}},"node_modules/left":{"version":"1.0.0","resolved":"https://registry.npmjs.org/left/-/left-1.0.0.tgz","integrity":"sha512-YWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYQ=="}}}"#

    private static func node(_ f: Fixture, _ folder: String, lockText: String = lock) throws {
        try f.put(folder + "/package.json", package)
        try f.put(folder + "/package-lock.json", lockText)
        try f.put(folder + "/node_modules/left/package.json", #"{"name":"left","version":"1.0.0"}"#)
        try f.put(folder + "/node_modules/left/index.js", "export const test = true")
        try f.link(folder + "/node_modules/.bin/left", "../left/index.js")
    }

    private static func projects() throws {
        let f = Fixture()
        for root in ["Development/demo", "Code/rebuilt"] {
            try node(f, root)
            try f.put(root + "/src/index.js")
            try f.put(root + "/src/lib.rs")
            try f.put(root + "/src/Main.kt")
            try f.put(root + "/dist/assets/index.js")
            try f.put(root + "/.next/BUILD_ID")
            try f.put(root + "/Cargo.toml", "[package]\nname = \"demo\"")
            try f.put(root + "/Cargo.lock", "[[package]]")
            try f.put(root + "/target/CACHEDIR.TAG")
            try f.put(root + "/target/debug/demo")
            try f.put(root + "/build.gradle.kts", "plugins { java }")
            try f.put(root + "/gradle.lockfile", "pkg:1.0=compileClasspath")
            try f.put(root + "/build/classes/demo.class")
            try f.put(root + "/.gradle/buildOutputCleanup/cache.properties")
            try f.put(root + "/Package.swift", "let package = Package(name: \"demo\")")
            try f.put(root + "/Sources/main.swift")
            try f.put(root + "/.build/debug.yaml")
            try f.put(root + "/requirements.txt", "demo==1.2.3")
            try f.put(root + "/.venv/pyvenv.cfg", "home = /usr/bin\ncommand = /usr/bin/python3 -m venv \(f.home)/\(root)/.venv")
            try f.put(root + "/.venv/lib/python3.9/site-packages/demo-1.2.3.dist-info/RECORD")
            try f.put(root + "/.venv/bin/activate", "VIRTUAL_ENV=\"\(f.home)/\(root)/.venv\"")
            try f.link(root + "/.venv/bin/python", "/usr/bin/python3")
        }
        let scan = try f.inventory()
        let verifier = try f.verifier()
        let projects = scan.items.filter { $0.path.hasPrefix("Development/") }
        check(projects.count == 8, "Find all project build types")
        for item in projects {
            let other = "Code/rebuilt/" + (item.path as NSString).lastPathComponent
            let plan = try verifier.verify(item, reference: other)
            if item.needsCopy { check(try verifier.findMatch(item, in: scan.items) == plan, "Auto-detect duplicate projects") }
            check(plan.space == item.space && !plan.irreversible, "Folder proof and exact amount")
            var calls: [String] = []
            let outcome = DevCleanup.execute(plan, acknowledged: true, verifier: verifier, trash: { calls.append($0) },
                                             native: { _ in fatalError("Unexpected native action") })
            check(calls == [item.path] && outcome.moved == plan.space, "Move only exact verified folder")
            blocked(.sameTree) { _ = try verifier.verify(item, reference: item.path) }
        }
        let item = projects.first { $0.kind == .node }!
        let plan = try verifier.findMatch(item, in: scan.items)
        var busy = verifier
        busy.inactive = { _ in throw ReviewBlock.inUse }
        blocked(.inUse) { _ = try busy.verify(item, reference: plan.reference) }
        let young = DevVerifier(disk: try f.disk(), retention: Retention(), now: Date())
        blocked(.recent) { _ = try young.verify(item, reference: plan.reference) }
        let rejected = DevCleanup.execute(plan, acknowledged: false, verifier: verifier,
                                         trash: { _ in fatalError() }, native: { _ in fatalError() })
        check(rejected.block == .notVerified, "No execution without explicit acknowledgment")
        let dist = projects.first { $0.kind == .dist }!
        let buildPlan = try verifier.verify(dist, reference: "Code/rebuilt/dist")
        try f.put("Development/demo/src/local-change.js")
        let changedSource = DevCleanup.execute(buildPlan, acknowledged: true, verifier: verifier,
                                              trash: { _ in fatalError() }, native: { _ in fatalError() })
        check(changedSource.block != nil, "Rebuild inputs changed after review")
        var late = verifier
        late.inactive = { _ in try f.put("Development/demo/node_modules/left/unexpected-file") }
        let lateWrite = DevCleanup.execute(plan, acknowledged: true, verifier: late, trash: { _ in fatalError() },
                                           native: { _ in fatalError() })
        check(lateWrite.block == .changed, "Change during the idle check")
        print("PASS  Independent project rebuilds, lockfiles, virtual environment paths, age and idle checks")
    }
    private static func changed() throws {
        let f = Fixture()
        try node(f, "Development/demo")
        try node(f, "Code/rebuilt")
        try node(f, "Code/altered", lockText: lock.replacingOccurrences(of: "1.0.0", with: "2.0.0"))
        try node(f, "Code/extra")
        try f.put("Code/extra/node_modules/left/local.ts")
        try node(f, "Code/escape")
        try f.link("Code/escape/node_modules/path", "../../outside")
        try node(f, "Code/protected")
        try f.put("Code/protected/node_modules/left/.env")
        try node(f, "Code/history")
        try f.put("Code/history/node_modules/left/sessions/demo.jsonl")
        try node(f, "Code/shared")
        try FileManager.default.linkItem(atPath: f.home + "/Code/shared/node_modules/left/index.js",
                                         toPath: f.home + "/Code/shared/another.js")
        let scan = try f.inventory()
        let verifier = try f.verifier()
        let item = scan.items.first { $0.path.hasPrefix("Development") }!
        let ref = "Code/rebuilt/node_modules"
        let plan = try verifier.verify(item, reference: ref)
        for (folder, reason) in [("altered", ReviewBlock.noInputs), ("extra", .noMatch), ("escape", .unsafe),
                                 ("protected", .unsafe), ("history", .unsafe), ("shared", .unsafe)] {
            blocked(reason) { _ = try verifier.verify(item, reference: "Code/" + folder + "/node_modules") }
        }
        try f.put("Development/demo/node_modules/left/local-new.js")
        let result = DevCleanup.execute(plan, acknowledged: true, verifier: verifier, trash: { _ in fatalError() },
                                        native: { _ in fatalError() })
        check(result.block != nil && result.moved.count == 0, "New file after review blocks the whole folder")
        try f.put("Development/demo/.git", "gitdir: broken")
        blocked { _ = try verifier.verify(item, reference: ref) }
        print("PASS  Mismatched locks, extra files, unsafe links, credentials, shared data and changed folders")
    }

    private static func git() throws {
        let f = Fixture()
        let root = "Development/ignored"
        try f.put(root + "/.git/HEAD", "ref: refs/heads/main\n")
        try f.put(root + "/.git/objects/info/fixture")
        try f.put(root + "/.git/refs/heads/fixture")
        try f.put(root + "/.gitignore", "/node_modules/\n")
        try f.put(root + "/node_modules/left/package.json")
        try f.put(root + "/dist/index.html")
        let disk = try f.disk()
        try GitGuard.check(root + "/node_modules", disk: disk)
        blocked(.tracked) { try GitGuard.check(root + "/dist", disk: disk) }
        try f.put(root + "/.git/index", "malformed")
        blocked(.tracked) { try GitGuard.check(root + "/node_modules", disk: disk) }
        print("PASS  Git ignores, non-ignored output and a damaged index")
    }

    private static func caches() throws {
        let f = Fixture()
        let payload = Data(base64Encoded: "H4sIAAAAAAACAwMAAAAAAAAAAAA=")!
        let id = SHA512.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let cachePaths: [(String, String)] = [
            (".cargo/registry/cache", "index.crates.io-1949cf8c6b5b557f/libc-0.2.1.crate"),
            (".npm/_cacache", "content-v2/sha512/\(id.prefix(2))/\(id.dropFirst(2).prefix(2))/\(id.dropFirst(4))"),
            ("Library/Caches/pip", "wheels/ab/12/ef/" + String(repeating: "b", count: 50) + "/demo-1.0-py3-none-any.whl"),
            (".gradle/caches", "build-cache-1/" + String(repeating: "a", count: 32))]
        for (root, path) in cachePaths {
            let data = path.hasSuffix(".whl") ? Data([0x50, 0x4b, 3, 4]) + payload : payload
            try f.put(root + "/" + path, data)
            try f.put(root + "/user-data.db")
            try f.put("Mirrors/" + root + "/" + path, data)
        }
        let invalid = ".npm/_cacache/content-v2/sha512/81/29/" + String(repeating: "a", count: 124)
        try f.put(invalid, payload)
        try f.put("Mirrors/" + invalid, payload)
        let source = "Development/code/demo.py"
        try f.put(source, "print('hi')\n")
        let disk = try f.disk()
        let input = disk.metadata(source)!
        var pyc = Data([0x61, 0x0d, 0x0d, 0x0a, 0, 0, 0, 0])
        for number in [UInt32(input.st_mtimespec.tv_sec), UInt32(input.st_size)] {
            withUnsafeBytes(of: number) { pyc.append(contentsOf: $0) }
        }
        pyc.append(0xe3)
        pyc.append(Data(repeating: 0, count: 96))
        try f.put("Development/code/__pycache__/demo.cpython-39.pyc", pyc)
        try f.put("Development/code/__pycache__/missing.cpython-39.pyc", pyc)
        try f.put("Development/code/__pycache__/demo.cpython-39.opt-1.pyc", "broken")
        try f.put("Development/code/__pycache__/demo.cpython-315.pyc", pyc)
        let modules = FileManager.default.currentDirectoryPath + "/.build/Modules"
        let moduleName = try FileManager.default.contentsOfDirectory(atPath: modules)
            .first { $0.hasPrefix("SwiftOnoneSupport-") && $0.hasSuffix(".swiftmodule") }!
        let module = try Data(contentsOf: URL(fileURLWithPath: modules + "/" + moduleName))
        for root in ["Library/Developer/Xcode/DerivedData/ModuleCache.noindex", "Development/swift/.build/Modules"] {
            try f.put(root + "/SwiftOnoneSupport-1111111111.swiftmodule", module)
            try f.put(root + "/PrivateThing-1111111111.swiftmodule", module)
            try f.put(root + "/Swift-1111111111.swiftmodule", "not a module")
            try f.put(root + "/Swift-2222222222.swiftmodule", Data([0xe2, 0x9c, 0xa8, 0x0e]) + Data(repeating: 33, count: 8192))
            try f.put(root + "/alpha.swift")
        }
        for root in [".cache/uv", "Mirrors/.cache/uv"] {
            try f.put(root + "/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55")
            try f.put(root + "/wheels-v7/pypi/demo")
        }
        for root in ["Library/pnpm/store", "Mirrors/Library/pnpm/store"] {
            try f.put(root + "/v11/files/\(id.prefix(2))/\(id.dropFirst(2))", payload)
            try f.put(root + "/v11/index.db", "SQLite format 3\0fixture")
        }
        for root in ["Library/Caches/ms-playwright/ffmpeg-1013", "Mirrors/Library/Caches/ms-playwright/ffmpeg-1013"] {
            try f.put(root + "/INSTALLATION_COMPLETE", Data())
            try f.put(root + "/ffmpeg-mac")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.home + "/" + root + "/ffmpeg-mac")
        }
        let scan = try f.inventory()
        let verifier = try f.verifier()
        check(scan.items.count == 10, "Discover mixed stores")
        for item in scan.items {
            if item.kind == .bytecode {
                blocked { _ = try verifier.verify(item) }
                continue
            }
            let ref = item.needsCopy ? "Mirrors/" + item.path : nil
            let plan = try verifier.verify(item, reference: ref)
            if item.kind == .playwright {
                guard case .folder = plan.proof else { fatalError("Expected complete matching browser revision") }
                check(!plan.irreversible && plan.space.count == 2, "Browser revision only")
            } else if item.kind.isManagerStore {
                var operations = 0
                let result = DevCleanup.execute(plan, acknowledged: true, verifier: verifier, trash: { _ in fatalError() },
                                                native: { approved in check(approved == plan, "Exact manager plan"); operations += 1 })
                check(operations == 1 && result.toolFinished, "Native prune is simulated")
            } else {
                check(plan.space.count == 1 && plan.space.count < item.space.count, "Only verified generated files")
                var paths: [String] = []
                let result = DevCleanup.execute(plan, acknowledged: true, verifier: verifier, trash: { paths.append($0) },
                                                native: { _ in fatalError() })
                check(paths.count == 1 && paths.first!.hasPrefix(item.path + "/") && result.moved == plan.space,
                      "No whole-store cleanup")
                let failed = DevCleanup.execute(plan, acknowledged: true, verifier: verifier,
                                                trash: { _ in throw TestError.expected }, native: { _ in fatalError() })
                check(failed.errors == 1 && failed.moved.count == 0, "No fallback after failed move")
            }
        }
        print("PASS  Bytecode sources, SDK modules, archive matches and restricted native managers")
    }
    private static func docker() throws {
        let f = Fixture()
        try f.put("fixture")
        let digest = "sha256:" + String(repeating: "a", count: 64)
        let id = String(repeating: "x", count: 25)
        let sample: [String: Any] = [
            "ID": id, "Description": "pulled from docker.io/library/demo:1@" + digest, "Size": "123000",
            "Reclaimable": true, "Shared": false, "Mutable": false, "LastUsedAt": "2025-01-02T03:04:05.321Z",
            "Type": "regular"
        ]
        func parse(_ changes: [String: Any] = [:], images: Set<String>? = nil) throws -> DockerRecord {
            let line = try JSONSerialization.data(withJSONObject: sample.merging(changes) { _, rhs in rhs })
            return try DockerRecord.parse(line, localImages: images ?? [digest], engine: "local").first!
        }
        let record = try parse()
        let retention = Retention()
        let filters = try record.filters(retention: retention)
        check(record.rebuildable && filters == ["--filter", "id=^\(id)$", "--filter", "type=regular", "--filter", "until=168h"],
              "Full ID filter with record type and minimum age")
        for mutation: [String: Any] in [["Reclaimable": false], ["Shared": true], ["Mutable": true],
            ["LastUsedAt": "invalid"], ["Description": "RUN something"], ["Type": "exec.cachemount"],
            ["Size": 0], ["Mutable": NSNull()], ["Reclaimable": 1]] {
            check(try !parse(mutation).rebuildable, "Protect unavailable or shared Docker layers")
        }
        check(try !parse(images: []).rebuildable, "Do not depend on remote images")
        blocked { _ = try parse(["ID": "bad*"]) }
        var verifier = try f.verifier()
        verifier.docker = { args in check(args == filters, "Preview exact filter"); return [record] }
        let plan = try verifier.verify(record.artifact)
        var calls = 0
        let result = DevCleanup.execute(plan, acknowledged: true, verifier: verifier,
                                        trash: { _ in fatalError() }, native: { _ in calls += 1 })
        check(result.toolFinished && calls == 1, "Exactly one simulated Docker action")
        verifier.docker = { _ in [record, record] }
        let stale = DevCleanup.execute(plan, acknowledged: true, verifier: verifier, trash: { _ in fatalError() },
                                       native: { _ in fatalError() })
        check(stale.block == .changed, "Multiple matches fail closed")
        verifier.docker = { _ in [] }
        blocked(.changed) { _ = try verifier.verify(record.artifact) }
        let offline = try DevScanner(disk: f.disk()).scan(docker: { throw ReviewBlock.unavailable })
        check(offline.items.isEmpty && offline.dockerStatus.contains("offline"), "Docker can be stopped")
        print("PASS  Local Docker image digests, record filters, ambiguous results and offline handling")
    }
}

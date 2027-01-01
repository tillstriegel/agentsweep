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
        try DevScanner(disk: DeveloperDisk(home: home, roots: DevRoots(added: roots))).scan(at: now)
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

    static func main() async throws {
        try discovery()
        try skippedFolders()
        try partialScans()
        recoveryPaths()
        comparisonLimit()
        try projects()
        try changed()
        try git()
        try caches()
        try localInstall()
        try await Task { try generatedPacks() }.value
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
        let protectedParents = ["sessions", "CHATS", "Logs", "BACKUPS", "library", "Editor.APP", "Sample.xcarchive",
                                "tool.framework", "env", "VirtualEnv", "Pods", "Vendor", "__pycache__"]
        for folder in protectedParents {
            let extra = "More/" + folder
            let path = "/demo/dist"
            if folder != "__pycache__" { try f.put("Development/" + folder + path + "/file") }
            try f.put(extra + path + "/file")
            check(!DevRoots.validExtraRoot(extra + "/demo"), "Protected parent in a custom root: \(extra)")
            check(!DevRoots(added: [extra]).permitted(extra + path, kind: .dist), "Reject saved roots under \(folder)")
            check(!DevRoots().permitted("Development/" + folder + path, kind: .dist),
                  "Reject nested output under \(folder)")
        }
        try f.put(".hermes/environments/Backups/pyvenv.cfg")
        check(!DevRoots().permitted(".hermes/environments/Backups", kind: .environment),
              "An environment home must still respect protected folders")
        check(DevRoots.validExtraRoot("More/BackupsApp") &&
              DevRoots().permitted("Development/catalogs/dist", kind: .dist),
              "Compare complete paths, not parts of a project name")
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
        let scan = try f.inventory(["Development/main"] + protectedParents.map { "More/" + $0 + "/demo" })
        check(!scan.items.contains { $0.path.hasPrefix("More/") }, "Skip saved roots inside protected folders")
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

    private static func skippedFolders() throws {
        let f = Fixture()
        let project = "Development/Private"
        let copy = "Code/Rebuild"
        let sibling = project + "Tools"
        for folder in [project, copy, sibling, "Elsewhere/Client", "Elsewhere/Public"] { try node(f, folder) }
        try f.put(".cache/pip/separate/files/wheel")
        let target = project + "/node_modules"
        let reference = copy + "/node_modules"
        let scanned = try f.inventory().items
        let original = scanned.first { $0.path == target }!
        let verified = try f.verifier().verify(original, reference: reference)

        let roots = DevRoots(added: ["Elsewhere", "Elsewhere/Client", project],
                             skipped: ["development/PRIVATE", "Elsewhere/Client", ".cache/pip/separate"])
        let disk = try DeveloperDisk(home: f.home, roots: roots)
        let report = try DevScanner(disk: disk).scan(at: f.now)
        check(Set(report.items.map(\.path)) == [reference, sibling + "/node_modules", "Elsewhere/Public/node_modules"],
              "Skip nested roots and containing stores, keep siblings with the same prefix")
        check(report.incomplete == 0, "A skipped project is not a scan error")
        check(disk.metadata(project + "/package.json") == nil, "No metadata inside a skipped project")
        blocked { _ = try disk.read(project + "/package.json") }
        blocked { try disk.walk(".cache/pip") { _, _ in fatalError("Overlapping store read") } }
        let restricted = DevVerifier(disk: disk, retention: Retention(), now: f.now, inactive: { _ in })
        blocked { _ = try restricted.verify(original, reference: reference) }
        let otherSide = scanned.first { $0.path == reference }!
        blocked { _ = try restricted.verify(otherSide, reference: target) }
        let stale = DevCleanup.execute(verified, acknowledged: true, verifier: restricted,
                                       trash: { _ in fatalError() }, native: { _ in fatalError() })
        check(stale.block == .notVerified, "A changed folder list invalidates earlier consent")
        let inside = DevRoots(skipped: [target + "/left"])
        check(!inside.permitted(target, kind: .node), "An excluded package protects the whole directory")
        let nested = try DeveloperDisk(home: f.home, roots: inside)
        let itemPaths = try DevScanner(disk: nested).scan(at: f.now).items.map(\.path)
        check(!itemPaths.contains(target) && itemPaths.contains(reference), "Do not measure around a skipped folder")
        print("PASS  Skipped folders stay out of scans, source reads, recovery copies and earlier cleanup plans")
    }

    private static func partialScans() throws {
        let f = Fixture()
        try f.put("Scratch/notes")
        let disk = try DeveloperDisk(home: f.home, roots: DevRoots(added: ["Client", "Private"], skipped: ["Private"]))
        let scanner = DevScanner(disk: disk)
        let missing = try scanner.scan()
        check(missing.items.isEmpty && missing.incomplete == 1, "Distinguish a missing added project from an empty scan")
        check(missing.issues == [DevScanIssue(path: "Client", reason: .addedFolder)], "Ignore missing defaults and skipped projects")

        try node(f, "Client")
        let restored = try scanner.scan()
        check(restored.issues.isEmpty && restored.incomplete == 0 && restored.items.count == 1, "A new scan replaces old issues")
        let deep = "Development" + String(repeating: "/level", count: 17)
        try node(f, deep)
        let limited = try scanner.scan()
        check(limited.items.count == 1 && limited.issues == [DevScanIssue(path: deep, reason: .depth)],
              "Describe the search limit and keep measured results available")
        let capped = try f.inventory((0..<30).map { "Missing\($0)" })
        check(capped.incomplete == 31 && capped.issues.count == 20, "Count all issues and keep a bounded sample")
        print("PASS  Missing projects, depth limits, issue cap and recovery after a fresh scan")
    }

    private static func recoveryPaths() {
        func plan(_ path: String, keep reference: String) -> DevPlan {
            let space = Space(bytes: 4096, count: 1)
            let item = DevArtifact(path: path, kind: .dist, space: space, latest: .distantPast,
                                   device: 1, inode: 1, blocked: nil)
            let proof = Rebuild(reference: reference, instruction: "sample", stamp: Data(), space: space)
            return DevPlan(item: item, retention: Retention(), roots: DevRoots(), reference: reference, proof: .folder(proof))
        }
        func allowed(_ plans: [DevPlan]) -> Bool {
            DevBatchReview.canConfirm(plans, retention: Retention(), roots: DevRoots())
        }
        let first = plan("Development/site/dist", keep: "Code/copy/dist")
        var review = DevBatchReview()
        review.include(first)
        for path in ["Code/copy", "code/COPY/dist", "Code/copy/dist/assets",
                     "Development/site", "development/site/DIST", "Development/site/dist/assets"] {
            let other = plan(path, keep: "Independent/demo/dist")
            check(review.isRecovery(other.item) == path.lowercased().hasPrefix("code/"), "Show a recovery notice for \(path)")
            check(!allowed([first, other]) && !allowed([other, first]), "Conflicting paths in either order: \(path)")
        }
        check(!allowed([plan("Code/site/dist", keep: "Code/site")]) &&
              !allowed([plan("Code/site", keep: "Code/site/dist")]), "Reject nested self-references")
        check(allowed([first, plan("Code/copy/dist-tools", keep: "Code/copy/dist")]),
              "Two projects can keep the same copy without a prefix collision")
        print("PASS  Recovery folders, ancestors and descendants remain protected in any order")
    }

    private static func comparisonLimit() {
        func candidate(_ id: Int, kind: DevKind = .node, count: Int = 24) -> DevArtifact {
            DevArtifact(path: "Development/project-\(id)/node_modules", kind: kind, space: Space(bytes: 2048, count: count),
                        latest: .distantPast, device: 1, inode: ino_t(id), blocked: nil)
        }
        let folders = (1...30).map { candidate($0) }
        let extras = [candidate(51, kind: .dist), candidate(52, count: 1000)]
        var visits = 0
        let matches = DevVerifier.peers(for: folders[0], in: extras + folders) { item in
            visits += 1
            return item.inode > 3
        }
        check(matches == Array(folders[3..<15]) && visits == 14, "Limit the search to 12 usable copies in inventory order")
        let copy = candidate(3, kind: .pip, count: 100)
        check(DevVerifier.peers(for: candidate(1, kind: .pip), in: [copy]) == [copy],
              "Archive stores of different sizes can still share packages")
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
            check(plan.selectingFiles([item.path]) == nil, "A whole folder must never turn into a file selection")
            var calls: [String] = []
            let outcome = DevCleanup.execute(plan, acknowledged: true, verifier: verifier, trash: { calls.append($0) },
                                             native: { _ in fatalError("Unexpected native action") })
            check(calls == [item.path] && outcome.files.moved == plan.space, "Move only exact verified folder")
            blocked(.sameTree) { _ = try verifier.verify(item, reference: item.path) }
        }
        let item = projects.first { $0.kind == .node }!
        let plan = try verifier.findMatch(item, in: scan.items)
        let failed = DevCleanup.execute(plan, acknowledged: true, verifier: verifier,
                                        trash: { _ in throw TestError.expected }, native: { _ in fatalError() })
        check(failed.files.failures == plan.space.count && failed.files.processed > 1 && failed.files.moved.count == 0,
              "A failed folder move accounts for every selected file")
        let pair = scan.items.filter { $0.kind == .node }
        let batch = verifier.review(pair, in: scan.items)
        check(batch.checked == 2 && batch.plans.count == 1 && batch.kept.first?.reason == ReviewBlock.recovery.message,
              "Keep one recovery folder from a matching pair")
        let paused = verifier.review([item], in: scan.items)
        var resumedVerifier = verifier
        resumedVerifier.inactive = { _ in fatalError("Rechecked the first location or offered its recovery copy") }
        let resumed = resumedVerifier.review(pair, in: scan.items, continuing: paused)
        check(resumed.plans == [plan] && resumed.checked == 2 && resumed.kept.first?.reason == ReviewBlock.recovery.message,
              "Resuming a review preserves the original recovery copy and skips completed checks")
        let otherSide = try verifier.findMatch(pair.first { $0 != item }!, in: scan.items)
        check(!DevBatchReview.canConfirm([plan, otherSide], retention: Retention(), roots: DevRoots()),
              "Never authorize both sides of a match")
        let conflict = DevCleanup.execute([plan, otherSide], acknowledged: true, verifier: verifier,
                                          trash: { _ in fatalError() }, native: { _ in fatalError() })
        check(conflict.block == .notVerified, "Reject dependent selections at execution")
        try node(f, "Projects/third")
        let triple = try f.inventory().items.filter { $0.kind == .node }
        let copies = verifier.review(triple, in: triple)
        check(copies.plans.count == 2 && copies.kept.count == 1 &&
              copies.plans.allSatisfy { $0.reference == copies.kept[0].item.path },
              "Use one recovery copy for multiple matching installs")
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
        check(result.block != nil && result.files.moved.count == 0, "New file after review blocks the whole folder")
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
        let paths = [root + "/node_modules", root + "/dist"]
        check(try GitGuard.permitted(paths, disk: disk) == [paths[0]], "Batch Git checks require ignored paths")
        try f.put(root + "/.git/index", "malformed")
        blocked(.tracked) { try GitGuard.check(root + "/node_modules", disk: disk) }
        check(try GitGuard.permitted(paths, disk: disk).isEmpty, "A damaged index fails closed in a batch")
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
        // SwiftOnoneSupport can be smaller than the minimum accepted module.
        // Use the full CryptoKit module built for this test and a short copy.
        guard let moduleName = try FileManager.default.contentsOfDirectory(atPath: modules)
            .first(where: { $0.hasPrefix("CryptoKit-") && $0.hasSuffix(".swiftmodule") }) else {
            fatalError("Missing CryptoKit module in the test build cache")
        }
        let module = try Data(contentsOf: URL(fileURLWithPath: modules + "/" + moduleName))
        for root in ["Library/Developer/Xcode/DerivedData/ModuleCache.noindex", "Development/swift/.build/Modules"] {
            try f.put(root + "/" + moduleName, module)
            try f.put(root + "/CryptoKit-1111111111.swiftmodule", module.prefix(16_384))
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
            let plan: DevPlan
            do { plan = try verifier.verify(item, reference: ref) }
            catch { fatalError("Expected verified \(item.kind) fixture, got \(error)") }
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
                check(paths.count == 1 && paths.first!.hasPrefix(item.path + "/") && result.files.moved == plan.space,
                      "No whole-store cleanup")
                if item.kind == .xcode || item.kind == .swift {
                    check(paths[0].hasSuffix("/" + moduleName), "Only the full SDK module can qualify")
                }
                let failed = DevCleanup.execute(plan, acknowledged: true, verifier: verifier,
                                                trash: { _ in throw TestError.expected }, native: { _ in fatalError() })
                check(failed.files.failures == 1 && failed.files.moved.count == 0, "No fallback after failed move")
            }
        }
        print("PASS  Bytecode sources, SDK modules, archive matches and restricted native managers")
    }
    private static func localInstall() throws {
        // A small synthetic npm tarball. Its only files are the manifest and index.js below.
        let archive = Data(base64Encoded: "H4sIAAAAAAAC/+3T3wqCMBTH8T2K7Dp0pigIPYzVCvszRWcI0ru3sgi86aYE6fu52NnOLs7F9qvyzTHf66Aaqn9oSiO+TDlJHD+qM65KpdF7f++HYbJMhKfEBNrG5rUbL/5TL01+1jKTJ72zciEvum6K0rhG6Ctfuc66cKd+uM9kYba6c79EXq8C8/fMffB611/M+Jj/SI3yr9KU/E9Cd1VZW29TmsZ6Vrtl5dm61SQDAAAAAAAAAAAAAABgHm7cwi5BACgAAA==")!
        let hash = Data(SHA512.hash(data: archive))
        let id = hash.map { String(format: "%02x", $0) }.joined()
        let cache = ".npm/_cacache/content-v2/sha512/\(id.prefix(2))/\(id.dropFirst(2).prefix(2))/\(id.dropFirst(4))"
        let root = "Development/web"
        let modules = root + "/node_modules"
        let lockfile = lock.replacingOccurrences(of: Data(repeating: 97, count: 64).base64EncodedString(),
                                                  with: hash.base64EncodedString())
        func install(_ f: Fixture, script: String = "export const test = true", extra: String = "",
                     link: String = "../left/index.js") throws {
            try f.put(root + "/package.json", package)
            try f.put(root + "/package-lock.json", lockfile)
            let hidden = lockfile.replacingOccurrences(of: #""":{"dependencies":{"left":"1.0.0"}},"#, with: "")
            try f.put(modules + "/.package-lock.json", hidden)
            try f.put(modules + "/left/package.json", #"{"name":"left","version":"1.0.0","bin":{"left":"index.js"}}"#)
            try f.put(modules + "/left/index.js", script)
            try f.link(modules + "/.bin/left", link)
            if !extra.isEmpty { try f.put(modules + "/" + extra) }
        }
        let f = Fixture()
        try install(f)
        let item = try f.inventory().items.first!
        let verifier = try f.verifier()
        blocked(.noArchive) { _ = try verifier.findMatch(item, in: [item]) }
        try f.put(cache, archive)
        let plan = try verifier.findMatch(item, in: [item])
        guard case .folder(let copy) = plan.proof, plan.reference == nil, copy.packageInputs.count == 3 else {
            fatalError("Expected complete evidence for a single local npm installation")
        }
        var calls: [String] = []
        let result = DevCleanup.execute(plan, acknowledged: true, verifier: verifier,
                                        trash: { calls.append($0) }, native: { _ in fatalError() })
        check(calls == [modules] && result.files.moved == item.space, "Only the verified install is eligible")
        var busy = verifier
        busy.inactive = { _ in throw ReviewBlock.inUse }
        blocked(.inUse) { _ = try busy.verify(item) }
        let inventory = try f.inventory()
        let cacheItem = inventory.items.first { $0.kind == .npm }!
        try f.put("Mirrors/" + cache, archive)
        let archivePlan = try verifier.verify(cacheItem, reference: "Mirrors/" + cacheItem.path)
        check(!DevBatchReview.canConfirm([plan, archivePlan], retention: Retention(), roots: DevRoots()),
              "Keep the archives needed for recovery")
        try f.put(modules + "/left/notes.txt", "local edits")
        let changed = DevCleanup.execute(plan, acknowledged: true, verifier: verifier,
                                         trash: { _ in fatalError() }, native: { _ in fatalError() })
        check(changed.block != nil && changed.files.moved.count == 0, "A late modification blocks the whole installation")
        let changedArchive = Fixture()
        try install(changedArchive)
        try changedArchive.put(cache, archive)
        let original = try changedArchive.inventory().items.first { $0.kind == .node }!
        let checkArchive = try changedArchive.verifier()
        let approved = try checkArchive.verify(original)
        try FileManager.default.linkItem(atPath: changedArchive.home + "/" + cache,
                                         toPath: changedArchive.home + "/shared-archive")
        let unavailable = DevCleanup.execute(approved, acknowledged: true, verifier: checkArchive,
                                             trash: { _ in fatalError() }, native: { _ in fatalError() })
        check(unavailable.block != nil && unavailable.files.moved.count == 0, "Revalidate the cache at execution")
        for variant in ["edited", "extra", "extra directory", "link", "bad archive"] {
            let bad = Fixture()
            try install(bad, script: variant == "edited" ? "export const test = edit" : "export const test = true",
                        extra: variant == "extra" ? "left/secrets.txt" : "",
                        link: variant == "link" ? "../left/package.json" : "../left/index.js")
            try bad.put(cache, variant == "bad archive" ? Data("invalid".utf8) : archive)
            if variant == "extra directory" {
                try FileManager.default.createDirectory(atPath: bad.home + "/" + modules + "/unknown",
                                                        withIntermediateDirectories: false)
            }
            let folder = try bad.inventory().items.first { $0.kind == .node }!
            blocked { _ = try bad.verifier().verify(folder) }
        }
        blocked { _ = try Gzip.decode(archive.dropLast(10), limit: 32768) }
        blocked { _ = try Gzip.decode(archive, limit: 1024) }
        print("PASS  Single npm install, exact cached archives, edited files, extra data, symlinks and recovery inputs")
    }

    private static func generatedPacks() throws {
        let f = Fixture()
        let root = "Projects/site"
        try node(f, root)
        try f.put(root + "/src/index.js")
        let pack = Data([0x77, 0x70, 0x63, 1, 1, 0, 0, 0, 4, 0, 0, 0]) + Data("test".utf8)
        let compressed = Data(base64Encoded: "H4sIAAAAAAAC/ysvSGZkZGBgYAHiktTiEgBnSoYDEAAAAA==")!
        let next = root + "/.next/cache"
        let webpack = next + "/webpack/client-production"
        try f.put(webpack + "/0.pack", pack)
        try f.put(webpack + "/index.pack.gz", compressed)
        try f.put(webpack + "/1.pack", "handwritten")
        try f.put(webpack + "/2.pack", pack + Data("unexpected payload".utf8))
        try f.put(webpack + "/3.pack.gz", compressed.dropLast(5))
        try f.put(webpack + "/notes.pack", pack)
        try f.put(next + "/fetch-cache/0.pack", pack)
        try f.put(next + "/webpack/chats/0.pack", pack)
        try f.put(root + "/node_modules/.cache/webpack/default-development/0.pack", pack)
        try f.put(root + "/dist/data.txt")
        try f.put(".cache/uv/CACHEDIR.TAG")
        let inventory = try f.inventory()
        let verifier = try f.verifier()
        var updates: [Int] = []
        let review = verifier.review(inventory.items, in: inventory.items) { snapshot, _ in
            updates.append(snapshot.plans.count)
        }
        check(review.checked == 4 && review.plans.count == 2 && review.space.count == 3, "Only three generated packs")
        check(updates.contains(1), "Expose verified results during review")
        check(Set(review.kept.map(\.item.kind)) == [.dist, .uv], "Do not bundle unknown outputs or native cleanup")
        let started = verifier.review(inventory.items.filter { $0.kind != .node }, in: inventory.items)
        let continued = verifier.review(inventory.items, in: inventory.items, continuing: started)
        check(continued.checked == review.checked && continued.plans == review.plans && continued.space == review.space,
              "Continue pending checks without duplicating verified or kept locations")
        check(DevBatchReview.canConfirm(review.plans, retention: Retention(), roots: DevRoots()), "Accept mixed checks")
        check(!DevBatchReview.canConfirm(review.plans, retention: Retention(days: 14), roots: DevRoots()), "Recheck the age limit")
        check(!DevBatchReview.canConfirm(review.plans, retention: Retention(), roots: DevRoots(added: ["Extras"])), "Recheck scan folders")
        check(!DevBatchReview.canConfirm(review.plans + review.plans, retention: Retention(), roots: DevRoots()), "No duplicates")
        let plan = review.plans.first { $0.item.kind == .next }!
        var calls: [String] = []
        let result = DevCleanup.execute(plan, acknowledged: true, verifier: verifier,
                                        trash: { calls.append($0) }, native: { _ in fatalError() })
        check(result.files.moved == plan.space && calls == [webpack + "/0.pack", webpack + "/index.pack.gz"],
              "Keep fetch data, invalid packs and unknown files")
        check(plan.selectingFiles([]) == nil && plan.selectingFiles([calls[0], webpack + "/1.pack"]) == nil,
              "Reject empty selections and unverified paths")
        guard case .files(let packs) = plan.proof else { fatalError("Expected verified cache files") }
        let repeated = DevPlan(item: plan.item, retention: plan.retention, roots: plan.roots, reference: plan.reference,
                               proof: .files([packs[0], packs[0]]))
        check(repeated.selectingFiles([calls[0]]) == nil && repeated.selectingFiles(Set(calls)) == nil,
              "A duplicate path cannot stand in for an unverified file even if the counts match")
        let selection = plan.selectingFiles([calls[1]])!
        check(selection.selectingFiles(Set(calls)) == plan, "Editing a selection preserves the complete proof")
        var partialMoves: [String] = []
        let partial = DevCleanup.execute(selection, acknowledged: true, verifier: verifier,
                                         trash: { partialMoves.append($0) }, native: { _ in fatalError() })
        check(partial.files.moved == selection.space && selection.space.count == 1 && partialMoves == [calls[1]],
              "Move only the selected pack and report only its size")
        let narrowed = review.plans.map { $0 == plan ? selection : $0 }
        partialMoves = []
        let combined = DevCleanup.execute(narrowed, acknowledged: true, verifier: verifier,
                                          trash: { partialMoves.append($0) }, native: { _ in fatalError() })
        check(combined.files.moved.count == 2 && !partialMoves.contains(calls[0]) && partialMoves.contains(calls[1]),
              "Batch confirmation preserves a file selection")
        let copied = plan.selectingFiles([calls[0]])!
        check(!DevBatchReview.canConfirm([selection, copied], retention: Retention(), roots: DevRoots()),
              "A location cannot appear twice, even with separate file selections")
        let denied = DevCleanup.execute(review.plans, acknowledged: false, verifier: verifier,
                                        trash: { _ in fatalError() }, native: { _ in fatalError() })
        check(denied.block == .notVerified, "No batch actions without explicit acknowledgment")
        let all = DevCleanup.execute(review.plans, acknowledged: true, verifier: verifier,
                                     trash: { _ in }, native: { _ in fatalError() })
        check(all.files.moved == review.space && all.files.processed == review.space.count, "Combine verified actions across multiple types")
        let recent = DevVerifier(disk: try f.disk(), retention: Retention(), now: Date())
        check(recent.review(inventory.items, in: inventory.items).plans.isEmpty, "Do not offer recent packs")
        let stopped = DevCleanup.execute(review.plans, acknowledged: true, verifier: verifier,
                                         trash: { _ in withUnsafeCurrentTask { $0?.cancel() } }, native: { _ in fatalError() })
        check(stopped.block == .cancelled && stopped.files.moved.count == 1 && stopped.files.stopped == 2,
              "A cancelled batch must distinguish moved files from unchecked files")
        print("PASS  Mixed review, visible results, exact selections, kept locations and isolated webpack packs")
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
        check(!DevBatchReview.canConfirm([plan], retention: retention, roots: DevRoots()), "No irreversible batch operation")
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

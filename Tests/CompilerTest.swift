import Foundation
import CryptoKit

@main
struct CompilerTest {
    static func main() throws {
        let local = FileManager.default.currentDirectoryPath + "/.build/TestHomes/" + UUID().uuidString
        let python = "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9/bin/python3.9"
        guard FileManager.default.isExecutableFile(atPath: python) else {
            print("SKIP  No Apple Python 3.9 compiler is installed.")
            return
        }
        let root = local + "/Development/fixture"
        let manager = FileManager.default
        let env = local + "/compiler-env"
        try manager.createDirectory(atPath: env + "/bin", withIntermediateDirectories: true)
        try manager.createSymbolicLink(atPath: env + "/bin/python3.9", withDestinationPath: python)
        let config = "home = " + (python as NSString).deletingLastPathComponent + "\ninclude-system-site-packages = false\n"
        try Data(config.utf8).write(to: URL(fileURLWithPath: env + "/pyvenv.cfg"), options: .withoutOverwriting)
        try manager.createDirectory(atPath: root + "/__pycache__", withIntermediateDirectories: true)
        let source = "raise RuntimeError('This source must never execute')\n" + String(repeating: "# long line for the pipe\n", count: 8000)
        let file = root + "/demo.py"
        try Data(source.utf8).write(to: URL(fileURLWithPath: file), options: .withoutOverwriting)
        let stamp = Fingerprint.read(file)!
        let script = """
        import importlib._bootstrap_external as pyc, sys
        code = compile(sys.stdin.buffer.read(), sys.argv[1], 'exec', dont_inherit=True, optimize=0)
        sys.stdout.buffer.write(pyc._code_to_timestamp_pyc(code, int(sys.argv[2]), int(sys.argv[3])))
        """
        let result = try LocalTool.run("/usr/bin/sandbox-exec",
            ["-p", "(version 1) (allow default) (deny network*) (deny file-write*)", env + "/bin/python3.9",
             "-I", "-B", "-S", "-c", script, file, String(stamp.modifiedSeconds), String(stamp.size)],
            output: true, input: Data(source.utf8))
        guard result.status == 0, result.data.count > 64 else {
            print("FAIL  The isolated compiler could not run.")
            exit(1)
        }
        let cache = root + "/__pycache__/demo.cpython-39"
        try result.data.write(to: URL(fileURLWithPath: cache + ".pyc"), options: .withoutOverwriting)
        var corrupt = result.data
        corrupt[corrupt.count - 1] ^= 0x20
        try corrupt.write(to: URL(fileURLWithPath: cache + ".opt-1.pyc"), options: .withoutOverwriting)
        let disk = try DeveloperDisk(home: local)
        let now = Date().addingTimeInterval(30 * 86_400)
        let inventory = try DevScanner(disk: disk).scan(at: now)
        let plan = try DevVerifier(disk: disk, retention: Retention(), now: now).verify(inventory.items[0])
        guard case .files(let files) = plan.proof, files.count == 1, files.first!.path.hasSuffix("/demo.cpython-39.pyc")
        else { fatalError("Expected the matching bytecode file only") }
        print("PASS  Isolated compilation matched the complete module, skipped damage and never executed the source.")
        let venv = root + "/.venv"
        let package = venv + "/lib/python3.9/site-packages/demo"
        try manager.createDirectory(atPath: package + "/__pycache__", withIntermediateDirectories: true)
        try Data(config.utf8).write(to: URL(fileURLWithPath: venv + "/pyvenv.cfg"), options: .withoutOverwriting)
        let module = package + "/library.py"
        try Data(source.utf8).write(to: URL(fileURLWithPath: module), options: .withoutOverwriting)
        let library = Fingerprint.read(module)!
        let output = try LocalTool.run("/usr/bin/sandbox-exec",
            ["-p", "(version 1) (allow default) (deny network*) (deny file-write*)", python,
             "-I", "-B", "-S", "-c", script, module, String(library.modifiedSeconds), String(library.size)],
            output: true, input: Data(source.utf8))
        let bytecode = package + "/__pycache__/library.cpython-39.pyc"
        try output.data.write(to: URL(fileURLWithPath: bytecode), options: .withoutOverwriting)
        try output.data.write(to: URL(fileURLWithPath: package + "/library.pyc"), options: .withoutOverwriting)
        try output.data.write(to: URL(fileURLWithPath: package + "/__pycache__/orphan.cpython-39.pyc"),
                              options: .withoutOverwriting)
        let verifier = DevVerifier(disk: disk, retention: Retention(), now: now)
        let mixed = try DevScanner(disk: disk).scan(at: now).items
        let review = verifier.review(mixed, in: mixed)
        guard review.plans.count == 2, review.space.count == 2, review.plans.contains(plan),
              let partial = review.plans.first(where: { $0.item.kind == .environment }) else {
            fatalError("Standalone and environment bytecode should qualify without a second build or a requirements file.")
        }
        var moves: [String] = []
        let tested = DevCleanup.execute(partial, acknowledged: true, verifier: verifier,
                                        trash: { moves.append($0) }, native: { _ in fatalError() })
        guard tested.files.moved.count == 1, moves == [String(bytecode.dropFirst(local.count + 1))] else {
            fatalError("The environment, sources, orphaned files and sourceless modules must stay in place.")
        }
        let selection = review.plans
        var batchMoves: [String] = []
        let batch = DevCleanup.execute(selection, acknowledged: true, verifier: verifier,
                                       trash: { batchMoves.append($0) }, native: { _ in fatalError() })
        guard batch.files.moved == review.space && Set(batchMoves) == Set(moves + files.map(\.path)) else {
            fatalError("Batch and single-location checks must agree on every file.")
        }
        // A new hard link invalidates only this source, even if its contents did not change.
        try manager.linkItem(atPath: file, toPath: root + "/linked.py")
        var stillValid: [String] = []
        let stale = DevCleanup.execute(selection, acknowledged: true, verifier: verifier,
                                       trash: { stillValid.append($0) }, native: { _ in fatalError() })
        guard stillValid == moves && stale.files.changed == 1 && stale.files.moved == partial.space else {
            fatalError("A changed source must be excluded from a mixed selection.")
        }
        print("PASS  A newly shared input blocks only its own files during simulated mixed cleanup.")
        print("PASS  Batch and individual review agree. Only reproducible __pycache__ files qualify inside a virtual environment.")
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
        do {
            try DevVerifier.checkIdle(root)
            fatalError("Open files must block a whole-folder move.")
        } catch ReviewBlock.inUse {}
        try handle.close()
        try DevVerifier.checkIdle(root)
        print("PASS  A held file blocks the folder until the handle closes.")
        try checkHashCaches(root: root + "/by_hash", python: python, verifier: verifier)
    }

    static func checkHashCaches(root: String, python: String, verifier: DevVerifier) throws {
        let manager = FileManager.default
        let cache = root + "/__pycache__"
        try manager.createDirectory(atPath: cache, withIntermediateDirectories: true)
        let source = Data("# café\r\nraise RuntimeError('Never execute this file')\r\n".utf8)
        let script = """
        import importlib.util, importlib._bootstrap_external as pyc, sys
        text = sys.stdin.buffer.read()
        code = compile(text, sys.argv[1], 'exec', dont_inherit=True, optimize=0)
        digest = importlib.util.source_hash(text)
        sys.stdout.buffer.write(pyc._code_to_hash_pyc(code, digest, checked=sys.argv[2] == "checked"))
        """
        for name in ["checked", "unchecked", "old_hash", "damaged", "bad_flags", "reserved", "orphan"] {
            let file = root + "/" + name + ".py"
            if name != "orphan" {
                try source.write(to: URL(fileURLWithPath: file), options: .withoutOverwriting)
            }
            let result = try LocalTool.run("/usr/bin/sandbox-exec",
                ["-p", "(version 1) (allow default) (deny network*) (deny file-write*)", python,
                 "-I", "-B", "-S", "-c", script, file, name], output: true, input: source)
            precondition(result.status == 0 && result.data.count > 64)
            var data = result.data
            switch name {
            case "old_hash": data[8] ^= 1
            case "damaged": data[data.count - 1] ^= 1
            case "bad_flags": data[4] = 2
            case "reserved": data[5] = 1
            default: break
            }
            try data.write(to: URL(fileURLWithPath: cache + "/" + name + ".cpython-39.pyc"), options: .withoutOverwriting)
        }
        let inventory = try DevScanner(disk: verifier.disk).scan(at: verifier.now)
        let item = inventory.items.first { $0.path.hasSuffix("/by_hash/__pycache__") }!
        let review = verifier.review([item], in: inventory.items)
        guard review.plans.count == 1, case .files(let files) = review.plans[0].proof,
              files.map({ ($0.path as NSString).lastPathComponent }) == ["checked.cpython-39.pyc", "unchecked.cpython-39.pyc"]
        else { fatalError("Both hash modes need a matching source hash and identical bytecode. Reject unknown flags.") }
        var simulated: [String] = []
        let result = DevCleanup.execute(review.plans, acknowledged: true, verifier: verifier,
                                        trash: { simulated.append($0) }, native: { _ in fatalError() })
        precondition(result.files.moved == review.space && simulated == files.map(\.path))
        let subset = review.plans[0].selectingFiles([files[1].path])!
        let other = inventory.items.first { $0.kind == .environment }!
        let environment = try verifier.verify(other)
        var picked: [String] = []
        let selection = DevCleanup.execute([subset, environment], acknowledged: true, verifier: verifier,
                                           trash: { picked.append($0) }, native: { _ in fatalError() })
        precondition(picked.first == files[1].path && !picked.contains(files[0].path))
        precondition(selection.files.moved == subset.space + environment.space)
        try manager.linkItem(atPath: root + "/checked.py", toPath: root + "/shared.py")
        let changed = DevCleanup.execute(review.plans, acknowledged: true, verifier: verifier,
                                         trash: { _ in fatalError("Expected the plan to change") }, native: { _ in fatalError() })
        precondition(changed.block == .changed && changed.files.moved.count == 0)
        let stale = DevCleanup.execute([subset, environment], acknowledged: true, verifier: verifier,
                                       trash: { precondition(!$0.hasPrefix(item.path)) }, native: { _ in fatalError() })
        precondition(stale.files.changed == 1 && stale.files.moved == environment.space)
        print("PASS  A partial file selection rechecks the full proof and never adds other files.")
        print("PASS  Both CPython hash modes require exact source and payload matches. Shared inputs block a stale plan.")
    }
}

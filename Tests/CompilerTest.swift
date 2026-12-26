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
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
        do {
            try DevVerifier.checkIdle(root)
            fatalError("Open files must block a whole-folder move.")
        } catch ReviewBlock.inUse {}
        try handle.close()
        try DevVerifier.checkIdle(root)
        print("PASS  A held file blocks the folder until the handle closes.")
    }
}

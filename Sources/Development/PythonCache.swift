import CryptoKit
import Foundation

// Compile source as text without importing it. Never unmarshal a cache file.
// Run in isolated mode with site initialization, writes and network access disabled.
struct PythonCache {
    struct Input: Encodable {
        let path: String
        let text: String
        let optimization: Int
        let expected: String
        let sourceHash: Data?
    }

    private struct Module {
        let source: String
        let input: Fingerprint
        let path: String
        let stamp: Fingerprint
        let optimization: Int
        let sourceHash: Data?
    }

    private var byInterpreter: [String: [Module]] = [:]

    mutating func consider(path: String, name: String, root: String, stamp: Fingerprint, disk: DeveloperDisk) throws {
        guard let match = name.wholeMatch(of: /([a-zA-Z0-9_]+)\.cpython-3(9|10|11|12|13|14)(?:\.opt-([12]))?\.pyc/),
              let minor = Int(match.2) else { return }
        let source = (root as NSString).deletingLastPathComponent + "/" + match.1 + ".py"
        let magic: [Int: UInt16] = [9: 3425, 10: 3439, 11: 3495, 12: 3531, 13: 3571, 14: 3627]
        let interpreters = ["/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.\(minor)/bin/python3.\(minor)",
                            "/Library/Frameworks/Python.framework/Versions/3.\(minor)/bin/python3.\(minor)",
                            "/opt/homebrew/bin/python3.\(minor)", "/usr/local/bin/python3.\(minor)"]
        guard let interpreter = interpreters.first(where: FileManager.default.isExecutableFile),
              let state = disk.metadata(source), let input = Fingerprint.eligible(state),
              !DeveloperDisk.protected(state), input.size <= 2_097_152, stamp.size <= 16_777_216 else { return }
        let header = try disk.read(path, maxBytes: 64, prefixOnly: true)
        guard header.count == 64, header[2] == 13, header[3] == 10, header[16] & 0x7f == 0x63,
              header.withUnsafeBytes({ $0.loadUnaligned(as: UInt16.self) }) == magic[minor],
              !disk.hasResourceFork(path) else { return }
        let sourceHash: Data?
        switch header.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }) {
        case 0:
            guard header.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) }) == UInt32(truncatingIfNeeded: input.modifiedSeconds),
                  header.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self) }) == input.size else { return }
            sourceHash = nil
        case 1, 3:
            // PEP 552. Check the source even if the Python loader would trust the cache.
            sourceHash = header.subdata(in: 8..<16)
        default: return
        }
        let level = match.3.flatMap { Int($0) } ?? 0
        byInterpreter[interpreter, default: []].append(Module(source: source, input: input, path: path,
                                                              stamp: stamp, optimization: level, sourceHash: sourceHash))
    }

    func verified(on disk: DeveloperDisk) throws -> [VerifiedFile] {
        var verified: [VerifiedFile] = []
        for (interpreter, modules) in byInterpreter {
            var batch: [Input] = []
            var files: [VerifiedFile] = []
            var bytes: Int64 = 0
            func flush() throws {
                guard !batch.isEmpty else { return }
                let indexes = try Self.compare(batch, interpreter: interpreter)
                for index in indexes { verified.append(files[index]) }
                batch = []
                files = []
                bytes = 0
            }
            for module in modules {
                try Task.checkCancellation()
                let source = try disk.read(module.source, maxBytes: 2_097_152)
                guard let info = disk.metadata(module.source), Fingerprint.eligible(info) == module.input,
                      let text = String(data: source, encoding: .utf8), !text.contains("\0") else { continue }
                let cache = try disk.read(module.path, maxBytes: 16_777_216)
                guard let current = disk.metadata(module.path), Fingerprint.eligible(current) == module.stamp,
                      !DeveloperDisk.protected(current) else { continue }
                let digest = Data(SHA256.hash(data: cache.dropFirst(16))).base64EncodedString()
                batch.append(Input(path: disk.home + "/" + module.source, text: text,
                                   optimization: module.optimization, expected: digest, sourceHash: module.sourceHash))
                files.append(VerifiedFile(path: module.path, fingerprint: module.stamp,
                                          evidence: Data(SHA256.hash(data: source)), input: module.source))
                bytes += module.input.size
                if bytes >= 4_194_304 || files.count == 384 { try flush() }
            }
            try flush()
        }
        return verified
    }

    static func compare(_ inputs: [Input], interpreter: String) throws -> [Int] {
        let script = """
        import base64, hashlib, importlib.util, json, marshal, sys
        matches = []
        for index, item in enumerate(json.load(sys.stdin)):
            try:
                if "sourceHash" in item:
                    actual = importlib.util.source_hash(item["text"].encode("utf-8"))
                    if actual != base64.b64decode(item["sourceHash"]):
                        continue
                code = compile(item["text"], item["path"], "exec", dont_inherit=True, optimize=item["optimization"])
                digest = hashlib.sha256(marshal.dumps(code)).digest()
                if digest == base64.b64decode(item["expected"]):
                    matches.append(index)
            except (ValueError, SyntaxError, OverflowError, RecursionError):
                continue
        print(json.dumps(matches))
        """
        let profile = "(version 1) (allow default) (deny network*) (deny file-write*)"
        let result = try LocalTool.run("/usr/bin/sandbox-exec",
            ["-p", profile, interpreter, "-I", "-B", "-S", "-W", "ignore", "-c", script],
            output: true, input: JSONEncoder().encode(inputs))
        guard result.status == 0, let matches = try? JSONDecoder().decode([Int].self, from: result.data),
              Set(matches).count == matches.count, matches.allSatisfy(inputs.indices.contains)
        else { throw ReviewBlock.unsupported }
        return matches
    }
}

import Foundation

// A manifest only qualifies a folder for a comparison. It is never proof on its own.
struct BuildInputs: Equatable {
    let files: [String: Data]
    let instruction: String

    private static let nodeLocks: Set<String> = ["package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "yarn.lock"]
    private static let pythonLocks: Set<String> = ["uv.lock", "poetry.lock", "Pipfile.lock", "requirements.txt"]
    private static let gradle: Set<String> = ["build.gradle", "build.gradle.kts"]

    static func hasRecipe(_ kind: DevKind, in names: Set<String>) -> Bool {
        switch kind {
        case .node, .next: names.contains("package.json") && !names.isDisjoint(with: nodeLocks)
        case .environment: !names.isDisjoint(with: pythonLocks)
        case .bytecode: names.contains { $0.hasSuffix(".py") }
        case .swift: names.contains("Package.swift")
        case .dist: hasRecipe(.node, in: names) || (names.contains("pyproject.toml") && hasRecipe(.environment, in: names))
        case .target: names.isSuperset(of: ["Cargo.toml", "Cargo.lock"])
        case .gradle, .gradleBuild: !names.isDisjoint(with: gradle) && names.contains("gradle.lockfile")
        default: true
        }
    }

    static func read(for kind: DevKind, parent: String, disk: DeveloperDisk) throws -> Self {
        var names = Set<String>()
        try disk.directory(parent) { name, info in
            if info.st_mode & S_IFMT == S_IFREG { names.insert(name) }
        }
        guard hasRecipe(kind, in: names) else { throw ReviewBlock.noInputs }
        var files: [String: Data] = [:]
        func load(_ file: String) throws -> String {
            let path = parent + "/" + file
            guard let stat = disk.metadata(path), !DeveloperDisk.protected(stat), stat.st_nlink == 1,
                  let data = try? disk.read(path, maxBytes: 16_777_216), !data.isEmpty,
                  let text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw ReviewBlock.noInputs }
            files[file] = data
            return text
        }
        func dictionary(_ text: String) throws -> [String: Any] {
            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            else { throw ReviewBlock.noInputs }
            return json
        }
        func rejectLocal(_ text: String) throws {
            if ["file:", "link:", "workspace:", "git+", "git@", "path = ", "editable = ", "directory = ", "portal:", "patch:"]
                .contains(where: text.contains) { throw ReviewBlock.noInputs }
        }
        func checkSources(_ candidates: [String], extensions: Set<String>) throws {
            var found = false
            for name in candidates {
                let base = parent + "/" + name
                guard let info = disk.metadata(base) else { continue }
                func record(_ file: String, _ state: stat) throws {
                    if state.st_mode & S_IFMT == S_IFDIR { return }
                    guard state.st_mode & S_IFMT == S_IFREG, !DeveloperDisk.protected(state), state.st_nlink == 1
                    else { throw ReviewBlock.noInputs }
                    let relative = String(file.dropFirst(parent.count + 1))
                    guard Rule.validPath(relative), !relative.split(separator: "/").contains(where: {
                        $0.hasPrefix(".env.") || [".git", ".env", "node_modules", ".venv", "sessions", "logs", "chats"].contains($0)
                    }) else { throw ReviewBlock.noInputs }
                    let ext = (file as NSString).pathExtension.lowercased()
                    guard !["log", "jsonl", "pem", "db", "sqlite", "key"].contains(ext) else { throw ReviewBlock.noInputs }
                    if extensions.contains(ext), state.st_size > 0 { found = true }
                    files["source/" + relative] = try disk.digest(file)
                }
                if info.st_mode & S_IFMT == S_IFDIR { try disk.walk(base, visit: record) }
                else { try record(base, info) }
            }
            guard found else { throw ReviewBlock.noInputs }
        }
        func node() throws -> String {
            let manifest = try load("package.json")
            try rejectLocal(manifest)
            let package = try dictionary(manifest)
            let locks = names.intersection(nodeLocks)
            guard locks.count == 1, let file = locks.first else { throw ReviewBlock.noInputs }
            let text = try load(file)
            try rejectLocal(text)
            var install: String
            switch file {
            case "yarn.lock":
                guard text.contains("integrity sha") || text.contains("checksum:") else { throw ReviewBlock.noInputs }
                install = "yarn install --frozen-lockfile"
            case "pnpm-lock.yaml":
                guard text.contains("lockfileVersion:"), text.contains("integrity: sha") else { throw ReviewBlock.noInputs }
                install = "pnpm install --frozen-lockfile"
            default:
                let lock = try dictionary(text)
                guard let version = lock["lockfileVersion"] as? Int, [2, 3].contains(version),
                      let entries = lock["packages"] as? [String: [String: Any]], let root = entries[""],
                      entries.count > 1 else { throw ReviewBlock.noInputs }
                for field in ["dependencies", "devDependencies", "optionalDependencies"] {
                    let declared = package[field] as? [String: String] ?? [:]
                    guard declared == root[field] as? [String: String] ?? [:],
                          declared.keys.allSatisfy({ entries["node_modules/" + $0] != nil })
                    else { throw ReviewBlock.noInputs }
                }
                for (key, entry) in entries where key != "" {
                    guard key.hasPrefix("node_modules/"), entry["link"] == nil,
                          let version = entry["version"] as? String, !version.isEmpty,
                          let source = entry["resolved"] as? String, source.hasPrefix("https://"),
                          let integrity = entry["integrity"] as? String, integrity.hasPrefix("sha512-"),
                          Data(base64Encoded: String(integrity.dropFirst(7)))?.count == 64
                    else { throw ReviewBlock.noInputs }
                }
                install = "npm ci"
            }
            if kind == .node { return install }
            guard let scripts = package["scripts"] as? [String: String], let build = scripts["build"],
                  !build.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  kind != .next || build.contains("next build") else { throw ReviewBlock.noInputs }
            try checkSources(["src", "app", "pages", "lib", "public", "index.html", "index.js", "index.ts"],
                             extensions: ["js", "ts", "tsx", "jsx", "vue", "svelte", "html", "mjs", "cjs"])
            for name in names where name.hasPrefix("tsconfig") || name.contains(".config.") {
                _ = try load(name)
            }
            let manager = install.split(separator: " ")[0]
            return install + " and " + manager + " run build"
        }
        func python() throws -> String {
            if names.contains("uv.lock") || names.contains("poetry.lock") {
                let uv = names.contains("uv.lock")
                let lock = try load(uv ? "uv.lock" : "poetry.lock")
                let project = try load("pyproject.toml")
                guard lock.contains("[[package]]"), lock.contains("sha256:"),
                      !lock.contains("git = "), !lock.contains("path = "),
                      project.contains("[project]") || project.contains("[tool.poetry]") else { throw ReviewBlock.noInputs }
                return uv ? "uv sync --frozen" : "poetry install"
            }
            if names.contains("Pipfile.lock") {
                _ = try load("Pipfile")
                let lock = try dictionary(load("Pipfile.lock"))
                guard let entries = lock["default"] as? [String: [String: Any]], !entries.isEmpty,
                      entries.values.allSatisfy({ ($0["version"] as? String)?.hasPrefix("==") == true && $0["hashes"] != nil })
                else { throw ReviewBlock.noInputs }
                return "pipenv sync"
            }
            let lines = try load("requirements.txt").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            guard !lines.isEmpty, lines.allSatisfy({
                $0.wholeMatch(of: /[A-Za-z0-9._-]+==[A-Za-z0-9.+!_-]+/) != nil
            }) else { throw ReviewBlock.noInputs }
            return "a fresh virtual environment and pip install -r requirements.txt"
        }

        let instruction: String
        switch kind {
        case .node, .next: instruction = try node()
        case .dist:
            if names.contains("package.json") { instruction = try node() }
            else {
                guard try load("pyproject.toml").contains("[build-system]") else { throw ReviewBlock.noInputs }
                try checkSources(["src"], extensions: ["py", "pyx", "rs"])
                instruction = try python() + " and python -m build"
            }
        case .environment: instruction = try python()
        case .target:
            guard try load("Cargo.toml").contains("[package]"),
                  try load("Cargo.lock").contains("[[package]]") else { throw ReviewBlock.noInputs }
            try checkSources(["src", "build.rs"], extensions: ["rs"])
            instruction = "cargo build --locked"
        case .swift:
            guard try load("Package.swift").contains("Package(")
            else { throw ReviewBlock.noInputs }
            try checkSources(["Sources"], extensions: ["swift", "m", "c", "cpp", "mm"])
            if names.contains("Package.resolved") { _ = try load("Package.resolved") }
            instruction = "swift build"
        case .gradleBuild, .gradle:
            guard let build = names.intersection(gradle).sorted().first, try load("gradle.lockfile").contains("=")
            else { throw ReviewBlock.noInputs }
            _ = try load(build)
            try checkSources(["src"], extensions: ["kt", "java", "scala", "groovy"])
            for name in ["settings.gradle", "settings.gradle.kts", "gradle.properties"] where names.contains(name) {
                _ = try load(name)
            }
            instruction = "the locked Gradle build"
        default: throw ReviewBlock.noInputs
        }
        return BuildInputs(files: files, instruction: instruction)
    }
}

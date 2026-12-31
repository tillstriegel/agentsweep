import Foundation

enum DevKind: String, CaseIterable, Sendable {
    case node = "Node dependencies"
    case environment = "Python environments"
    case bytecode = "Python bytecode"
    case swift = "Swift builds"
    case dist = "Distribution builds"
    case next = "Next.js builds"
    case target = "Rust builds"
    case gradleBuild = "Gradle builds"
    case xcode = "Xcode DerivedData"
    case gradle = "Gradle caches"
    case cargo = "Cargo caches"
    case npm = "npm cache"
    case pip = "pip cache"
    case uv = "uv cache"
    case pnpm = "pnpm store"
    case playwright = "Playwright browsers"
    case docker = "Docker build cache"

    var icon: String {
        switch self {
        case .node, .environment: "shippingbox"
        case .bytecode, .swift, .dist, .next, .target, .gradleBuild, .xcode: "hammer"
        case .docker: "square.3.layers.3d"
        default: "externaldrive"
        }
    }

    var isManagerStore: Bool { self == .uv || self == .pnpm }
    var isGlobal: Bool {
        switch self {
        case .xcode, .gradle, .cargo, .npm, .pip, .uv, .pnpm, .playwright: true
        default: false
        }
    }

    var projectName: String? {
        switch self {
        case .node: "node_modules"
        case .bytecode: "__pycache__"
        case .swift: ".build"
        case .next: ".next"
        case .dist: "dist"
        case .target: "target"
        case .gradleBuild: "build"
        default: nil
        }
    }
}

struct DevRoots: Sendable, Equatable {
    let added: [String]
    let skipped: [String]
    private let skippedPaths: [String]

    init(added: [String] = [], skipped: [String] = []) {
        self.added = added.filter(Self.validExtraRoot)
        self.skipped = skipped.filter(Rule.validPath)
        skippedPaths = self.skipped.map { $0.lowercased() }
    }

    // Discovery can visit a parent to find siblings. Checking a whole tree must
    // stop if even one of its descendants is on the skip list.
    func skips(_ path: String, includingChildren: Bool = false) -> Bool {
        guard !skippedPaths.isEmpty else { return false }
        let name = path.lowercased()
        return skippedPaths.contains {
            Self.contains($0, name) || (includingChildren && Self.contains(name, $0))
        }
    }

    var projectsToScan: [String] { Self.projects + added }

    static let browsers = ["Library/Caches/ms-playwright", ".cache/ms-playwright"]
    static let environments = [".hermes/environments", ".local/share/virtualenvs", ".virtualenvs",
                               "Library/Caches/pypoetry/virtualenvs"]
    static let projects = [
        "Development", "Developer", "Projects", "Code", "src", "repos", "Sites",
        "dev", "Workspace", "Workspaces", "GitHub", "Documents/Codex", ".codex/worktrees",
        ".claude/worktrees"
    ] + environments

    static func browserInstall(_ name: String) -> Bool {
        name.wholeMatch(of: /(?:chromium|chromium_headless_shell|firefox|webkit|ffmpeg)-[0-9]{3,8}/) != nil
    }

    static func environmentName(_ name: String) -> Bool {
        [".venv", "venv", "env", ".virtualenv", "virtualenv"].contains(name)
    }

    // Only the tool's cache or store. Never use the entire tool home.
    static let stores: [String: DevKind] = [
        "Library/Developer/Xcode/DerivedData": .xcode,
        ".gradle/caches": .gradle,
        ".cargo/registry/cache": .cargo, ".cargo/registry/src": .cargo,
        ".cargo/registry/index": .cargo, ".cargo/git/checkouts": .cargo,
        ".npm/_cacache": .npm, ".cache/npm/_cacache": .npm, "Library/Caches/npm/_cacache": .npm,
        ".cache/pip": .pip, "Library/Caches/pip": .pip,
        ".cache/uv": .uv, "Library/Caches/uv": .uv, ".hermes/cache/uv": .uv,
        "Library/pnpm/store": .pnpm, ".local/share/pnpm/store": .pnpm,
        ".pnpm-store": .pnpm, ".hermes/cache/pnpm/store": .pnpm,
        "Library/Caches/pnpm": .pnpm, ".cache/pnpm": .pnpm
    ]

    static func kind(name: String, parentNames: Set<String>) -> DevKind? {
        switch name {
        case "node_modules": .node
        case _ where environmentName(name): .environment
        case "__pycache__": .bytecode
        case ".build": .swift
        case ".next": .next
        case "dist": .dist
        case "target": .target
        case "build" where !parentNames.isDisjoint(with: ["build.gradle", "build.gradle.kts"]): .gradleBuild
        case ".gradle": .gradle
        default: nil
        }
    }

    static func contains(_ root: String, _ path: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    // Use the same boundaries during discovery, folder selection and cleanup.
    // A user-added root must not bypass a protected parent on a case-insensitive disk.
    private static let excludedFolders: Set<String> = [
        "sessions", "chats", "logs", "backups", "library", "system", "trash",
        "node_modules", "dist", "target", "__pycache__", "env", "venv", "virtualenv",
        "vendor", "pods", "deriveddata", "carthage"
    ]
    private static let packages: Set<String> = [
        "app", "bundle", "framework", "photoslibrary", "xcodeproj", "xcworkspace", "xcarchive"
    ]

    static func projectFolder(_ name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }
        let lower = name.lowercased()
        return !excludedFolders.contains(lower) && !packages.contains((lower as NSString).pathExtension)
    }

    func permitted(_ path: String, kind: DevKind) -> Bool {
        guard Rule.validPath(path), !skips(path, includingChildren: true) else { return false }
        if let known = Self.stores[path] { return kind == known }
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        if kind == .playwright { return Self.browsers.contains(parent) && Self.browserInstall(name) }
        let validName = name == kind.projectName || (kind == .gradle && name == ".gradle")
            || (kind == .environment && (Self.environmentName(name) || (Self.environments.contains(parent) && Self.projectFolder(name))))
        guard validName else { return false }
        return projectsToScan.contains { root in
            guard Self.contains(root, path), root != path else { return false }
            let components = path.dropFirst(root.count + 1).split(separator: "/").dropLast()
            return components.count <= 16 && components.allSatisfy { Self.projectFolder(String($0)) }
        }
    }

    static func validExtraRoot(_ path: String) -> Bool {
        Rule.validPath(path) && path.split(separator: "/").allSatisfy { projectFolder(String($0)) }
    }
}

struct DevArtifact: Identifiable, Equatable, Sendable {
    let path: String
    let kind: DevKind
    let space: Space
    let latest: Date
    let device: dev_t
    let inode: ino_t
    let blocked: String?
    var docker: DockerRecord? = nil
    var oldestFile: Date? = nil
    var id: String { path }

    var fileReview: Bool {
        switch kind {
        case .bytecode, .swift, .xcode, .npm, .pip: true
        case .cargo: path == ".cargo/registry/cache"
        case .gradle: path == ".gradle/caches"
        default: false
        }
    }

    // These checks can find individual generated files even in a recently used folder.
    var hasGeneratedFiles: Bool {
        switch kind {
        case .bytecode, .xcode, .swift, .environment, .next, .node: true
        default: false
        }
    }

    var needsCopy: Bool { !hasGeneratedFiles && kind != .docker }
    var canCompare: Bool { needsCopy || [.swift, .node, .next, .environment].contains(kind) }
    // Archive stores can share individual packages even when their total file counts differ.
    var comparesArchives: Bool { fileReview && needsCopy }

    func protection(at date: Date, retention: Retention) -> String? {
        if let blocked { return blocked }
        if let oldestFile, !retention.permits(.cache, modified: oldestFile, at: date) {
            return ReviewBlock.recent.message
        }
        if fileReview || hasGeneratedFiles { return nil }
        if !retention.permits(.cache, modified: latest, at: date) {
            return ReviewBlock.recent.message
        }
        return nil
    }
}

struct DevScanIssue: Sendable, Equatable {
    enum Reason: Sendable { case addedFolder, unavailable, depth }
    let path: String
    let reason: Reason
}

struct DevInventory: Sendable {
    let date: Date
    var items: [DevArtifact] = []
    private(set) var incomplete = 0
    private(set) var issues: [DevScanIssue] = []
    var dockerStatus = "Docker has not been checked."

    mutating func recordIssue(_ path: String, _ reason: DevScanIssue.Reason = .unavailable) {
        incomplete += 1
        // A deep directory tree can exceed the search limit thousands of times.
        if issues.count < 20 { issues.append(DevScanIssue(path: path, reason: reason)) }
    }

    var space: Space { items.reduce(Space()) { $0 + $1.space } }
    var groups: [DevGroup] {
        Dictionary(grouping: items, by: \.kind).map(DevGroup.init).sorted { $0.space.bytes > $1.space.bytes }
    }
}

struct DevGroup: Identifiable, Sendable {
    let kind: DevKind
    let items: [DevArtifact]
    let space: Space
    var id: DevKind { kind }

    init(kind: DevKind, items: [DevArtifact]) {
        self.kind = kind
        self.items = items.sorted { $0.space.bytes > $1.space.bytes }
        space = items.reduce(Space()) { $0 + $1.space }
    }
}

enum ReviewBlock: Error, Equatable, Sendable {
    case unavailable, changed, unsafe, recent, tracked, noInputs, noMatch, sameTree
    case unsupported, notLocal, notVerified, inUse, cancelled, noCache, noArchive, separate, recovery

    var message: String {
        switch self {
        case .unavailable: "Some files could not be checked. Scan again when they are available."
        case .changed: "Files or build inputs changed. Scan again before you continue."
        case .unsafe: "This folder contains protected files, links or unrecognized data."
        case .recent: "The folder has changed within the selected age limit."
        case .tracked: "Git tracks files here, the output is not ignored, or Git could not verify it."
        case .noInputs: "The required source, build settings or locked dependencies are missing."
        case .noMatch: "The rebuild does not match all required files. The original stays protected."
        case .sameTree: "Choose an independent rebuild in another folder on this Mac."
        case .unsupported: "The required local tool or cache format is unavailable."
        case .notLocal: "Choose a local folder inside your home folder without symbolic links."
        case .notVerified: "This location needs a matching copy. Open it to choose one."
        case .noCache: "No older generated files passed the checks."
        case .noArchive: "The local npm cache is missing a locked package. Keep this install or compare a separate build."
        case .separate: "Pruning bypasses Trash. Review this location separately."
        case .recovery: "This location is needed to restore another selection."
        case .inUse: "Files are open, or the tool could not confirm that the folder is idle."
        case .cancelled: "Check stopped. No files moved."
        }
    }
}

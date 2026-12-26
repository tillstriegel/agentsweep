import Foundation

enum Rule: Sendable {
    case inventory, hermesOther, browser, codexCatalog, web, claudeCache
    case log, geminiCache, codexSession, claudeSession, hermesSession, geminiSession
    case piSession, uuidSession, openClawSession

    var isInventory: Bool { self == .inventory || self == .hermesOther }

    // The part below the scan root is always relative and comes from directory entries.
    // Unknown files stay in the inventory, even inside a supported cache.
    func classify(_ path: String, root: String) -> Kind {
        guard !isInventory, Self.validPath(path) else { return .other }
        let parts = path.split(separator: "/")
        let name = parts[parts.count - 1]
        guard !parts.contains(where: { $0.hasPrefix(".") }) else { return .other }

        switch self {
        case .inventory, .hermesOther:
            return .other
        case .browser:
            // Chromium's simple disk cache stores entries separately from its indexes.
            let folder = root.split(separator: "/").suffix(1) + parts.dropLast()
            guard folder.suffix(2) == ["Cache", "Cache_Data"]
                    || folder.suffix(2) == ["Code Cache", "js"]
                    || folder.suffix(2) == ["Code Cache", "wasm"],
                  name.wholeMatch(of: /[0-9a-f]{16}_[01s]/) != nil else { return .other }
            return .cache
        case .codexCatalog:
            let allowed = ["codex_apps_tools", "codex_apps_server_info", "codex_app_directory",
                           "remote_plugin_catalog", "bundled_plugin_exclusions"]
            guard parts.count == 2, allowed.contains(String(parts[0])),
                  name.wholeMatch(of: /[0-9a-f]{16,128}\.json/) != nil else { return .other }
            return .cache
        case .web:
            return parts.count == 1 && name.wholeMatch(of: /.+-[a-f0-9]{8,64}(\.cache)?\.md/) != nil
                ? .cache : .other
        case .claudeCache:
            return path == "changelog.md" ? .cache : .other
        case .log, .geminiCache:
            if self == .geminiCache && parts[0] != "Logs" { return .other }
            return name.wholeMatch(of: /.+\.log(\.[0-9]{1,4})?(\.gz)?/) != nil ? .logs : .other
        case .codexSession:
            let range = NSRange(path.startIndex..., in: path)
            return Self.rollout?.firstMatch(in: path, range: range)?.range == range ? .chats : .other
        case .claudeSession, .uuidSession:
            guard parts.count == 2, name.hasSuffix(".jsonl"),
                  UUID(uuidString: String(name.dropLast(6))) != nil else { return .other }
            return .chats
        case .hermesSession:
            return parts.count == 1 && name.wholeMatch(of: /request_dump_[a-zA-Z0-9_-]+\.json/) != nil
                ? .logs : .other
        case .geminiSession:
            guard parts.count == 3, parts[1] == "chats",
                  name.wholeMatch(of: /session-[a-zA-Z0-9T:_-]+\.json(l)?/) != nil else { return .other }
            return .chats
        case .piSession:
            guard parts.count == 2, name.wholeMatch(of: /[0-9]{4}-[0-9T.\-Z]+_[0-9a-f-]{36}\.jsonl/) != nil
            else { return .other }
            return .chats
        case .openClawSession:
            guard parts.count == 3, parts[1] == "sessions", name.hasSuffix(".jsonl"),
                  UUID(uuidString: String(name.dropLast(6))) != nil else { return .other }
            return .chats
        }
    }

    // Compile once. A single Codex installation can have tens of thousands of rollouts.
    private static let rollout = try? NSRegularExpression(pattern:
        #"(?:[0-9]{4}/[0-9]{2}/[0-9]{2}/)?rollout-[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}-[0-9]{2}-[0-9]{2}-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jsonl(?:\.zst)?"#)

    static func validPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return false }
        return !path.split(separator: "/", omittingEmptySubsequences: false)
            .contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }
}

struct Retention: Equatable, Sendable {
    static let options = [1, 7, 14, 30, 60, 90, 180]
    static let minimumHistoryDays = 30
    let days: Int

    init(days: Int = 7) {
        self.days = Self.options.contains(days) ? days : 7
    }

    var historyDays: Int { max(days, Self.minimumHistoryDays) }

    func permits(_ kind: Kind, modified: Date, at date: Date) -> Bool {
        let age = kind.needsOptIn ? historyDays : days
        return kind != .other && modified < date.addingTimeInterval(-Double(age) * 86_400)
    }
}

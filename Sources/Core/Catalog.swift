import Foundation

enum Agent: String, CaseIterable, Identifiable, Sendable {
    case codex = "Codex"
    case hermes = "Hermes"
    case claude = "Claude"
    case gemini = "Gemini"
    case cursor = "Cursor"
    case chatGPT = "ChatGPT"
    case antigravity = "Antigravity"
    case pi = "Pi"
    case openCode = "OpenCode"
    case droid = "Droid"
    case copilot = "GitHub Copilot"
    case windsurf = "Windsurf"
    case kiro = "Kiro"
    case openClaw = "OpenClaw"
    case goose = "Goose"
    case continueDev = "Continue"
    case cline = "Cline"
    case aider = "Aider"
    case models = "Local models"
    case browsers = "Shared browsers"

    var id: String { rawValue }
}

enum Kind: String, Sendable, CaseIterable {
    case cache = "Caches"
    case logs = "Logs"
    case chats = "Chats"
    case other = "View only"

    var needsOptIn: Bool { self == .chats || self == .logs }
}

struct Source: Identifiable, Hashable, Sendable {
    let agent: Agent
    let title: String
    let root: String
    let rule: Rule
    var id: String { root }

    init(_ agent: Agent, _ title: String, _ path: String, _ rule: Rule = .inventory) {
        self.agent = agent
        self.title = title
        self.root = path
        self.rule = rule
    }
}

// These are the only scan roots. Do not infer a cleanup policy from a folder name.
enum Catalog {
    static let sources: [Source] = {
        var roots: [Source] = [
            Source(.codex, "Tool catalogs", ".codex/cache", .codexCatalog),
            Source(.codex, "Session transcripts", ".codex/sessions", .codexSession),
            Source(.codex, "Archived sessions", ".codex/archived_sessions", .codexSession),
            Source(.codex, "Command history", ".codex/history.jsonl"),
            Source(.codex, "CLI logs", ".codex/log", .log),
            Source(.codex, "Desktop logs", "Library/Logs/com.openai.codex", .log),
            Source(.codex, "Shell snapshots", ".codex/shell_snapshots"),
            Source(.codex, "Change snapshots", ".codex/turn-diff-snapshots"),
            Source(.codex, "Generated images", ".codex/generated_images"),
            Source(.codex, "Visualizations", ".codex/visualizations"),
            Source(.codex, "Attachments", ".codex/attachments"),
            Source(.codex, "Temporary files", ".codex/tmp"),
            Source(.codex, "Plugin staging", ".codex/.tmp"),
            Source(.codex, "Runtime packages", ".codex/packages"),
            Source(.codex, "Runtime downloads", ".cache/codex-runtimes"),
            Source(.codex, "Browser sessions", ".codex/browser"),
            Source(.codex, "Computer use", ".codex/computer-use"),
            Source(.codex, "Desktop runtime", ".codex/skydive"),
            Source(.codex, "Web data", "Library/Application Support/com.openai.codex/web"),
            Source(.codex, "Plugin cache", ".codex/plugins/cache"),
            Source(.codex, "Worktrees", ".codex/worktrees"),
            Source(.codex, "App downloads", "Library/Caches/com.openai.codex"),

            Source(.hermes, "Web cache", ".hermes/cache/web", .web),
            Source(.hermes, "Agent logs", ".hermes/logs", .log),
            Source(.hermes, "Session files", ".hermes/sessions", .hermesSession),
            Source(.hermes, "Terminal sessions", ".hermes/terminal-sessions"),
            Source(.hermes, "Package store", ".hermes/cache/pnpm"),
            Source(.hermes, "Python packages", ".hermes/cache/uv"),
            Source(.hermes, "Other caches", ".hermes/cache", .hermesOther),
            Source(.hermes, "Audio files", ".hermes/audio_cache"),
            Source(.hermes, "Image files", ".hermes/image_cache"),
            Source(.hermes, "Attachments", ".hermes/attachments"),
            Source(.hermes, "Artifacts", ".hermes/artifacts"),
            Source(.hermes, "Backups", ".hermes/backups"),
            Source(.hermes, "State snapshots", ".hermes/state-snapshots"),
            Source(.hermes, "Checkpoints", ".hermes/checkpoints"),
            Source(.hermes, "Temporary files", ".hermes/tmp"),
            Source(.hermes, "Installer cache", ".hermes/bootstrap-cache"),
            Source(.hermes, "Browser profiles", ".hermes/browser-profiles"),
            Source(.hermes, "Installed versions", ".hermes/installs"),
            Source(.hermes, "Node runtime", ".hermes/node"),
            Source(.hermes, "Environments", ".hermes/environments"),
            Source(.hermes, "Plugin backups", ".hermes/plugin-backups"),
            Source(.hermes, "Room attachments", ".hermes/hosted-room-attachments"),
            Source(.hermes, "Images", ".hermes/images"),
            Source(.hermes, "Agent runtime", ".hermes/runtime"),

            Source(.claude, "CLI cache", ".claude/cache", .claudeCache),
            Source(.claude, "Session files", ".claude/projects", .claudeSession),
            Source(.claude, "Command history", ".claude/history.jsonl"),
            Source(.claude, "Debug logs", ".claude/debug", .log),
            Source(.claude, "Child logs", ".claude/child-logs", .log),
            Source(.claude, "Image attachments", ".claude/image-cache"),
            Source(.claude, "Paste history", ".claude/paste-cache"),
            Source(.claude, "File snapshots", ".claude/file-history"),
            Source(.claude, "Shell snapshots", ".claude/shell-snapshots"),
            Source(.claude, "Backups", ".claude/backups"),
            Source(.claude, "Plugin cache", ".claude/plugins/cache"),
            Source(.claude, "CLI downloads", ".cache/claude"),
            Source(.claude, "Installed versions", ".local/share/claude/versions"),

            Source(.gemini, "CLI sessions and tools", ".gemini/tmp", .geminiSession),
            Source(.gemini, "App cache", "Library/Caches/com.google.GeminiMacOS", .geminiCache),
            Source(.antigravity, "Downloads", ".cache/antigravity"),
            Source(.cursor, "CLI versions", ".local/share/cursor-agent/versions"),
            Source(.cursor, "Project history", ".cursor/projects"),
            Source(.cursor, "Agent sessions", ".cursor/chats"),
            Source(.chatGPT, "App cache", "Library/Caches/com.openai.sky.app"),
            Source(.chatGPT, "Desktop cache", "Library/Caches/com.openai.chat"),
            Source(.chatGPT, "Computer use cache", "Library/Caches/com.openai.sky.CUAService"),
            Source(.chatGPT, "Local app data", "Library/Application Support/com.openai.chat"),
            Source(.pi, "Agent cache", ".pi/agent/cache"),
            Source(.pi, "Session transcripts", ".pi/agent/sessions", .piSession),
            Source(.openCode, "Tool cache", ".cache/opencode"),
            Source(.openCode, "Agent logs", ".local/share/opencode/log", .log),
            Source(.openCode, "Tool output", ".local/share/opencode/tool-output"),
            Source(.openCode, "Local sessions", ".local/share/opencode/storage"),
            Source(.openCode, "Snapshots", ".local/share/opencode/snapshot"),
            Source(.droid, "Tool cache", ".factory/cache"),
            Source(.droid, "Agent logs", ".factory/logs", .log),
            Source(.droid, "Session transcripts", ".factory/sessions", .uuidSession),
            Source(.droid, "Snapshots", ".factory/snapshots"),
            Source(.droid, "Temporary files", ".factory/temp"),
            Source(.copilot, "Agent logs", ".copilot/logs", .log),
            Source(.copilot, "Session state", ".copilot/session-state"),
            Source(.copilot, "CLI cache", ".copilot/cache"),
            Source(.copilot, "Editor chat data", "Library/Application Support/Code/User/globalStorage/github.copilot-chat"),
            Source(.cline, "Editor tasks", "Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/tasks"),
            Source(.windsurf, "Conversation data", ".codeium/windsurf/cascade"),
            Source(.kiro, "CLI logs", ".kiro/logs", .log),
            Source(.openClaw, "Agent logs", ".openclaw/logs", .log),
            Source(.openClaw, "Agent sessions", ".openclaw/agents", .openClawSession),
            Source(.goose, "Session data", ".local/share/goose/sessions"),
            Source(.goose, "Agent logs", ".local/state/goose/logs", .log),
            Source(.continueDev, "Session data", ".continue/sessions"),
            Source(.continueDev, "Log files", ".continue/logs", .log),
            Source(.cline, "Task data", ".cline/data/tasks"),
            Source(.aider, "Tool cache", ".aider/caches"),
            Source(.models, "Ollama", ".ollama/models"),
            Source(.models, "Hugging Face", ".cache/huggingface/hub"),
            Source(.models, "LM Studio", ".lmstudio/models"),
            Source(.browsers, "Playwright MCP", "Library/Caches/ms-playwright-mcp"),
            Source(.browsers, "Playwright", "Library/Caches/ms-playwright")
        ]

        for directory in ["antigravity", "antigravity-cli"] {
            let path = ".gemini/\(directory)"
            roots += [
                Source(.antigravity, "Agent logs", "\(path)/log", .log),
                Source(.antigravity, "Crash reports", "\(path)/crashes"),
                Source(.antigravity, "Conversations", "\(path)/conversations"),
                Source(.antigravity, "Agent cache", "\(path)/cache"),
                Source(.antigravity, "Artifacts", "\(path)/brain")
            ]
        }

        let desktopApps: [(Agent, String)] = [
            (.codex, "Codex"), (.hermes, "Hermes"), (.claude, "Claude"),
            (.cursor, "Cursor"), (.windsurf, "Windsurf"), (.kiro, "Kiro"),
            (.antigravity, "Antigravity"), (.droid, "Factory"), (.openCode, "OpenCode")
        ]
        for (agent, name) in desktopApps {
            let support = "Library/Application Support/\(name)"
            roots.append(Source(agent, "Browser cache", "Library/Caches/\(name)", .browser))
            for folder in ["Cache", "Code Cache", "GPUCache", "DawnWebGPUCache", "CachedData"] {
                let rule: Rule = ["Cache", "Code Cache"].contains(folder) ? .browser : .inventory
                roots.append(Source(agent, folder, "\(support)/\(folder)", rule))
            }
            roots.append(Source(agent, "App logs", "\(support)/logs", .log))
        }

        // Include sidecars in the inventory. No database or index is a cleanup target.
        let stores: [(Agent, String)] = [
            (.codex, ".codex/state_5.sqlite"), (.codex, ".codex/thread_history_1.sqlite"),
            (.codex, ".codex/logs_2.sqlite"), (.codex, ".codex/turn_metadata_1.sqlite"),
            (.hermes, ".hermes/state.db"), (.hermes, ".hermes/response_store.db"),
            (.openCode, ".local/share/opencode/opencode.db")
        ]
        for (agent, file) in stores {
            for suffix in ["", "-shm", "-wal"] {
                roots.append(Source(agent, "Database", file + suffix))
            }
        }
        return roots
    }()

    static let byRoot = Dictionary(uniqueKeysWithValues: sources.map { ($0.root, $0) })
}

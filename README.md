<p align="center">
  <img src="docs/icon.png" width="88" height="88" alt="">
</p>

<h1 align="center">AgentSweep</h1>

<p align="center">
  Track AI agent storage from the macOS menu bar.<br>
  Review old caches and check which development files you can rebuild.
</p>

<p align="center">
  <strong><a href="https://github.com/tillstriegel/agentsweep/releases/latest/download/AgentSweep-macOS.zip">Download for Apple silicon</a></strong>
  &nbsp;&nbsp; <a href="https://agentsweep.dev/">Take&nbsp;a&nbsp;tour</a>
  &nbsp;&nbsp; <a href="https://github.com/tillstriegel/agentsweep/releases/latest">Release&nbsp;notes</a>
  &nbsp;&nbsp; <a href="docs/guide.md">User&nbsp;guide</a>
  &nbsp;&nbsp; <a href="#build-from-source">Build&nbsp;from&nbsp;source</a>
</p>

<p align="center">
  <img src="docs/screenshots/light-overview.png" width="356" alt="Agents tab with disk usage by tool, older caches and locked chat history">
  &nbsp;
  <img src="docs/screenshots/dark-development-home.png" width="356" alt="Development tab with measured storage by type and the Review cleanup button">
</p>

<p align="center"><em>Agents and Development with sample data. Screenshots show this source version. See the release notes for changes in the download.</em></p>

## Find what grew

Click the broom in your menu bar to see the largest sources first. Select a folder to reveal it in Finder. Open **Storage activity** and select an agent to see whether its caches, logs and chats, or view-only files grew.

| View | What you can inspect |
| --- | --- |
| **Agents** | Codex, Claude Code, Hermes, Gemini, Cursor, ChatGPT, Copilot and [other supported tools](Sources/Core/Catalog.swift) |
| **Development** | `node_modules`, Python virtual environments and bytecode, `.next`, `dist`, Swift, Xcode, Rust and Gradle builds |
| **Shared caches** | npm, pnpm, pip, uv, Cargo, Gradle, Playwright browser installs and local Docker Desktop build records |

The totals include protected files. Some locations appear in both tabs. Use **Development → Scan folders** to add projects or [skip a private folder](docs/guide.md#skip-a-project-or-cache).

## Choose what goes

**Scans never start a cleanup.** AgentSweep selects recognized agent caches older than seven days by default. Inspect individual files or change the age before you confirm.

- **Logs and chats stay locked.** Each review requires a fresh opt-in, an explicit selection and a separate confirmation. The minimum age is 30 days.
- **Select Review cleanup in Development** to check all types together. The selection starts empty. Open a row to filter by path and pick individual files. **Select files only** leaves whole folders out. You can pause and resume checks without losing your choices.
- **Open Kept on disk** to see why a location did not qualify. If nothing qualifies, the reasons appear automatically.
- **A second build is optional for some files.** AgentSweep checks Python bytecode against source, Swift module caches against installed SDK files and webpack caches against project inputs. It can verify a complete npm install against local package archives. Other whole folders still need a matching copy.
- **Review before moving files to Trash.** AgentSweep checks the selection again before moving it and never empties Trash. Pruning with Docker, uv or pnpm bypasses Trash and requires separate approval.

<p align="center">
  <img src="docs/screenshots/light-review.png" width="356" alt="Cleanup review with recognized caches selected and Include logs and chats switched off">
  &nbsp;
  <img src="docs/screenshots/dark-development-review.png" width="356" alt="Development cleanup with bytecode, Swift modules and webpack cache selected, and a whole dependency folder left unchecked">
</p>

[See the verification rules for each file type](docs/guide.md#what-qualifies) · [View activity and batch review screenshots](docs/guide.md)

## Install

1. [Download AgentSweep](https://github.com/tillstriegel/agentsweep/releases/latest/download/AgentSweep-macOS.zip) for **Apple silicon running macOS 14 or later**.
2. Unzip the download, move `AgentSweep.app` to Applications and open it.
3. Follow the short setup tour, or skip it to start your first scan. No Accessibility or Full Disk Access is needed. Click the broom in the menu bar to reopen the panel.

The Mac download is signed with Till Striegel’s Developer ID and notarized by Apple. The [release notes](https://github.com/tillstriegel/agentsweep/releases/latest) explain how to check the ZIP’s SHA-256 checksum. You can also [build the app yourself](#build-from-source).

## Privacy

AgentSweep runs locally. The agent scan reads file names and metadata. It does not read conversation contents. Development verification reads relevant source files, manifests and cached output. Settings, added and skipped folders, and up to 30 days of size totals stay on your Mac. No account is required.

## Build from source

Use Swift 6 and the macOS SDK from Xcode or Apple's Command Line Tools. The release build verifies and bundles the pinned Sparkle updater.

```sh
git clone https://github.com/tillstriegel/agentsweep.git
cd agentsweep
./build.sh test
./build.sh release
```

The build produces `dist/AgentSweep.app` and a ZIP for your Mac’s architecture. If a previous build exists, the script prints a new output path. The [test and preview commands](docs/guide.md#build-and-test) use simulated cleanup actions.

## Updates

In AgentSweep 1.2.0 or later, right-click the broom in the menu bar and choose **Check for Updates…**. If you have an older version, install the current ZIP once. Automatic checks are optional. You decide when to install an update. AgentSweep verifies signatures on both the update feed and the download. See [the maintainer release procedure](docs/updates.md).

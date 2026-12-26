# AgentSweep guide

[Download for Apple silicon](https://github.com/tillstriegel/agentsweep/releases/download/v1.1/AgentSweep-macOS.zip) · [Build from source](../README.md#build-from-source) · [Development checks](#what-qualifies)

Open AgentSweep on macOS 14 or later. It checks known agent folders at launch and then every hour by default. Development scans start separately. No scan starts a cleanup.

Click the broom icon to open the panel. If the menu bar has no room for the icon, open the app again in Finder. The panel can also appear in the upper-right corner of the screen.

- **Storage activity** compares the last two complete scans and shows up to 30 days of size totals by source.
- **Scan now** refreshes the inventory. You can start reviewing older files while AgentSweep measures larger folders.
- **Settings** lets you change the scan interval, the minimum cache age and the size shown in the menu bar. You can also quit the app here.
- Select a source to inspect its folders. The folder buttons reveal items in Finder.

<p align="center">
  <img src="screenshots/light-activity.png" width="356" alt="Storage activity showing a 30-day view and change by source">
  &nbsp;
  <img src="screenshots/dark-batch.png" width="356" alt="Two of four verified Python bytecode folders selected for review">
</p>

_Sample data. The activity chart tracks agent storage. The file selection shows a separate development review._

## Review agent storage

1. Close the agents that use the files you want to move.
2. Select **Review cleanup** for all sources or open one source and select **Review**. The default selection contains recognized cache files older than seven days.
3. Select a row to inspect files, filter paths or change individual selections. Each file shows its modification time and size on disk.
4. To review old logs or transcripts, turn on **Include logs & chats**. This only unlocks the choices. Select the groups or files yourself. Logs and chats must be older than 30 days or the selected age, whichever is longer.
5. Select **Continue** to check the totals. A selection that includes logs or chats needs a separate acknowledgment. Select **Move to Trash** to confirm.

Closing a review or changing its age locks history again. Changing the age does not add new selections. If you stop a cleanup, files already moved remain in Trash.

**Files in Trash still use disk space.** Check them in Finder before you empty Trash. AgentSweep never empties Trash. Moving transcripts can prevent you from resuming sessions. Separate databases, synchronized history and copies can remain.

## Review development storage

1. Open **Development**. The first scan checks [common project and tool folders](../Sources/Development/Development.swift) in your home folder. You can close the panel during measurement. Select **Scan folders** to add a local project directory or enable **Repeat with agent scans**. Removing a location from the list only changes the scan settings.
2. Select a type and search by project or path. The sizes include protected files. Some agent locations also appear here, so the two tabs can overlap. **Ready to check** hides locations that already failed a basic check.
3. Close the tools that use the selected output. Open the location and run its verification. You can reveal the location in Finder. A lock explains why an item stays protected.
4. For installed dependencies and build output, select **Find matching rebuilds** for a list or **Check for a local match** for one location. AgentSweep checks up to 12 other locations per item. You can also choose the corresponding output directory from a separate clean build of the same project. For example, choose the second project's `node_modules` folder. Keep the matching copy until you have checked the rebuilt project.
5. For Python bytecode and Swift compiler modules, **Verify matching folders** checks the current list. You can stop early, inspect the verified file names and select folders. The selection starts empty. Only verified files inside the selected folders are included.
6. Review the recovery inputs and exact target. Acknowledge the selection and confirm. AgentSweep repeats the checks. Changed, missing or unverifiable data stays in place.

### What qualifies

| Type | Required evidence |
| --- | --- |
| Node dependencies | A package manifest, a supported npm, pnpm or Yarn lockfile, and a matching installation tree |
| Python environments | A recognized virtual environment with an executable interpreter, pinned requirements or a supported lockfile, and matching installed files. The check accounts for the install path in known launchers and activation scripts. |
| Next.js, dist, Rust, Swift and Gradle builds | A recognized build recipe, matching relevant source files and manifests, and an independent matching output tree. Swift compiler caches can also qualify individually. |
| Python bytecode | Timestamp-based CPython 3.9 through 3.14 files with matching source metadata. An installed interpreter must reproduce the bytecode in memory. The isolated compiler cannot write files or use the network. It never runs project code or loads the cached code. See [Python bytecode formats](https://peps.python.org/pep-0552/). |
| Xcode DerivedData and Swift module caches | Older compiler files in known module cache paths with a recognized format and corresponding installed Apple SDK input. Archives, source checkouts and other DerivedData stay protected. |
| npm, pip, Cargo and Gradle caches | Supported download or build entries with matching content in another local cache. npm content must also match its SHA-512 key. Cargo checkouts and indexes stay protected. |
| Playwright | A completed, inactive browser or FFmpeg revision with a matching independent installation. Browser profiles and service data are excluded. |
| uv and pnpm | An inactive store in a supported layout with a matching separate copy. The installed manager must resolve the reviewed store. Only the manager can prune it. |
| Docker Desktop | A single unused, immutable, private build record for a pulled base layer with the same image digest available locally. Other build steps, cache mounts, images, volumes and containers are excluded. |

**Most actions move files or a verified project folder to Trash.** The app never empties Trash. Three actions bypass Trash and require a separate permanent-removal acknowledgment.

- [uv](https://docs.astral.sh/uv/concepts/cache/) and [pnpm](https://pnpm.io/cli/store) decide which unused entries to prune. Their network access is disabled and writes are restricted to the verified store. The app declines the operation if it cannot apply the restrictions. The full store size is not a prediction of savings.
- Docker uses the local Docker Desktop socket and default builder. AgentSweep does not start Docker. A [Buildx preview](https://docs.docker.com/reference/cli/docker/buildx/du/) with the [prune filters](https://docs.docker.com/reference/cli/docker/buildx/prune/) must return exactly the reviewed record. The app checks the result afterward. It never requests a general system or builder cleanup.

### Development limits

The project search is limited to 16 directory levels. It skips unrelated hidden directories, external volumes, offline files and links to other folders. A linked or shared file can prevent verification of a whole folder. Git projects require ignored output with no tracked files. Missing tools, unsupported locks, modified dependencies, nondeterministic builds and files that cannot be read can prevent verification. The checker does not run build scripts or install packages.

A local match provides a recovery copy. AgentSweep cannot establish how that copy was made or guarantee future access to a registry. Use a trustworthy, independently built copy. The app checks the items again before acting, but another running program can still modify files. Keep the affected tools closed and verify your work before emptying Trash.

## Agent scan coverage and limits

The app checks [known locations](../Sources/Core/Catalog.swift) under the current user's local home folder. The Agents tab uses file system metadata. It does not read conversations. The Development tab reads selected build inputs and cache contents during verification. Checks run locally. No account or administrator access is required.

| Category | Examples | Cleanup policy |
| --- | --- | --- |
| Caches | Chromium disk cache entries in supported desktop apps, Codex tool catalogs, Hermes web cache and the Claude changelog | Recognized older files can be selected by default |
| Logs and chats | Agent logs, Codex rollouts and archives, [Claude Code transcripts](https://code.claude.com/docs/en/claude-directory), [Gemini CLI sessions](https://geminicli.com/docs/cli/session-management/), Pi, Droid and OpenClaw sessions | Locked for each review, with a separate confirmation |
| View only | Databases and shared history files, worktrees, package stores, installations, backups, generated output, local models, Playwright and unknown files | Inspect the location in Finder or manage it in the source app |

Coverage varies by app version. A folder called `cache` or `tmp` can contain valuable data. Only specific [file formats and paths](../Sources/Core/Rules.swift) qualify. Files on other volumes, symbolic links and offline placeholders are skipped. The scanner counts hard-linked data once and does not offer it for cleanup. A partial scan identifies locations that could not be fully measured.

The displayed sizes use allocated file blocks. Shared APFS blocks can make a sum larger than the space that would be recovered. The app keeps settings and the last complete measurement per day in local preferences. An agent measurement contains the date and byte totals by source, with no file names. Review selections and history consent are never saved. Extra development scan roots are saved as local preferences.

Immediately before each agent file move, the app checks the built-in rule, age, ownership, file identity, size and timestamps. It rejects links and skips changed or unavailable files. It uses [Apple's Trash API](https://developer.apple.com/documentation/foundation/filemanager/trashitem%28at%3Aresultingitemurl%3A%29) on individual files, never a recursive removal command. A failed move is reported. The checks do not stop another app from writing to a file, so keep the affected agents closed during cleanup.

## Build and test

Use a Mac with Swift 6 and the macOS SDK. The project was built with Swift 6.3.2 and Apple's Command Line Tools. No third-party packages are needed.

```sh
./build.sh test
./build.sh scan --verify
./build.sh dev-scan --verify
./build.sh compiler-test
./build.sh preview
./build.sh screenshots
./build.sh menu-test
./build.sh release dist/v1.1
```

- `test` uses synthetic data and fresh, small file fixtures under `.build/TestHomes`. It leaves the fixtures in place.
- `scan --verify` reports local aggregate sizes and rechecks eligible cache metadata. It prints no file names. Omit `--verify` to skip the second pass.
- `dev-scan` measures project folders and tool caches without querying Docker. Add `--verify` to check up to ten locations per supported compiler cache type and query the local uv and pnpm store paths with writes and network access disabled. It reports aggregate results only.
- `compiler-test` checks a valid and a damaged Python cache file with Apple's Python 3.9 if available. It uses a fresh, isolated fixture and requires permission to run the macOS compiler sandbox.
- `preview` renders light and dark screenshots with synthetic data in `.build/Previews`.
- `screenshots` renders the six documentation panels in `.build/Screenshots`. Pass a folder as the second argument to choose a different destination.
- `menu-test` briefly opens the status item and panels, tests the history and development gates, and simulates individual and batch confirmation. It requires a graphical session.
- `release` builds the app and ZIP for the Mac's architecture in `dist`. If files already exist, it uses a new subfolder. It does not install or open the app.

Only the release target links the real Trash and prune adapters. Tests and previews simulate all cleanup. The diagnostics have no live cleanup adapter.

# AgentSweep guide

[Download for Apple silicon](https://github.com/tillstriegel/agentsweep/releases/latest/download/AgentSweep-macOS.zip) · [Build from source](../README.md#build-from-source) · [Development checks](#what-qualifies)

Open AgentSweep on macOS 14 or later. On first launch, try the sample tour or skip it to start your first scan. AgentSweep checks known agent folders at launch and then every hour by default. Development scans start separately. No scan starts a cleanup. AgentSweep does not need Accessibility or Full Disk Access.

Click the broom icon to open the panel. If the menu bar has no room for the icon, open the app again in Finder. The panel can also appear in the upper-right corner of the screen.

- **Storage activity** compares the last two complete scans or up to 30 days of daily totals. Select a current source to see which folders use space. When both readings have a breakdown, the changes under **Caches**, **Logs & chats** and **View only** show what grew. Older releases saved only the combined size for each source.
- **Scan now** (⌘R) refreshes the inventory. You can start reviewing older files while AgentSweep measures larger folders. Use **Stop agent scan** (⌘.) from Agents or Storage activity to keep the previous results. Stopped scans never enter the activity chart.
- **Settings** lets you change the scan interval, the minimum cache age and the size shown in the menu bar. Choose **Replay setup tour** under **How cleanup works** or check the installed version at the bottom. Choose **Check for Updates…** here or right-click the broom in the menu bar.
- Select a source to inspect its folders. The folder buttons reveal items in Finder.

<p align="center">
  <img src="screenshots/light-activity.png" width="356" alt="Storage activity showing a 30-day view and change by source">
  &nbsp;
  <img src="screenshots/dark-development-review.png" width="356" alt="A review with bytecode, Swift modules and webpack cache selected, and seven other locations kept on disk">
</p>

_Sample data. The activity chart tracks agent storage. The file selection shows a separate development review._

## Review agent storage

1. Close the agents that use the files you want to move.
2. Select **Review cleanup** for all sources or open one source and select **Review**. The default selection contains recognized cache files older than seven days.
3. Select a row to inspect files, filter paths or change individual selections. Each file shows its modification time and size on disk.
4. To review old logs or transcripts, turn on **Include logs & chats**. This only unlocks the choices. Select the groups or files yourself. Logs and chats must be older than 30 days or the selected age, whichever is longer. Choose **Lock history** to clear just the logs and chats from your selection.
5. Select **Continue** to check the totals. A selection that includes logs or chats needs a separate acknowledgment. Select **Move to Trash** to confirm.

Closing a review or changing its age locks history again. Changing the age does not add new selections. If you stop a cleanup, files already moved remain in Trash.

**Files in Trash still use disk space.** Check them in Finder before you empty Trash. AgentSweep never empties Trash. Moving transcripts can prevent you from resuming sessions. Separate databases, synchronized history and copies can remain.

## Review development storage

1. Open **Development**. The first scan checks [common project and tool folders](../Sources/Development/Development.swift) in your home folder. You can close the panel during measurement. Select **Scan folders** to add a local project directory or enable **Repeat with agent scans**. Removing a location from the list only changes the scan settings.
2. Select **Review cleanup** at the bottom to check all types. If the scan is still running, choose **Review cleanup after scan**. To limit the review, open one type and filter by project or path. The dashboard measures all files, including protected files. Some locations appear in both tabs.
3. Inspect and select verified locations as results appear. **Select all** includes only the results already verified. Choose **Pause** or **Continue** to pause the remaining checks. On the review screen, **Resume checks** keeps your choices and checks the remaining locations. Closing the panel clears your selection. A read-only check can finish in the background.
4. Open a row to inspect a whole folder or choose individual files. For a folder, use **Add to selection**. For files, filter by name or path, check the files you want, then choose **Apply selection**. **Select shown** changes only the visible results. The back arrow discards unsaved choices.
5. Open **Kept on disk** for the reasons other locations did not qualify. If no items qualify, the reasons appear automatically. You can change the minimum age and choose **Check again**, or choose **Review all types** from an empty category.
6. Close the affected tools. Choose **Continue** and check the paths and amount. **Cancel** clears your approval and lets you edit the selection. To proceed, acknowledge the selection and select **Move to Trash**. AgentSweep repeats the checks and skips changed items. **Stop cleanup** leaves anything already moved in Trash.
7. Check the result for moved, changed, failed and unchecked files. **Show Trash** opens Finder so you can move files back. Choose **Done** to return without another Development scan, or **Scan again** for new measurements.

If a protected folder has no matching copy, choose **Review all types** to check other locations. If you opened the folder from an existing review, **Back to review** keeps your choices. A recovery copy stays protected during that review.

Some folders still require a matching local copy. AgentSweep checks up to 12 possible matches per location. You can also open a location and select **Choose a separate rebuild…**. Choose the corresponding output directory from an independent clean build, such as a second project's `node_modules`. Keep that copy until you have checked your rebuilt project.

**Select files only** leaves whole folders out of the selection. It keeps any file selections you narrowed and adds the other verified files. **Select all** includes whole folders and all verified files. The panel shows how many whole folders are selected before you confirm. When you select part of a location, open **Selected files** at confirmation to check the exact paths.

When checking one location on its own, use **Choose from** to pick files, then **Review selected files** to confirm the amount. AgentSweep checks the original evidence for the entire location again. If it has changed, the app skips the location.

### Partial development scans

Select **Partial scan** to see which folders AgentSweep could not check. If nothing was found, choose **Review partial scan**. The list shows up to 20 paths and explains the issue for each. The app keeps this list in memory. Measured items remain available for review.

If a project moved, use **Scan folders** to remove the old entry and add its new location. If access changed, restore it and choose **Scan again**. A failed scan clears old results.

### Skip a project or cache

Open **Development → Scan folders → Skip folder…** and choose a local folder under your home folder. AgentSweep saves the path on your Mac. Go back to scan with the new list. The folder and its contents cannot qualify for Development cleanup or serve as a recovery copy. If you skip a folder inside a dependency tree or shared cache, AgentSweep skips that entire tree or cache.

Use the return arrow next to an entry to include it again. Adding and removing entries changes only the Development scan settings. The Agents tab still measures its own known paths.

### What qualifies

| Type | Required evidence |
| --- | --- |
| Node dependencies | For a supported npm install, the project and installed lockfiles must agree. Each package needs a local archive with the expected SHA-512 digest. The installed files and executable links must match. Keep the npm cache and lockfile for reinstallation. Other npm, pnpm or Yarn installations require a separate matching tree and a supported lockfile. |
| Python environments | Reproducible bytecode in `site-packages` can qualify on its own. Moving the whole environment requires an executable interpreter, pinned requirements or a supported lockfile, and matching installed files from a separate build. |
| webpack caches | Older packs in known Next.js and Node cache locations with a recognized format, build command, source files and lockfile. Fetch responses and other application data stay in place. |
| Next.js, dist, Rust, Swift and Gradle builds | Whole build folders require a recognized build recipe, matching source files and manifests, and an independent matching output tree. |
| Python bytecode | CPython 3.9 through 3.14 files with a matching source timestamp and size or a matching [source hash](https://peps.python.org/pep-0552/). AgentSweep verifies the hash even for caches marked unchecked. An installed interpreter must also reproduce the bytecode in memory. The isolated compiler cannot write files or use the network. It never runs project code or loads the cached code. |
| Xcode DerivedData and Swift module caches | Older compiler files in known module cache paths with a recognized format and corresponding installed Apple SDK input. Archives, source checkouts and other DerivedData stay protected. |
| npm, pip, Cargo and Gradle caches | Supported download or build entries with matching content in another local cache. npm content must also match its SHA-512 key. Cargo checkouts and indexes stay protected. |
| Playwright | A completed, inactive browser or FFmpeg revision with a matching independent installation. Browser profiles and service data are excluded. |
| uv and pnpm | An inactive store in a supported layout with a matching separate copy. The installed manager must resolve the reviewed store. Only the manager can prune it. |
| Docker Desktop | A single unused, immutable, private build record for a pulled base layer with the same image digest available locally. Other build steps, cache mounts, images, volumes and containers are excluded. |

**Most actions move files or a verified project folder to Trash.** The app never empties Trash. Three actions bypass Trash and require a separate permanent-removal acknowledgment.

- [uv](https://docs.astral.sh/uv/concepts/cache/) and [pnpm](https://pnpm.io/cli/store) decide which unused entries to prune. Their network access is disabled and writes are restricted to the verified store. The app declines the operation if it cannot apply the restrictions. The full store size is not a prediction of savings.
- Docker uses the local Docker Desktop socket and default builder. AgentSweep does not start Docker. A [Buildx preview](https://docs.docker.com/reference/cli/docker/buildx/du/) with the [prune filters](https://docs.docker.com/reference/cli/docker/buildx/prune/) must return exactly the reviewed record. The app checks the result afterward. It never requests a general system or builder cleanup.

### Development limits

The project search is limited to 16 directory levels. It skips unrelated hidden directories, app bundles, external volumes, offline files and links to other folders. It skips folders named `sessions`, `chats`, `logs` or `backups` regardless of capitalization. These limits also apply when you add a project folder.

A linked or shared file can prevent verification of a whole folder. Git projects require ignored output with no tracked files. Missing tools, unsupported locks, modified dependencies, nondeterministic builds and files that cannot be read can prevent verification. The checker does not run build scripts or install packages.

A local match provides a recovery copy. AgentSweep cannot establish how that copy was made or guarantee future access to a registry. Use a trustworthy, independently built copy. The app checks the items again before acting, but another running program can still modify files. Keep the affected tools closed and verify your work before emptying Trash.

## Agent scan coverage and limits

The app checks [known locations](../Sources/Core/Catalog.swift) under the current user's local home folder. The Agents tab uses file system metadata. It does not read conversations. The Development tab reads selected build inputs and cache contents during verification. Checks run locally. No account or administrator access is required.

| Category | Examples | Cleanup policy |
| --- | --- | --- |
| Caches | Chromium disk cache entries in supported desktop apps, Codex tool catalogs, Hermes web cache and the Claude changelog | Recognized older files can be selected by default |
| Logs and chats | Agent logs, Codex rollouts and archives, [Claude Code transcripts](https://code.claude.com/docs/en/claude-directory), [Gemini CLI sessions](https://geminicli.com/docs/cli/session-management/), Pi, Droid and OpenClaw sessions | Locked for each review, with a separate confirmation |
| View only | Databases and shared history files, worktrees, package stores, installations, backups, generated output, local models, Playwright and unknown files | Inspect the location in Finder or manage it in the source app |

Coverage varies by app version. A folder called `cache` or `tmp` can contain valuable data. Only specific [file formats and paths](../Sources/Core/Rules.swift) qualify. Files on other volumes, symbolic links and offline placeholders are skipped. The scanner counts hard-linked data once and does not offer it for cleanup. A partial scan identifies locations that could not be fully measured. If a location was temporarily unavailable, make it available in Finder and select **Scan again**. You can also leave private locations unmeasured.

The displayed sizes use allocated file blocks. Shared APFS blocks can make a sum larger than the space that would be recovered. The app keeps settings and the last complete measurement per day in local preferences. An agent measurement contains the date and byte totals by source, with no file names. Review selections and history consent are never saved. Extra development scan roots are saved as local preferences.

Immediately before each agent file move, the app checks the built-in rule, age, ownership, file identity, size and timestamps. It rejects links and skips changed or unavailable files. It uses [Apple's Trash API](https://developer.apple.com/documentation/foundation/filemanager/trashitem%28at%3Aresultingitemurl%3A%29) on individual files, never a recursive removal command. A failed move is reported. The checks do not stop another app from writing to a file, so keep the affected agents closed during cleanup.

## Build and test

Use a Mac with Swift 6 and the macOS SDK. The release build downloads and verifies Sparkle if the pinned archive is not available locally.

```sh
./build.sh test
./build.sh scan --verify
./build.sh dev-scan --verify
./build.sh dev-scan --review
./build.sh compiler-test
./build.sh preview
./build.sh screenshots
./build.sh menu-test
./build.sh release
```

- `test` uses synthetic data and compiles a sample CryptoKit module from the installed macOS SDK. It leaves the test files under `.build/TestHomes` in place.
- `scan --verify` reports local aggregate sizes and rechecks eligible cache metadata. It prints no file names. Omit `--verify` to skip the second pass.
- `dev-scan` measures project folders and tool caches without querying Docker. Add `--verify` to check up to ten locations per supported compiler cache type and query the local uv and pnpm store paths with writes and network access disabled. It reports aggregate results only.
- `dev-scan --review` checks all discovered locations without moving files, pruning stores or starting Docker. It reports timings, verified amounts and reasons for exclusions without printing project paths.
- `compiler-test` checks valid and damaged Python cache files, a virtual environment and a changed source with Apple's Python 3.9 if available. It uses fresh fixtures and requires permission to run the macOS compiler sandbox.
- `preview` renders light and dark screenshots with synthetic data in `.build/Previews`.
- `screenshots` renders the six documentation panels in `.build/Screenshots`. Pass a folder as the second argument to choose a different destination.
- `menu-test` briefly opens the status item and panels, tests the history and development gates, and simulates individual and batch confirmation. It requires a graphical session.
- `release` builds the app and ZIP for the Mac's architecture in `dist`. If files already exist, it uses a new subfolder. It does not install or open the app.

Only the release target links the real Trash and prune adapters. Tests and previews simulate all cleanup. The diagnostics have no live cleanup adapter.

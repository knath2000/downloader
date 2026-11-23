# Session 2026-11-20 — yt-dlp progress stream fix (agent)

## Summary

PornHub (and other yt-dlp-backed) downloads showed only **"Materializing media"** with no
percentage in the active downloads pane for the whole download. Root cause: the Lustre Agent
(`pmvhavencli`) parsed yt-dlp progress from **stderr**, but yt-dlp writes progress to **stdout**.
Fixed in the agent, rebuilt, and redeployed.

## Why it happened

`StreamingProcessRunner.run` read progress from stderr and diagnostics from stdout:

```swift
readStdout(...)                        // retained raw bytes only
readStderr(..., channel: channel, ...) // parsed progress lines
```

yt-dlp writes its progress — including the `--progress-template` output the agent uses — to
**stdout**:

- Source: `yt_dlp/downloader/common.py` → `BreaklineStatusPrinter(self.ydl._out_files.out, ...)` /
  `MultilinePrinter(self.ydl._out_files.out, ...)`, and `_out_files.out` is stdout.
- Empirical: running the agent's exact command with `1>out.txt 2>err.txt` produced 90–104
  `LUSTRE_PROGRESS:v1…` lines in **out.txt** and 0 in err.txt. The default `[download]` progress
  bar is also on stdout.

So the Agent never received any yt-dlp progress samples, `updateProgress` was never called during
materialization, the job's `phaseBytes`/`phaseProgress` stayed nil, and the app projected the
materializing phase as `.processing` at 0%.

The agent's existing tests wrote progress to stderr (`>&2`), so they passed against the buggy
implementation and never caught this.

## Fix (agent: `pmvhavencli`)

`Sources/LustreAgent/StreamingProcessRunner.swift`:

- `readStdout` now takes the progress channel and parses `LUSTRE_PROGRESS:v1` lines from stdout
  (in addition to stderr), while still retaining the raw stdout bytes verbatim for `--dump-json`
  metadata callers.
- Lines longer than the progress cap (e.g. the metadata JSON) reset the line decoder instead of
  failing the stream, so metadata extraction is unaffected.
- A dropped progress sample (channel capacity) never fails the underlying download.

## Tests (agent)

`Tests/LustreCoreTests/StreamingProcessRunnerTests.swift`:

- `testParsesProgressFromStdoutLikeYtDlp` — progress on stdout is delivered; raw stdout is retained
  verbatim; stderr diagnostics are unaffected.
- `testLongStdoutLineDoesNotFailAndIsRetained` — a 4096-byte single stdout line (metadata shape)
  neither fails the stream nor truncates the retained output.

`DEVELOPER_DIR=/Volumes/SSK/Xcode.app/Contents/Developer swift test --filter StreamingProcessRunnerTests`
→ **10 tests, 0 failures**.

## Verification

After rebuilding and redeploying, the live agent reported byte progress for the materializing
PornHub jobs, e.g.:

```
pornhub  materializing  58719232/1021326371 (5.7%)  Materializing media.
pornhub  materializing  16776192/772961099  (2.2%)  Materializing media.
```

## Deployment (local test build)

1. `swift build -c release` in `pmvhavencli`.
2. Copy `lustre-agent`, `lustre-browser-bridge`, `lustre-auth-helper`,
   `LustreAgent_LustreAgent.bundle` into
   `/tmp/lustrestudio-test-build/Build/Products/Debug/LustreStudio.app/Contents/Resources/LustreAgentRuntime`.
3. `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.pmvdl.lustre-agent.plist`,
   `rm -rf ~/Library/Application\ Support/LustreStudioAgent/Runtime/17`, then relaunch the app so it
   reinstalls the runtime and bootstraps the agent.

## Follow-up

`LUSTRECLI_REVISION` is still pinned to `1d277579bb1e58e9ef1bf082aa3e987b3b40aec0` (2026-08-22),
which predates this fix. For a real release: commit the agent change, bump `LUSTRECLI_REVISION` to
the new commit, and rebuild the DMG via `scripts/build-dmg.sh`.

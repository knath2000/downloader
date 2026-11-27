# Session 2026-11-27 — Direct media links, live Agent progress, and runtime activation

## Summary

Two user-visible failures were diagnosed and fixed, and one deployment trap was found while
shipping the fix.

1. **`Extraction failed: yt-dlp exited with code 1 … Unable to download webpage: HTTP Error 404`**
   when pasting a bare signed CDN media URL into Home. App-side bug; fixed in this repository.
2. **Downloads showed no percentage or ETA** in the active-downloads pane. Agent-side bug; fixed
   in `pmvhavencli` (`1847bbc`) and pinned from here.
3. **Runtime activation trap**: the Agent runtime is keyed by `CFBundleVersion`, so quitting and
   relaunching the app does *not* pick up a changed runtime binary. Documented below because it
   silently masks Agent fixes.

Verification was end-to-end against the live Agent, not inferred from source.

---

## Part 1 — Bare direct media links were routed to yt-dlp

### Symptom

```
Extraction failed: yt-dlp exited with code 1 after 1s.
Path: /opt/homebrew/Cellar/yt-dlp/2026.11.23/libexec/bin/yt-dlp.
stderr: ERROR: [generic] 1080P_4000K_454453191.mp4?validfrom=…&validto=…&hash=…:
Unable to download webpage: HTTP Error 404: Not Found
```

The queue row was an `itemKind: .extraction` failure whose display title was derived from the
file name (`1080P 4000K 454453191.Mp4`) — confirming a raw media URL had been submitted rather
than a page URL.

### Why it happened

The extractor chain had no handler for a bare media file. `ScraperEngine` fell through to
`YtDlpExtractor`, the intentional broad catch-all, whose `supports(_:)` only excluded native page
extractors and raw `.m3u8`. yt-dlp was therefore pointed at an **MP4 file** and asked to treat it
as a **webpage**, which is exactly what `[generic] … Unable to download webpage` reports.

A second, independent problem sat behind it: the CDN requires browser-shaped headers.

### Header evidence (live `ev.phncdn.com` URL)

| Request | Result |
|---|---|
| Bare URL (what reached yt-dlp) | `410 Gone` |
| `Referer: https://www.pornhub.com/` only | `410 Gone` |
| `Referer` + browser `User-Agent` | **`206 Partial Content`** |

So even if extraction had succeeded, the download would still have failed without both headers.

### Changes

- **New `PMVDL/PMVDL/Extractors/DirectMediaExtractor.swift`** — recognises standalone media files
  (`.mp4`, `.m4v`, `.mov`, `.webm`, `.mkv`), returns a single `.direct` quality, and attaches a
  per-host `Referer` (`phncdn` → `pornhub.com`, plus `hqporner`, `eporner`, `pmvhaven`,
  `allpornstream`) with the app's Chrome `User-Agent`. Also derives a useful label (`1080p MP4`)
  and title from the filename instead of leaving a raw signed URL as the display name.
- **`ScraperEngine.swift`** — registered before `YtDlpExtractor`.
- **`Extractors/YtDlpExtractor.swift`** — `supports(_:)` now explicitly excludes direct media, so
  the catch-all can never swallow a file link again.
- **`AgentIntegration.swift`** — added `LustreAgentAssistedResolution.directLink(…)`, which hands a
  direct-link job's URL and headers to the Agent verbatim. It returns `nil` for page-based jobs so
  provider resolution is unchanged.
- **`Downloads/DownloadJobs.swift`** — `enqueueAgent` falls back to `directLink` when `loopback`
  yields nothing.

### Verification

- `DirectMediaExtractorTests` (new, 6 tests): media detection, extractor routing, header
  attachment, page URLs untouched, `directLink` scope, and an end-to-end `DownloadResolver` run
  asserting the URL classifies as `.direct` rather than `.ytDlp`.
- Live Agent job using the direct-link assisted resolution completed:
  **754,927,614 bytes**, byte-identical to the previously working PornHub job size.
- Note: signed CDN URLs are **IP-bound and expire in roughly two hours**. The URL from the
  original failure was already dead by the time it was investigated, so previously failed rows
  must be re-added with a fresh link rather than retried.

---

## Part 2 — No percentage or ETA in the downloads pane (Agent bug)

### Diagnosis method

The decisive step was to read the Agent's own job record instead of the UI. For the running job:

```
status = running   phase = materializing
progress = None    phaseProgress = None
downloadedBytes = 0        phaseBytes = 0
totalBytes = None          phaseTotalBytes = None
bytesPerSecond = None      phaseETASeconds = None
```

while the destination directory held actively growing `.lustre-pornhub-*/lustre-pornhub.mp4.part`
files. The app's persisted `downloadQueue` mirrored the Agent exactly (`progress: 0`,
`bytesDownloaded: 0`, `totalBytes: nil`, `bytesPerSecond: nil`), so the frontend was rendering
precisely what it received.

### The frontend was correct

- `DownloadQueue.projectAgentJob` maps `phaseProgress/progress` → `progress * 100` and builds
  `DownloadTransferMetrics(bytesDownloaded:totalBytes:bytesPerSecond:)`.
- `DownloadQueueView` shows `"ETA … left"` per row, falling back to the percentage.
- `HomeCompactQueueRows` always shows the percentage; the Home header shows an aggregate
  `Total ETA`.
- ETA is computed client-side in `DownloadStatusFormatting.remainingSeconds(for:)` from
  `bytesPerSecond` and remaining bytes, so it needs no Agent-side ETA field.

Nothing needed changing here.

### Root cause (Agent)

`StreamingProcessRunner` gave the progress channel only to the **stderr** reader, and both the
code comments and `docs/CURRENT_STATUS.md` asserted that `--progress-template` output arrives on
stderr. It does not. An isolated probe of the same invocation produced:

| Stream | `LUSTRE_PROGRESS` lines |
|---|---|
| stdout | **11** |
| stderr | **0** |

So `YtDlpProgressParser` never saw a record and `AgentService.updateProgress` was never called
mid-download. Only two callbacks ever reached the job: an initial 0-byte `materializing`
heartbeat and a final post-move callback that sets `bytesWritten = totalBytes = <full size>,
progress = 1`. That is why finished jobs displayed a size and 100 % while in-flight jobs showed
nothing.

Fixed in `pmvhavencli` commit `1847bbcb3744266e7e37eb1d551a8cfde72cc648`, which also fixes a
`closeFile()`/`read()` race that could abort the Agent with SIGABRT, and replaces a
`Process.waitUntilExit()` wait that deadlocked the runner (previously recorded as an
"intermittent flake" in the Agent docs). Details live in that repository's
`docs/CURRENT_STATUS.md` and `docs/SESSION_LOG.md`.

### Live verification

A real PornHub job, sampled from the Agent API while running:

```
materializing | 0.5 % | 2,096,128 / 446,957,933 | 11,780,167 B/s | ETA  37 s
materializing | 2.1 % | 9,520,209 / 446,957,933 |    673,186 B/s | ETA 649 s
materializing | 4.2 % | 18,832,491 / 446,957,933 |   583,574 B/s | ETA 733 s
```

Progress, speed, and ETA now increment; the user confirmed the UI updates. The verification job
was cancelled and deleted, and its scratch directory removed.

Scope note: only paths that pass `--progress-template` are affected — i.e. PornHub materialization.
Generic yt-dlp materialization still reports phase-only telemetry.

---

## Part 3 — Runtime activation trap

### The version-keyed runtime

`LustreAgentController.installOrRepairIfNeeded()` installs the runtime to
`~/Library/Application Support/LustreStudioAgent/Runtime/<CFBundleVersion>` and only copies the
bundled runtime when the executable is **missing**:

```swift
if !FileManager.default.isExecutableFile(atPath: executable.path) { …copy from bundle… }
guard runningHealth?.runtimeVersion != version || runningHealth?.status != "ok" else { …return… }
```

Consequences, both observed:

- Quitting and relaunching the app does **not** refresh `Runtime/<build>`. A changed Agent binary
  in the bundle is ignored because the old file still exists.
- The only timing-safe update path is the version comparison, and it is job-aware: when
  `runtimeVersion != version` **and** `activeJobs > 0`, the controller sets `isUpdatePending` and
  defers rather than restarting under in-flight transfers.

### Activation performed

Because the queue was drained and paused by the user, the fix was activated manually:

```sh
launchctl bootout gui/$(id -u)/com.pmvdl.lustre-agent
rm -rf ~/Library/Application\ Support/LustreStudioAgent/Runtime/17
ditto <new-app-bundle> /Applications/LustreStudio.app      # bundle must carry the new runtime
open -a /Applications/LustreStudio.app                     # reinstalls runtime + LaunchAgent
```

Safe properties worth recording: the SQLite job store, `cloud-collections.sqlite3`, and
`endpoint.json` live in the **parent** directory, so removing `Runtime/17` loses no jobs or
history; in-flight `.part` files live in the download destination, not the runtime. All 57 jobs
(35 completed, 21 paused, 1 failed) survived unchanged, and nothing auto-started because
`scheduleQueuedDownloads()` only picks `.queued` jobs — paused jobs stay paused.

Verified after activation: the running binary and the app bundle's embedded
`lustre-agent` are the **same** hash (`f4abcd5b…`, arm64), replacing the stale `39922c45…`.

### Recommended change

Bump `CFBundleVersion` for every release that changes the Agent runtime. That makes the built-in
job-aware update path authoritative instead of requiring a manual `Runtime/<build>` purge — the
current arrangement only worked because it was repaired by hand.

---

## Part 4 — Agent dependency pin

`LUSTRECLI_REVISION` gates `scripts/embed-lustre-agent-runtime.sh`, which hard-fails unless the
sibling checkout matches the pin **exactly** and its `Sources/`, `Package.swift`, and
`Package.resolved` are clean.

| Revision | State |
|---|---|
| `1d27757` | original pin; sibling repo had advanced 3 commits and was dirty → packaging blocked |
| `bed3ea4` | interim pin (parallel range downloader) |
| `1847bbc` | current pin (progress + deadlock fix) |

Lesson: a stale pin blocks *all* DMG production, and the failure surfaces as a hard error from
the embed script rather than as a build failure, so it is easy to misread as a toolchain problem.

---

## Part 5 — Known debt observed during this work

- **Orphaned Agent staging directories.** Seven `.lustre-pornhub-*/lustre-pornhub.mp4.part` dirs
  totalling **2.1 GB** remain in the download destination, each with a stale plaintext `.cookies`
  file. `PornHubYtDlp.materialize` normally removes its working directory via `defer`, so these
  are fallout from jobs killed while wedged by the exit deadlock. They are never reused: each run
  allocates a fresh UUID directory, and yt-dlp `.part` files are not resumable through the Agent's
  `resumeState` (which covers parallel-range direct downloads only). Safe to delete.
- **Unreferenced app sources still compiled**: `CloudKitManager.swift`, `CloudSyncScheduler.swift`,
  and `MobileComponents.swift` have no live callers (cloud sync moved to the Agent's collection
  sync). Candidates for deletion.
- **A tracked 40 KB stub bundle** at `PMVDL/PMVDL.app/` (10 asset files, no executable) sits next
  to the real target.
- **Destination policy split**: only `.local` is Agent-owned
  (`DestinationAvailabilityPolicy.canCreateNewJob`); `.mega` still uses the legacy in-app
  `MegaManager` path, and `CloudTarget.allCases` is `[.local, .mega]`.
- **12 stale app tests** remain (unchanged by this session): `DownloadQueueProjectionTests`,
  `DownloadQueueResumeTests`, `NavigationGateTests`, `FeedFavoritesTests`, `LibraryTimelineTests`.
  Most are test drift from intentional behaviour changes; `FeedFavorites` and `LibraryTimeline`
  deserve an explicit decision rather than a test edit.

---

## Verification summary

| Check | Result |
|---|---|
| App Debug + Release, arm64 | build succeeded |
| `DirectMediaExtractorTests` | 6/6 pass |
| Related existing app tests (provider/extractor/resolution/batch/PornHub) | 38/38 pass |
| Agent `StreamingProcessRunnerTests` | 11/11 pass (previously hung indefinitely) |
| Agent aggregate suite | 250/251; one pre-existing `browserExtensionRequired` Feed failure, reproduced on the pristine tree |
| Direct-link Agent download | completed, 754,927,614 bytes |
| Live progress telemetry | 0.5 % → 4.2 % with speed and ETA |
| Runtime identity | bundle and running `lustre-agent` match (`f4abcd5b…`, arm64) |

## Follow-ups

1. Bump `CFBundleVersion` so Agent runtime updates apply through the supported path.
2. Delete the orphaned `.lustre-pornhub-*` staging directories (2.1 GB).
3. Add `--progress-template` to generic yt-dlp materialization so non-PornHub jobs report byte
   progress too.
4. Triage the 12 stale app tests.
5. Remove the unreferenced CloudKit/CloudSync/MobileComponents sources and the stub
   `PMVDL/PMVDL.app` bundle.
6. Decide whether `.mega` moves to the Agent or is documented as legacy-only in-app.
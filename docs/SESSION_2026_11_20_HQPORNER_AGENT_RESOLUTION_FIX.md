# Session 2026-11-20 — HQPorner download fix (Agent assisted resolution)

## Summary

HQPorner links played fine in the browser but extraction/download through LustreStudio failed
with a "could not resolve" error. The failure was not a network block: the persistent Lustre
Agent resolved HQPorner through Lustre Cloud to a **staging-only** media URL that 404s when the
Agent falls back to a local download. The app already had a working native HQPorner resolution;
it just wasn't handing it to the Agent.

Fix: pass the app-resolved stream to the Agent via `assistedResolution` for HQPorner (and the
existing WebView case), plus two secondary fixes (batch quality label and provider mapping).
Verified end-to-end; the user confirmed the download works.

Test link: `https://hqporner.com/hdporn/128671-i_do_it_because_you_make_me_bro.html`

## Diagnosis

The Agent (source at `../pmvhavencli`) re-resolves the source page for every download. For
HQPorner that path goes through **Lustre Cloud**, which returns a per-request URL on
`s72.bigcdn.cc` that is only usable through cloud staging. When staging is unavailable, the
Agent downloads that URL locally and gets HTTP 404.

Agent job log for a real attempt:

```
Queued for local download.
Resolving source page.
Downloading 720p HD.
Staging 720p HD in Lustre Cloud.
Cloud staging unavailable; downloading locally.
Download failed: The provider did not return a successful media response.
```

`~/Library/Application Support/LustreStudioAgent/jobs.sqlite3` held five failed HQPorner jobs,
all with `qualitySelector.provider = "hqporner"`, `mediaKind = "direct"`, and
`preferredQualityLabel = "Video"`.

### Root cause

- The Agent's cloud resolution returns a staging-only `s72.bigcdn.cc` URL.
- `curl` to that URL: **HTTP 404**. `curl` to the app's native URL (`s18`/`s40.bigcdn.cc` with
  `Referer: https://hqporner.com/`): **HTTP 206 Partial Content**.
- Local fallback of the cloud URL therefore throws `ParallelRangeDownloadError.invalidResponse`
  → *"The provider did not return a successful media response."*

### Secondary cause A — synthetic batch label

`HomeView.preferredBatchTarget` returned a `VideoSource.Quality` with the hard-coded label
`"Video"` for a direct MP4. The "Queue All" batch path sent that label to the Agent, which
matches qualities by label, so `AgentService.selectedQuality` returned nil →
`noSelectedQuality` → *"The requested quality was not available after resolving the source page."*

### Secondary cause B — wrong provider in the Feed path

The pre-fix Feed "Download links" path passed the Cloud resolution's `provider` (`"direct"`) to
the Agent. The Agent then fell back to its generic yt-dlp resolver, which does not support
HQPorner → `GenericYtDlp.processFailed` → *"yt-dlp could not resolve this public source."* This is
the literal "could not resolve" text the user saw.

### Why assisted resolution works

In `pmvhavencli/Sources/LustreAgent/AgentService.swift`, `extractionForJob()` uses
`job.assistedResolution` verbatim when present (trace: *"Accepted loopback browser-assisted
resolution."*) and skips its own resolution. The assisted path builds a `ResolvedQuality` from the
supplied URL + headers and has no `cloudStagingToken`, so it downloads the given URL directly.
Tested against the running Agent: a job without assisted resolution failed; the identical job
**with** an assisted resolution (native bigcdn URL + `Referer`/`User-Agent`) downloaded
successfully — for both the `"Video"` label and a real label.

## Fix

App-side only; no Agent rebuild.

### `PMVDL/PMVDL/AgentIntegration.swift`

- Added `LustreAgentAssistedResolution.loopback(mediaURLString:headers:isHLS:title:resolutionMethod:provider:)`.
  Returns an assisted resolution for browser-assisted (`WebView`) providers and for
  `provider == "hqporner"`; returns nil for deferred yt-dlp page URLs.
- Added shared `LustreAgentProvider.identifier(for:)` so Home and Feed agree on Agent provider
  names (`pmvhaven`, `allPornStream`, `hqporner`, `doodStream`, `myDaddy`, `mixDrop`,
  `streamTape`, `luluStream`, `vidara`, `pornhub`, `direct`).

### `PMVDL/PMVDL/Downloads/DownloadJobs.swift`

- `enqueueAgent` now builds the assisted resolution via `loopback()` (previously gated to
  `resolutionMethod` containing `"WebView"` only).
- `queue(sourcePageURL:...)` gained an optional `assistedResolution` parameter.
- `agentProvider(for:)` now delegates to `LustreAgentProvider.identifier(for:)`.

### `PMVDL/PMVDL/HomeView.swift`

- `BatchDownloadJob` carries an `assistedResolution`; `batchQueueAll` and `queueDownload` pass it.
- `preferredBatchTarget` now returns the matching `source.hls` quality (real label such as
  `"1080p Full HD"` plus its headers) when `source.mp4` is present in `hls`, instead of a
  synthetic `"Video"` label.

### `PMVDL/PMVDL/Feed/PornHubBrowserView.swift`

- `queueExtractedQuality` derives the provider from the source URL via `LustreAgentProvider` and
  passes an `assistedResolution` built from the chosen `VideoQualityChoice`.

## Dependency

The fix assumes the app resolves HQPorner **natively**. The 2026-11-20 `ScraperEngine.swift`
change that removed cloud-first extraction (`ExtractionCoordinator` no longer calls the Agent's
`/v1/extract`) is required. Without it the app's "resolution" is the Cloud staging URL and the
assisted handoff would 404.

## Verification

- Reproduced the failure and the fix directly against the running Agent's local API
  (`POST /v1/jobs`, `GET /v1/jobs?scope=active`, cancel/delete), reading
  `~/Library/Application Support/LustreStudioAgent/jobs.sqlite3`.
- Full-module `swiftc -typecheck` clean.
- `xcodebuild` Debug build **SUCCEEDED**.
- Built and launched the app; the user confirmed the HQPorner download works.

## Build & launch for local testing

The app bundle is **not** given `LustreAgentRuntime` by a plain `xcodebuild` (the pbxproj has no
embed phase; `scripts/embed-lustre-agent-runtime.sh` does it but requires `pmvhavencli` at the
pinned revision, which the local checkout is not). For local testing, copy an existing runtime in.

```bash
export DEVELOPER_DIR=/Volumes/SSK/Xcode.app/Contents/Developer
xcodebuild -project PMVDL/PMVDL.xcodeproj -scheme PMVDL -configuration Debug \
  -derivedDataPath /tmp/lustrestudio-test-build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' build

APP=/tmp/lustrestudio-test-build/Build/Products/Debug/LustreStudio.app
ditto ~/Library/Application\ Support/LustreStudioAgent/Runtime/18 \
      "$APP/Contents/Resources/LustreAgentRuntime"
open -n "$APP"
```

Launched app for this session:
`/tmp/lustrestudio-test-build/Build/Products/Debug/LustreStudio.app` (2.2.7, build 17, unsigned, x86_64).

## Known gaps / follow-ups

- **Watchlist "Download"** (`PMVDL/PMVDL/Watchlist.swift`) has no media URL, so it still relies on
  the Agent's own resolution and would fail for HQPorner. It needs a resolve-first step so it can
  pass an assisted resolution.
- **Agent-side fix (deeper)** in `pmvhavencli`: prefer the native `StaticProviderResolver`
  (`resolveHQPorner`) over cloud for local destinations, or never fall back to a staging-only
  cloud URL for a local download.

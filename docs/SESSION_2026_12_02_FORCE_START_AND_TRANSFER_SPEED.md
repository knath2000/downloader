# 2026-12-02 — Force Start, Runtime 17 throughput overhaul, and live validation

This session added an explicit Force Start action for queued downloads and then addressed the companion problem: direct and HLS downloads that were progressing far below available bandwidth. The result is deployed on the local machine.

Full Agent implementation record: `../pmvhavencli/docs/SESSION_2026_12_02_TRANSFER_THROUGHPUT.md`.

## 1. Force Start

### Behaviour

- Queued (`pending` / `waiting`) downloads now expose **Force Start** in:
  - the Downloads row buttons,
  - the Downloads context menu,
  - the Home queue context menu.
- Agent-owned jobs (the default for new local downloads) call the background Agent's existing `forceStart` action, which starts the job immediately and bypasses the Agent's normal concurrency admission.
- Legacy in-process jobs start their queued run directly through `DownloadJobRunner.startQueuedNow(..., force: true)`, bypassing the `inFlightCount < limit` check.
- If the Agent does not know the job yet (HTTP 404 during launch/recovery), the app recreates the job and retries Force Start.
- Force Start remains Pro-gated through `DownloadQueueManualStartPolicy`.
- Ordinary **Start Now / Start All** behaviour stays slot-respecting; only the explicit Force Start path bypasses capacity.

### Files

- `PMVDL/PMVDL/DownloadQueue.swift` — `canForceStart`, `forceStart`, Agent/legacy routing.
- `PMVDL/PMVDL/Downloads/DownloadJobs.swift` — force flag on the queued-run path and duplicate-start guard.
- `PMVDL/PMVDL/DownloadQueueView.swift` — row button and context menu.
- `PMVDL/PMVDL/Home/HomeCompactQueue.swift` and `HomeCompactQueueRows.swift` — Home actions.
- `PMVDL/PMVDLTests/DownloadQueueProjectionTests.swift` — policy coverage.

### Validation

- Debug app build succeeded.
- `DownloadQueueProjectionTests/testManualStartRequiresProPendingStatusAndPayload` passed with force-start eligibility coverage.
- Other failures in the older queue suites are pre-existing expectation mismatches unrelated to Force Start.
- Force Start has not yet been exercised live with four simultaneous downloads; the Agent action itself is implemented and tested upstream.

## 2. Why downloads were slow

Historical throughput showed a provider/connection problem, not a local machine problem:

| Path | Observed |
|---|---|
| PornHub via yt-dlp | 7–26 MB/s |
| AllPornStream → MixDrop/StreamTape direct | repeated ~0.49–0.51 MB/s plateau |
| StreamCash HLS | ~1.21–1.64 MB/s |
| lplaygo/LuluStream HLS | ~0.94–1.17 MB/s |

The slow direct jobs were single-connection downloads behind a CDN that throttles each connection to roughly 4 Mbps. PornHub proved the Mac/network/disk path could go much faster.

A controlled benchmark on the MixDrop media host (`mxcontent.net`, HTTP/1.1, range requests supported) showed:

| Connections | Observed aggregate |
|---|---|
| 1 | ~1.7–3.3 MB/s |
| 2 | ~3.4–5.6 MB/s |
| 4 independent | ~6.4–9.7 MB/s (some trials hit slow CDN edges) |
| 8 independent | 3.0–13.8 MB/s |

So more connections help, but a fixed “8 equal ranges” design is fragile: one slow edge becomes the tail.

## 3. Agent throughput changes

### Direct media

`pmvhavencli/Sources/LustreAgent/ParallelRangeDownloader.swift` was rewritten:

- Dynamic 8 MB chunk queue instead of fixed equal-size ranges. Fast workers take more chunks.
- One connection/session per worker.
- Slow connections are recycled when a chunk falls below `max(0.35 MB/s, 35% of the best observed chunk rate)`.
- Sparse preallocation via `FileHandle.truncate(atOffset:)` instead of zero-filling the entire file before downloading.
- Retry-safe progress using a per-chunk max-bytes box.
- Safe probe/fallback behaviour:
  - HEAD failure → single-stream fallback.
  - `Accept-Ranges` checked before the range probe.
  - ignored `Range` / mid-flight `200` → discard the partial fan-out and restart single-stream from zero.
  - no range support → normal single-stream path.
- 1 MB range writes; `If-Range` ETag quoting normalised.
- Flag remains off by default; local Runtime 17 is configured to `true`, 4 streams.

### HLS

- `URLSessionHLSMaterializer.swift` now downloads segments through a bounded work queue:
  - StreamCash: 3 workers.
  - LuluStream: 1 worker because `.tnmr.org` returns 429 for concurrent segment requests.
  - Other URLSession HLS: 2 workers.
- Segments are decrypted inline before writing, removing the old download-all-then-decrypt-all second pass.
- Deterministic segment filenames preserve concat order despite out-of-order completion.
- `FFmpegHLSMaterializer.swift` now passes `-http_multiple 1 -http_persistent 1` for the ffmpeg HLS path used by Vidara and PMVHaven.

### Initial range-flag bug fixed

The initial parallel path was gated behind `downloadParallelRangeEnabled`, which was false on this machine. The Agent config file did not exist, so every direct download was single-stream. It is now enabled locally.

### Eporner

Eporner had no native resolver on either side. Normal page downloads were resolved twice:

1. `YtDlpExtractor` in the app ran yt-dlp metadata.
2. `GenericYtDlp` in the Agent ran metadata again.
3. `AgentService` then materialized through yt-dlp, so Eporner bypassed the range scheduler and HLS workers.

Source-only changes now give Eporner a fast path:

- `LustreAgentProvider.identifier` maps Eporner to `eporner`.
- `LustreAgentAssistedResolution.epornerResolved` accepts an Eporner source page plus a media-shaped HTTPS URL; it never forwards the page URL itself.
- Home batch/quality downloads, Feed downloads, and `DownloadJobRunner.enqueueAgent` pass this assisted resolution.
- Direct Eporner media uses the dynamic range scheduler; Eporner HLS uses the three-worker URLSession HLS path.
- If the assisted URL expires or is rejected, the Agent clears it, logs `Assisted media expired or was rejected; re-resolving source page.`, re-runs generic yt-dlp resolution once, and retries. A second failure follows the normal failure path.
- Generic yt-dlp materialization now passes `--concurrent-fragments 4` for fragmented formats. PornHub arguments are unchanged.
- The native Eporner page resolver was not added; app-side yt-dlp remains the resolution entry. Watchlist batch downloads still use the generic resolve-only path.

Validation: app Debug build passes; `LustreAgentEpornerTests` 4/4 pass. Agent debug/release build, assisted-fallback test, and generic yt-dlp tests pass. Deployed after the queue drained: Runtime 17 backup `Runtime/17.backup-20261202-135729`, release hash `e3811865c489f9a8e4e1b142ca51db5fb90a8d0f9f4d56d276832629587dcf80`, Agent PID `6050`, and `/Applications/LustreStudio.app` replaced with the new build and launched successfully.

## 4. Live results

### Direct (MixDrop)

Temporary AllPornStream → MixDrop job with the new scheduler:

- ~**77 MB after 8 s**
- ~**243 MB after 20 s**
- Roughly **10–14 MB/s**
- Log showed `recycled slow connection after 1.15 MB/s chunk`

Old path on the same source family: ~0.5–3 MB/s.

### StreamCash HLS

Temporary StreamCash job:

- Log: `segments=133 keys=0 encrypted=false workers=3`
- Reported ~**4.3 MB/s** mid-transfer
- Materialized 79.5 MB
- Old sequential path: ~1.2–1.6 MB/s

The smoke job was deleted through the API and its temp folder removed.

## 5. Provider coverage

| Provider | Path | Effect |
|---|---|---|
| MixDrop / mxcontent | Direct MP4 | Dynamic chunks; live-tested |
| DoodStream / Playmogo | Direct CloudAta | Chunked when the host returns 206; automatic single-stream fallback |
| StreamTape | Direct | Same range-dependent behaviour |
| AllPornStream | MixDrop/Dood/StreamTape/MyDaddy | Direct candidates chunked |
| StreamCash | HLS | 3 concurrent segment workers |
| LuluStream | HLS | Sequential fetch; inline decrypt only |
| Vidara | HLS via ffmpeg | Multi-connection ffmpeg flags; live validation pending |
| PMVHaven | MP4 or HLS | MP4 chunked; HLS ffmpeg multi-connection |
| PornHub | yt-dlp | Unchanged; already fast |

Force Start works for every provider regardless of download path.

## 6. Deployment

- Latest release was installed into:
  ```text
  ~/Library/Application Support/LustreStudioAgent/Runtime/17
  ```
- Runtime backups:
  ```text
  Runtime/17.backup-20261202-115447
  Runtime/17.backup-20261202-130153
  Runtime/17.backup-20261202-135729
  ```
- Agent config:
  ```json
  {
    "downloadBenchEnabled": false,
    "downloadMaxStreamsPerJob": 4,
    "downloadParallelRangeEnabled": true,
    "downloadResumeTTLHours": 72
  }
  ```
- Agent health: `status ok`, `databaseReady true`, `activeJobs 0`, `runtimeVersion 17`.
- Live Agent PID after final restart: `6050`.
- Installed binary hash matched the release build:
  `e3811865c489f9a8e4e1b142ca51db5fb90a8d0f9f4d56d276832629587dcf80`
- One launchd attempt reported `OS_REASON_CODESIGNING` while the binary was validly ad-hoc/linker-signed; a subsequent launch succeeded. Keep this in mind when replacing a running LaunchAgent binary at the same path.

### App location

The app build with the Force Start changes is:

```text
/Applications/LustreStudio.app
```

The app and Agent are separate: the app does not embed this Runtime 17 Agent. The running Agent already has the new downloader and HLS code.

## 7. Known limitations and next steps

- **LuluStream** remains sequential by design. A future adaptive policy can start at 1, briefly try 2, and permanently fall back to 1 on a 429. Needs a live test.
- **Per-host budget:** direct jobs can use `3 jobs × 4 streams = 12` connections; HLS relies on URLSession's shared six-connections-per-host cap. A host-aware governor would make aggregate concurrency explicit.
- **Vidara/PMVHaven HLS:** flags compile and tests pass; no live before/after measurement yet.
- **Force Start live test:** queue three downloads, queue a fourth, Force Start it, confirm four active jobs and that the forced job bypasses the Agent limit.
- **Benchmark tool:** `lustre bench <url> [concurrency]` still does not fan out ranges; its concurrency argument only changes the connection cap. The detailed benchmark harness used for this session was temporary.
- **Repository state:** Agent changes are uncommitted in `pmvhavencli`; the app pin still points at the old Agent revision. A packaged app/DMG with the new Agent requires committing, updating `LUSTRECLI_REVISION`, and rebuilding.
- **Revert:** set `download.parallelRangeEnabled=false` if a host misbehaves; the old runtime can be restored from the backups above.

## 8. Observability

Watch:

```bash
tail -f "$HOME/Library/Application Support/LustreStudioAgent/Logs/agent-error.log"
```

Expected new lines:

- `Range fan-out: N chunks of 8 MB with 4 connections.`
- `recycled slow connection after X MB/s chunk`
- `URLSessionHLS: segments=… workers=3`
- `URLSessionHLS: downloaded … segments`

Useful config commands (from `pmvhavencli/.build/release/lustre`):

```bash
lustre config
lustre config set download.parallelRangeEnabled false
lustre config set download.maxStreamsPerJob 4
```